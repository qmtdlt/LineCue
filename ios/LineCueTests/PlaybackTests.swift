import AVFoundation
import XCTest
@testable import LineCue

@MainActor
final class PlaybackTests: XCTestCase {
    private let lines = [
        Cue(id: "a", text: "潮退了。", startSec: 0.125, endSec: 0.75, subsectionId: nil),
        Cue(id: "b", text: "船来了。", startSec: 1.25, endSec: 1.9, subsectionId: nil)
    ]

    private func book(_ id: String = "00000000000000000001") -> Book {
        Book(schemaVersion: 1, id: id, title: "渡口", author: "", sourceFile: "source.epub",
             coverFile: nil, chapters: ["ch01", "ch03"].map {
            Chapter(id: $0, title: $0, audioFile: "\($0).m4a", textFile: "\($0).json",
                    durationSec: 2, subsections: [])
        })
    }

    func testCueBoundariesAndGapAnchor() async {
        XCTAssertNil(Playback.cuePair(in: [], at: 0).anchor)
        XCTAssertNil(Playback.cuePair(in: lines, at: 0).highlight)
        XCTAssertEqual(Playback.cuePair(in: lines, at: 0).anchor, lines[0])
        XCTAssertEqual(Playback.cuePair(in: lines, at: 0.125).highlight, lines[0])
        XCTAssertNil(Playback.cuePair(in: lines, at: 0.75).highlight)
        XCTAssertEqual(Playback.cuePair(in: lines, at: 1.24).anchor, lines[0])
        XCTAssertEqual(Playback.cuePair(in: lines, at: 1.25).highlight, lines[1])
        XCTAssertNil(Playback.cuePair(in: lines, at: 1.9).highlight)
        XCTAssertEqual(Playback.cuePair(in: lines, at: 2).anchor, lines[1])
    }

    func testPausedSeekAndRelaunchKeepTheLastSuccessfulPosition() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let file = try silentAudio()
        let playback = Playback(defaults: defaults)
        defer {
            playback.stop()
            try? FileManager.default.removeItem(at: file)
            defaults.removePersistentDomain(forName: suite)
        }
        let sample = book()
        let prepared = PreparedChapter(audioURL: file, cues: lines, paragraphs: [])
        playback.prepare = { _, _ in prepared }
        playback.onError = { XCTFail($0) }
        playback.play(sample, chapter: sample.chapters[1], at: 0.125)
        playback.toggle()
        playback.seek(to: 0.375)
        playback.seek(to: 1.25)
        playback.setSpeed(1.5)
        try await waitForPreparation(playback)
        XCTAssertFalse(playback.isPlaying)
        XCTAssertEqual(playback.currentCue, lines[1])
        playback.stop()

        let restored = Playback(defaults: defaults)
        let point = restored.progress(for: sample)
        XCTAssertEqual(point.chapter.id, "ch03")
        XCTAssertEqual(point.seconds, 1.25)
        XCTAssertEqual(point.fraction, 3.25 / 4)
        XCTAssertEqual(restored.progress(for: book("00000000000000000002")).fraction, 0)
        XCTAssertEqual(restored.speed, 1.5)

        playback.prepare = { _, _ in throw BookError.audio }
        var errors = 0
        playback.onError = { _ in errors += 1 }
        playback.play(sample, chapter: sample.chapters[0])
        try await waitForPreparation(playback)
        XCTAssertEqual(errors, 1)
        XCTAssertFalse(playback.isPlaying)
        playback.stop()
        XCTAssertEqual(playback.progress(for: sample).seconds, 1.25)
        XCTAssertEqual(playback.progress(for: sample).chapter.id, "ch03")
    }

    func testChapterSleepAndResumeUseManifestOrder() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let file = try silentAudio()
        let sample = book()
        let player = Playback(defaults: defaults)
        defer {
            player.stop()
            try? FileManager.default.removeItem(at: file)
            defaults.removePersistentDomain(forName: suite)
        }
        player.prepare = { _, _ in PreparedChapter(audioURL: file, cues: [], paragraphs: ["海面平静。"]) }
        player.onError = { XCTFail($0) }
        player.setSleep(minutes: 0)
        player.play(sample, chapter: sample.chapters[0], at: 2)
        try await waitForPreparation(player)
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(player.sleepLabel)
        XCTAssertEqual(player.chapter?.id, "ch01")
        player.toggle()
        player.pause()
        try await waitForPreparation(player)
        XCTAssertEqual(player.chapter?.id, "ch03")
        XCTAssertEqual(player.position, 0)
        XCTAssertEqual(player.paragraphs, ["海面平静。"])
    }

    private func waitForPreparation(_ player: Playback) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while player.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(player.isLoading, "等待 AVPlayer 就绪超时")
    }

    private func silentAudio() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        // Let the device choose a supported bit rate for this silent AAC fixture.
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1
        ])
        let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
        samples.frameLength = 48_000
        let channel = try XCTUnwrap(samples.floatChannelData?[0])
        channel.update(repeating: 0, count: Int(samples.frameLength))
        try file.write(from: samples)
        file.close()
        return url
    }
}
