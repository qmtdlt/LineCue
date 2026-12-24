import Network
import SwiftUI

@MainActor @Observable
final class Library {
    private(set) var shelf = Shelf()
    private(set) var hidden: Set<String>
    private(set) var syncing = false
    private(set) var ready = false
    private(set) var message: String?
    private(set) var usage: Int64 = 0
    private(set) var downloads = [String: Double]()
    private(set) var cachedIDs = Set<String>()
    private(set) var artwork = [String: UIImage]()
    private var colors = [String: Color]()
    private var tasks = [String: Task<Void, Never>]()
    private let store: BookStore
    private let defaults: UserDefaults
    private weak var player: Playback?
    private let network = NWPathMonitor()
    private var disconnected = false
    var offline: Bool { disconnected && shelf.source.isDrive }
    var errorMessage: String?
    var pendingRemoval: Book?

    init(store: BookStore = BookStore(), defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        hidden = Set(defaults.stringArray(forKey: "hiddenBookIDs") ?? [])
    }

    var books: [Book] { shelf.entries.map(\.book).filter { !hidden.contains($0.id) } }
    var hiddenBooks: [Book] { shelf.entries.map(\.book).filter { hidden.contains($0.id) } }

    func start(_ playback: Playback) async {
        guard !ready else { return }
        player = playback
        network.pathUpdateHandler = { [weak self] path in
            let disconnected = path.status == .unsatisfied
            Task { @MainActor in self?.disconnected = disconnected }
        }
        network.start(queue: DispatchQueue(label: "LineCue.network"))
        playback.canOpen = { [weak self] book, chapter in
            guard let self else { return false }
            guard self.offline && !self.isCached(book) else { return true }
            guard let entry = self.shelf.entries.first(where: { $0.book.id == book.id }) else { return false }
            return self.store.hasTemporaryChapter(chapter, in: entry)
        }
        playback.onError = { [weak self] in self?.errorMessage = $0 }
        playback.artwork = { [weak self] in self?.artwork[$0.id] }
        playback.prepare = { [weak self] book, chapter in
            guard let self, let entry = self.shelf.entries.first(where: { $0.book == book }) else {
                throw BookError.changed
            }
            return try await self.store.prepare(entry, from: self.shelf.source, chapter: chapter)
        }
        await store.discardInterruptedDownloads()
        do {
            let saved = try await store.restore()
            await apply(saved)
        } catch {
            message = "无法读取上次的书架，请重新选择目录。"
        }
        ready = true
        if shelf.source == .samples {
            await refresh(from: ShelfSource.sampleURL == nil ? .documents : .samples)
        } else if shelf.source == .documents {
            let firstLaunch = shelf.updated == nil
            await refresh()
            if firstLaunch, shelf.entries.isEmpty, message == nil, ShelfSource.sampleURL != nil {
                await refresh(from: .samples)
            }
        }
    }

    func refresh(from selected: ShelfSource? = nil) async {
        guard !syncing else { return }
        do {
            try await sync(selected ?? shelf.source)
        } catch is CancellationError {
            return
        } catch {
            message = "未能刷新，已保留原书架。\(error.localizedDescription)"
        }
    }

    private func sync(_ source: ShelfSource) async throws {
        syncing = true
        defer { syncing = false }
        let (result, issues) = try await store.scan(source, previous: shelf)
        try Task.checkCancellation()
        try await store.save(result)
        if source != shelf.source {
            cancelAll()
            if shelf.source.isDrive && !source.isDrive { DriveAPI.signOut() }
        }
        await apply(result)
        message = issues.isEmpty ? nil : "有 \(issues.count) 项无法加载。\(issues.prefix(3).joined(separator: "；"))"
    }

    private func apply(_ result: Shelf) async {
        var images = [String: UIImage]()
        var palette = [String: Color]()
        for entry in result.entries {
            let id = entry.book.id
            if let image = await store.art(entry) {
                images[id] = image
                palette[id] = image.coverTint
            }
        }
        let offline = await store.cachedIDs(in: result)
        if let active = player?.book {
            let current = shelf.entries.first { $0.book.id == active.id }
            let replacement = result.entries.first { $0.book.id == active.id }
            if result.source != shelf.source || current?.revision != replacement?.revision {
                player?.stop()
            }
        }
        shelf = result
        artwork = images
        colors = palette
        cachedIDs = offline
        usage = await store.footprint()
    }

    func theme(for book: Book) -> Color {
        colors[book.id] ?? CoverPalette.forBook(book).ink
    }

    func dismissMessage() { message = nil }

    deinit { network.cancel() }

    func hide(_ book: Book) {
        if player?.book?.id == book.id { player?.stop() }
        hidden.insert(book.id)
        defaults.set(Array(hidden), forKey: "hiddenBookIDs")
    }

    func restore(_ book: Book) {
        hidden.remove(book.id)
        defaults.set(Array(hidden), forKey: "hiddenBookIDs")
    }

    func isCached(_ book: Book) -> Bool { cachedIDs.contains(book.id) }

    func cacheLabel(for book: Book) -> String {
        if let progress = downloads[book.id] { return "缓存 \(Int(progress * 100))%" }
        return isCached(book) ? "已缓存" : "离线缓存"
    }

    func toggleCache(_ book: Book, confirmed: Bool = false) {
        let id = book.id
        if let task = tasks[id] { task.cancel(); return }
        guard let entry = shelf.entries.first(where: { $0.book == book }) else { return }
        let source = shelf.source
        let deleting = isCached(book)
        if offline && !deleting {
            errorMessage = "当前离线，联网后才能下载整本书。"
            return
        }
        if deleting && player?.book?.id == id {
            guard confirmed else { pendingRemoval = book; return }
            player?.stop()
        }
        downloads[id] = 0
        tasks[id] = Task {
            defer { tasks[id] = nil; downloads[id] = nil }
            var target = entry
            do {
                if deleting {
                    try await store.clear(entry)
                } else {
                    // Upgrade an old saved Drive listing before transferring any large files.
                    if source.isDrive && entry.files.values.allSatisfy({ $0.sha256Checksum == nil }) {
                        try Task.checkCancellation()
                        guard shelf.source == source else { throw BookError.changed }
                        guard !syncing else {
                            errorMessage = "书架正在刷新，请刷新完成后再缓存。"
                            return
                        }
                        try await sync(source)
                        try Task.checkCancellation()
                        guard shelf.source == source,
                              let updated = shelf.entries.first(where: { $0.book == book }) else {
                            throw BookError.changed
                        }
                        target = updated
                    }
                    try await store.download(target, from: source) { [weak self] fraction in
                        await self?.setProgress(fraction, id: id)
                    }
                }
            } catch {
                if !Task.isCancelled { errorMessage = "《\(book.title)》缓存操作失败。\(error.localizedDescription)" }
            }
            let cached = await store.cached(target)
            if shelf.entries.contains(where: { $0.revision == target.revision }) {
                if cached { cachedIDs.insert(id) } else { cachedIDs.remove(id) }
            }
            usage = await store.footprint()
        }
    }

    private func setProgress(_ value: Double, id: String) { downloads[id] = value }

    private func cancelAll() {
        for task in tasks.values { task.cancel() }
    }

    func updateUsage() async { usage = await store.footprint() }

    func clearDownloads() async {
        cancelAll()
        player?.stop()
        do {
            try await store.clearDownloads()
            cachedIDs = []
        } catch { errorMessage = error.localizedDescription }
        await updateUsage()
    }
}
