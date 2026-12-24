import Observation
import Photos
import SwiftUI
import UIKit

struct ClipArtifact: Identifiable, Equatable {
    let id = UUID()
    let videoURL: URL
    let durationSec: Double
    let bookTitle: String
    let chapterTitle: String
}

@MainActor @Observable
final class ClipRecorder {
    enum Phase: Equatable {
        case idle
        case recording(startSec: Double, bookID: String, chapterID: String)
        case exporting
        case ready(ClipArtifact)
    }

    private(set) var phase: Phase = .idle
    private(set) var elapsedSec: Double = 0
    private(set) var toastMessage: String?
    private(set) var isSavingToPhotos = false

    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var recordingStartedAt: Date?

    var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    var isExporting: Bool {
        if case .exporting = phase { return true }
        return false
    }

    var activeArtifact: ClipArtifact? {
        if case .ready(let artifact) = phase { return artifact }
        return nil
    }

    func canRecord(player: Playback) -> Bool {
        player.book != nil &&
        player.chapter != nil &&
        player.currentAudioURL != nil &&
        !player.cues.isEmpty &&
        !player.isLoading
    }

    func startRecording(player: Playback, themeColor: UIColor, coverImage: UIImage?) {
        guard canRecord(player: player),
              let book = player.book,
              let chapter = player.chapter else {
            showToast("当前章节暂不支持录制原文视频")
            return
        }

        // Clean up any previous unshared preview before starting a fresh recording.
        cancelExportAndTimers()
        if case .ready(let old) = phase {
            try? FileManager.default.removeItem(at: old.videoURL)
        }

        if !player.isPlaying {
            player.resume()
        }

        let start = player.position
        recordingStartedAt = Date()
        elapsedSec = 0
        phase = .recording(startSec: start, bookID: book.id, chapterID: chapter.id)

        timerTask = Task { [weak self, weak player] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, let player else { return }
                guard case .recording(let startSec, _, let chapterID) = self.phase else { return }

                if player.chapter?.id != chapterID {
                    self.cancel()
                    return
                }

                let audioSpan = max(0, player.position - startSec)
                let wallSpan = self.recordingStartedAt.map { Date().timeIntervalSince($0) } ?? audioSpan
                self.elapsedSec = max(audioSpan, wallSpan)

                if audioSpan >= ClipExporter.maxDurationSec ||
                    (player.chapter.map { player.position >= $0.durationSec - 0.15 } ?? false) {
                    self.stopRecording(player: player, themeColor: themeColor, coverImage: coverImage)
                    return
                }
            }
        }
    }

    func stopRecording(player: Playback, themeColor: UIColor, coverImage: UIImage?) {
        guard case .recording(let startSec, let bookID, let chapterID) = phase else { return }
        timerTask?.cancel()
        timerTask = nil

        guard let book = player.book, book.id == bookID,
              let chapter = player.chapter, chapter.id == chapterID,
              let audioURL = player.currentAudioURL,
              !player.cues.isEmpty else {
            phase = .idle
            elapsedSec = 0
            return
        }

        let endSec = min(chapter.durationSec, max(player.position, startSec))
        let duration = endSec - startSec

        guard duration >= ClipExporter.minDurationSec else {
            phase = .idle
            elapsedSec = 0
            showToast("片段太短，请多录一两秒")
            return
        }

        let sectionTitle = chapter.section(at: startSec)?.title
        let subtitle = [chapter.title, sectionTitle].compactMap { $0 }.joined(separator: " · ")

        let request = ClipExportRequest(
            audioURL: audioURL,
            cues: player.cues,
            startSec: startSec,
            endSec: endSec,
            bookTitle: book.title,
            chapterTitle: subtitle,
            coverImage: coverImage,
            tintColor: themeColor
        )
        let bookTitle = book.title
        let chapterTitle = chapter.title

        phase = .exporting
        exportTask = Task { [weak self] in
            do {
                let outputURL = try await ClipExporter.export(request)
                try Task.checkCancellation()
                guard let self else {
                    try? FileManager.default.removeItem(at: outputURL)
                    return
                }
                ClipExporter.cleanupOldClips(keeping: outputURL)
                let artifact = ClipArtifact(
                    videoURL: outputURL,
                    durationSec: min(duration, ClipExporter.maxDurationSec),
                    bookTitle: bookTitle,
                    chapterTitle: chapterTitle
                )
                self.phase = .ready(artifact)
            } catch is CancellationError {
                return
            } catch {
                self?.phase = .idle
                self?.showToast(error.localizedDescription)
            }
        }
    }

    func cancel() {
        cancelExportAndTimers()
        if case .ready(let artifact) = phase {
            try? FileManager.default.removeItem(at: artifact.videoURL)
        }
        phase = .idle
        elapsedSec = 0
    }

    func dismissPreview() {
        if case .ready(let artifact) = phase {
            try? FileManager.default.removeItem(at: artifact.videoURL)
        }
        phase = .idle
        elapsedSec = 0
    }

    func saveToPhotos(_ artifact: ClipArtifact) {
        guard !isSavingToPhotos else { return }
        isSavingToPhotos = true

        Task { [weak self] in
            defer { self?.isSavingToPhotos = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                self?.showToast("请在系统设置中允许随句添加照片")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: artifact.videoURL)
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                self?.showToast("已保存到系统相册")
            } catch {
                self?.showToast("保存失败：\(error.localizedDescription)")
            }
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    private func cancelExportAndTimers() {
        timerTask?.cancel()
        timerTask = nil
        exportTask?.cancel()
        exportTask = nil
    }
}
