import AVFoundation
import UIKit
import XCTest
@testable import LineCue

final class ClipExporterTests: XCTestCase {
    func testExportsVideoAndAudioTracksForTranscriptRange() async throws {
        let audioURL = try makeToneAudio(seconds: 4.0)
        defer { try? FileManager.default.removeItem(at: audioURL) }

        let cues = [
            Cue(id: "c1", text: "真正不可替代的专长，往往无法通过标准化的课程培训出来。", startSec: 0.0, endSec: 1.5, subsectionId: nil),
            Cue(id: "c2", text: "如果社会可以系统地培训你，那么它也一定能培训别人来取代你。", startSec: 1.6, endSec: 3.1, subsectionId: nil),
            Cue(id: "c3", text: "没有人能在做自己这件事上赢过你。", startSec: 3.2, endSec: 4.0, subsectionId: nil)
        ]

        let request = ClipExportRequest(
            audioURL: audioURL,
            cues: cues,
            startSec: 0.4,
            endSec: 2.6,
            bookTitle: "纳瓦尔宝典",
            chapterTitle: "第三章 · 打造你的专长",
            coverImage: nil,
            tintColor: UIColor(red: 0.65, green: 0.35, blue: 0.2, alpha: 1)
        )

        let outputURL = try await ClipExporter.export(request)
        defer { try? FileManager.default.removeItem(at: outputURL) }

        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
        let size = try FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int ?? 0
        XCTAssertGreaterThan(size, 10_000)

        let asset = AVURLAsset(url: outputURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration).seconds

        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 1)
        XCTAssertEqual(duration, 2.2, accuracy: 0.25)

        if let track = videoTracks.first {
            let naturalSize = try await track.load(.naturalSize)
            XCTAssertEqual(Int(naturalSize.width), ClipExporter.videoWidth)
            XCTAssertEqual(Int(naturalSize.height), ClipExporter.videoHeight)
        }
    }

    func testRejectsTooShortRange() async throws {
        let audioURL = try makeToneAudio(seconds: 2.0)
        defer { try? FileManager.default.removeItem(at: audioURL) }

        let cues = [
            Cue(id: "c1", text: "短句。", startSec: 0.0, endSec: 2.0, subsectionId: nil)
        ]
        let request = ClipExportRequest(
            audioURL: audioURL,
            cues: cues,
            startSec: 0.5,
            endSec: 0.8,
            bookTitle: "渡口",
            chapterTitle: "第一章",
            coverImage: nil,
            tintColor: .systemOrange
        )

        do {
            _ = try await ClipExporter.export(request)
            XCTFail("Expected invalidRange error")
        } catch let error as ClipExportError {
            if case .invalidRange = error {
                // Expected
            } else {
                XCTFail("Unexpected ClipExportError: \(error)")
            }
        }
    }

    private func makeToneAudio(seconds: Double) throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "clip-test-\(UUID().uuidString).m4a")
        let sampleRate: Double = 24_000
        let frameCount = AVAudioFrameCount(seconds * sampleRate)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1
        ])
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<Int(frameCount) {
            channel[i] = sin(Float(i) * 0.05) * 0.1
        }
        try file.write(from: buffer)
        file.close()
        return url
    }
}
