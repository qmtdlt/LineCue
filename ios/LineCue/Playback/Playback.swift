import AVFoundation
import Observation
import UIKit

@MainActor @Observable
final class Playback {
    var canOpen: ((Book, Chapter) -> Bool)?
    var prepare: (@MainActor (Book, Chapter) async throws -> PreparedChapter)?
    var onError: ((String) -> Void)?
    var artwork: ((Book) -> UIImage?)?

    private(set) var book: Book?
    private(set) var chapter: Chapter?
    private(set) var currentAudioURL: URL?
    private(set) var cues: [Cue] = []
    private(set) var paragraphs: [String] = []
    private(set) var currentCue: Cue?
    private(set) var readingPosition: Cue?
    private(set) var position: Double = 0 {
        didSet { updateCues() }
    }
    // Preserve the user's play/pause intent through asynchronous preparation and seeks.
    private(set) var isPlaying = false
    private(set) var isLoading = false
    // Keep a failed selection for the retry button, separate from the shelf bookmark.
    private var needsRetry = false
    private(set) var speed: Float
    private var sleepMinutes: Int?
    var sleepLabel: String? { sleepMinutes.map { $0 == 0 ? "章末" : "\($0)m" } }

    private let defaults: UserDefaults
    private let player = AVPlayer()
    private let session = PlaybackSession()
    @ObservationIgnored private var preparation: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var itemObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var seekID: UUID?
    @ObservationIgnored private var lastSaved: Double = 0
    @ObservationIgnored private var resumeAfterInterruption = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.float(forKey: "playbackSpeed")
        speed = (0.5...2).contains(saved) ? saved : 1
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 10), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    deinit {
        preparation?.cancel()
        sleepTask?.cancel()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        itemObservers.forEach(NotificationCenter.default.removeObserver)
    }

    private func updateCues() {
        let (highlight, anchor) = Self.cuePair(in: cues, at: position)
        if currentCue?.id != highlight?.id { currentCue = highlight }
        if readingPosition?.id != anchor?.id { readingPosition = anchor }
    }

    /// A pause has no active cue. Keep the previous line in view until the next one starts.
    nonisolated static func cuePair(in cues: [Cue], at time: Double) -> (highlight: Cue?, anchor: Cue?) {
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if cues[mid].startSec <= time { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return (nil, cues.first) }
        let previous = cues[lo - 1]
        return (time < previous.endSec ? previous : nil, previous)
    }

    @discardableResult
    func play(_ book: Book, chapter selected: Chapter? = nil, at seconds: Double = 0) -> Bool {
        guard !book.chapters.isEmpty, seconds.isFinite else { return false }
        let saved = progress(for: book)
        var target = selected ?? saved.chapter
        var start = selected == nil ? saved.seconds : seconds
        if selected == nil, start >= target.durationSec {
            target = nextChapter(in: book, after: target) ?? book.chapters[0]
            start = 0
        }
        if self.book == book, chapter == target, isLoading || player.currentItem != nil {
            if selected != nil || start != position {
                seek(to: start, autoplay: true)
            } else if !isPlaying {
                resume()
            }
            return isPlaying
        }
        return load(book, target, at: start)
    }

    // Check before touching the previous selection, its audio or its pending seek.
    private func load(_ book: Book, _ chapter: Chapter, at seconds: Double) -> Bool {
        guard canOpen?(book, chapter) != false else {
            onError?("当前离线，该章还没有下载。")
            return false
        }
        guard let prepare else {
            onError?(BookError.access.localizedDescription)
            return false
        }
        saveProgress()
        discardItem()
        needsRetry = false
        self.book = book
        self.chapter = chapter
        position = min(max(0, seconds), chapter.durationSec)
        isPlaying = true
        isLoading = true
        session.connect(to: self)
        session.display(book, chapter: chapter, image: artwork?(book))
        updateNowPlaying()

        preparation = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let media = try await prepare(book, chapter)
                try Task.checkCancellation()
                self?.install(media)
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
        return true
    }

    private func install(_ media: PreparedChapter) {
        currentAudioURL = media.audioURL
        cues = media.cues
        paragraphs = media.paragraphs
        updateCues()
        let item = AVPlayerItem(url: media.audioURL)
        item.audioTimePitchAlgorithm = .timeDomain
        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    if self.isLoading && self.seekID == nil { self.seek(to: self.position) }
                case .failed: self.fail(item.error ?? BookError.audio)
                default: break
                }
            }
        }
        let center = NotificationCenter.default
        for name in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
            let token = center.addObserver(forName: name, object: item, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, self.player.currentItem === item else { return }
                    if name == AVPlayerItem.failedToPlayToEndTimeNotification {
                        self.fail(note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error ?? BookError.audio)
                    } else if self.seekID == nil && self.isPlaying && !self.isLoading {
                        self.finishedChapter()
                    }
                }
            }
            itemObservers.append(token)
        }
        player.replaceCurrentItem(with: item)
    }

    func seek(to seconds: Double, autoplay: Bool = false) {
        guard let chapter, seconds.isFinite else { return }
        if autoplay, !isLoading, player.currentItem == nil, let book {
            _ = load(book, chapter, at: seconds)
            return
        }
        position = min(max(seconds, 0), chapter.durationSec)
        if autoplay { isPlaying = true }
        guard player.currentItem?.status == .readyToPlay else {
            if !isLoading && isPlaying { resume() }
            return
        }
        let id = UUID()
        seekID = id
        player.pause()
        let target = CMTime(seconds: position, preferredTimescale: 24_000)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.seekID == id else { return }
                self.seekID = nil
                guard finished else { self.fail(BookError.audio); return }
                self.isLoading = false
                if self.isPlaying && self.position >= chapter.durationSec {
                    self.finishedChapter()
                    return
                }
                if self.isPlaying { self.resume() } else { self.updateNowPlaying() }
                self.saveProgress()
            }
        }
    }

    func skip(_ seconds: Double) { seek(to: position + seconds) }

    func toggle() {
        if isPlaying { pause() } else { resume() }
    }

    func resume() {
        guard let book, let chapter else { return }
        resumeAfterInterruption = false
        guard !isLoading, seekID == nil else {
            isPlaying = true
            return
        }
        if needsRetry || player.currentItem == nil {
            _ = load(book, chapter, at: position)
        } else if position >= chapter.durationSec {
            play(book)
        } else {
            do {
                try session.activate()
                isPlaying = true
                player.defaultRate = speed
                player.play()
                updateNowPlaying()
            } catch {
                fail(error)
            }
        }
    }

    func pause() {
        resumeAfterInterruption = false
        player.pause()
        tick()
        isPlaying = false
        saveProgress()
        updateNowPlaying()
        session.deactivate()
    }

    func interrupted() {
        let wasPlaying = isPlaying
        pause()
        resumeAfterInterruption = wasPlaying
    }

    func interruptionEnded(canResume: Bool) {
        if canResume && resumeAfterInterruption { resume() }
        resumeAfterInterruption = false
    }

    func stop() {
        pause()
        discardItem()
        needsRetry = false
        book = nil
        chapter = nil
        position = 0
        setSleep(minutes: nil)
        session.disconnect()
    }

    func setSpeed(_ value: Float) {
        guard (0.5...2).contains(value) else { return }
        speed = value
        defaults.set(value, forKey: "playbackSpeed")
        player.defaultRate = value
        if isPlaying && !isLoading && seekID == nil { player.play() }
        updateNowPlaying()
    }

    func setSleep(minutes: Int?) {
        sleepTask?.cancel()
        sleepMinutes = minutes
        guard let minutes, minutes > 0 else { return }
        sleepTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Double(minutes) * 60)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.sleepMinutes = nil
            self?.pause()
        }
    }

    private func finishedChapter() {
        guard let book, let chapter else { return }
        position = chapter.durationSec
        if sleepMinutes != 0, let next = nextChapter(in: book, after: chapter),
           load(book, next, at: 0) { return }
        // Keep the exact end bookmark so resume can attempt the next chapter again.
        setSleep(minutes: nil)
        isPlaying = false
        pause()
    }

    private func nextChapter(in book: Book, after chapter: Chapter) -> Chapter? {
        guard let index = book.chapters.firstIndex(where: { $0.id == chapter.id }),
              index + 1 < book.chapters.count else { return nil }
        return book.chapters[index + 1]
    }

    private func tick() {
        guard isPlaying, !isLoading, !needsRetry, seekID == nil, let chapter else { return }
        // A queued observer callback may refer to the previous item or a superseded seek.
        let time = player.currentTime().seconds
        guard time.isFinite else { return }
        position = min(max(0, time), chapter.durationSec)
        if abs(position - lastSaved) >= 3 { saveProgress() }
    }

    private func updateNowPlaying() {
        session.update(position: position, rate: isPlaying && !isLoading ? speed : 0)
    }

    private func discardItem() {
        preparation?.cancel()
        preparation = nil
        statusObserver = nil
        itemObservers.forEach(NotificationCenter.default.removeObserver)
        itemObservers.removeAll()
        seekID = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentAudioURL = nil
        cues = []
        paragraphs = []
        currentCue = nil
        readingPosition = nil
        isLoading = false
        resumeAfterInterruption = false
    }

    private func fail(_ error: Error) {
        needsRetry = true
        pause()
        discardItem()
        onError?("本章暂时无法播放，点播放可重试。\(error.localizedDescription)")
    }

    func saveProgress() {
        guard let book, let chapter, !isLoading, !needsRetry, seekID == nil,
              player.currentItem?.status == .readyToPlay else { return }
        let record = Bookmark(chapterID: chapter.id, seconds: position)
        if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: "progress." + book.id)
            lastSaved = position
        }
    }

    func progress(for book: Book) -> (chapter: Chapter, seconds: Double, fraction: Double) {
        let point: Bookmark?
        if self.book?.id == book.id, !needsRetry, let chapter {
            point = Bookmark(chapterID: chapter.id, seconds: position)
        } else {
            point = defaults.data(forKey: "progress." + book.id)
                .flatMap { try? JSONDecoder().decode(Bookmark.self, from: $0) }
        }
        // Book.read rejects empty books. A missing chapter ID cannot identify a new location.
        let index = book.chapters.firstIndex { $0.id == point?.chapterID }
        let chapter = book.chapters[index ?? 0]
        let seconds = index == nil ? 0 : min(max(0, point?.seconds ?? 0), chapter.durationSec)
        let previous = book.chapters.prefix(index ?? 0).reduce(0) { $0 + $1.durationSec }
        let duration = book.chapters.reduce(0) { $0 + $1.durationSec }
        return (chapter, seconds, (previous + seconds) / duration)
    }

    private struct Bookmark: Codable {
        let chapterID: String
        let seconds: Double
    }
}
