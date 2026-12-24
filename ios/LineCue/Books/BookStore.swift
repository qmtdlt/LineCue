import AVFoundation
import CryptoKit
import ImageIO
import UIKit

struct Shelf: Codable, Sendable {
    var source: ShelfSource = .documents
    var entries: [ShelfEntry] = []
    var updated: Date?
}

struct ShelfEntry: Codable, Sendable {
    let book: Book
    let files: [String: Resource]
    let revision: String

    init(book: Book, files: [String: Resource], previous: ShelfEntry? = nil) throws {
        self.book = book
        self.files = files
        // Keep existing offline files accessible when a legacy shelf gains checksums.
        if let previous, previous.book == book, previous.files.count == files.count,
           files.allSatisfy({ path, file in previous.files[path].map(file.matches) == true }) {
            revision = previous.revision
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(files.mapValues(\.cacheIdentity))
        revision = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    var audioBytes: Int64 {
        book.chapters.reduce(0) { $0 + (files[$1.audioFile]?.size ?? 0) }
    }
}

/// Scan metadata first. Only the manifest and thumbnail need file contents at this stage.
actor BookStore {
    private let fm = FileManager.default
    private let base: URL
    private let scratch: URL

    init(base: URL = URL.applicationSupportDirectory.appending(path: "Library"),
         scratch: URL = URL.cachesDirectory.appending(path: "Chapters")) {
        self.base = base
        self.scratch = scratch
    }

    private var index: URL { base.appending(path: "Shelf.json") }
    private var offline: URL { base.appending(path: "Offline") }
    private var covers: URL { base.appending(path: "Art") }

    private func directory(_ url: URL) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func restore() throws -> Shelf {
        guard fm.fileExists(atPath: index.path) else { return Shelf() }
        return try JSONDecoder().decode(Shelf.self, from: Data(contentsOf: index))
    }

    func save(_ shelf: Shelf) throws {
        try directory(base)
        var folder = base
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try JSONEncoder().encode(shelf).write(to: index, options: .atomic)
    }

    func scan(_ source: ShelfSource, previous: Shelf? = nil) async throws -> (Shelf, [String]) {
        let prior = source.isDrive && previous?.source == source ? previous : nil
        let children = try await source.children(source.root)
        // A previously selected book directory can itself be the root of the scan.
        if children.contains(where: { !$0.folder && $0.name == "book.json" }) {
            let entry = try await scanBook(in: source.root, items: children, from: source, previous: prior)
            return (Shelf(source: source, entries: [entry], updated: Date()), [])
        }

        let folderNames = Set(children.filter(\.folder).map(\.name))
        var entries = [ShelfEntry]()
        var errors = [String]()
        var ids = Set<String>()
        var ambiguous = Set<String>()
        for name in folderNames.sorted() {
            try Task.checkCancellation()
            do {
                let folder = try children.unique(named: name, folder: true)
                let items = try await source.children(folder.id)
                guard items.contains(where: { $0.name == "book.json" }) else { continue }
                let entry = try await scanBook(in: folder.id, items: items, from: source, previous: prior)
                guard ids.insert(entry.book.id).inserted else {
                    ambiguous.insert(entry.book.id)
                    throw BookError.duplicate(entry.book.title)
                }
                entries.append(entry)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A transient provider failure must never shrink the saved offline shelf.
                if case BookError.changed = error { throw error }
                guard error is BookError || error is DecodingError else { throw error }
                errors.append("\(name) · \(error.localizedDescription)")
            }
        }
        entries.removeAll { ambiguous.contains($0.book.id) }
        return (Shelf(source: source, entries: entries, updated: Date()), errors)
    }

    private func scanBook(in folderID: String, items: [Resource], from source: ShelfSource,
                          previous: Shelf?) async throws -> ShelfEntry {
        let manifest = try items.unique(named: "book.json", folder: false)
        let manifestURL = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: manifestURL) }
        try await source.fetch(manifest, to: manifestURL)
        let book = try Book.read(Data(contentsOf: manifestURL))
        var tree = [folderID: items]
        var files = ["book.json": manifest]
        for path in book.paths {
            let components = path.components(separatedBy: "/")
            var parent = folderID
            for component in components.dropLast() {
                parent = try (tree[parent] ?? []).unique(named: component, folder: true).id
                if tree[parent] == nil { tree[parent] = try await source.children(parent) }
            }
            files[path] = try (tree[parent] ?? []).unique(named: components.last!, folder: false)
        }
        let entry = try ShelfEntry(book: book, files: files, previous: previous?.entries.first { $0.book.id == book.id })
        if let path = book.coverFile, let cover = files[path] {
            let target = covers.appending(path: entry.revision)
            if !fm.fileExists(atPath: target.path) {
                try directory(covers)
                // URL caches resource values, including file size, even after replacing a file.
                let coverURL = fm.temporaryDirectory.appending(path: UUID().uuidString)
                defer { try? fm.removeItem(at: coverURL) }
                try await source.fetch(cover, to: coverURL)
                guard let data = thumbnail(coverURL)?.jpegData(compressionQuality: 0.91) else {
                    throw BookError.missing(path)
                }
                try data.write(to: target, options: .atomic)
            }
        }
        return entry
    }

    private func thumbnail(_ file: URL) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 850, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    nonisolated func hasTemporaryChapter(_ chapter: Chapter, in entry: ShelfEntry) -> Bool {
        guard let index = entry.book.chapters.firstIndex(of: chapter) else { return false }
        let dir = scratch.appending(path: entry.revision)
        return ["json", "m4a"].allSatisfy {
            FileManager.default.fileExists(atPath: dir.appending(path: "\(index).\($0)").path)
        }
    }

    func cachedIDs(in shelf: Shelf) -> Set<String> {
        Set(shelf.entries.filter(cached).map { $0.book.id })
    }

    func art(_ entry: ShelfEntry) -> UIImage? {
        guard entry.book.coverFile != nil else { return nil }
        return UIImage(contentsOfFile: covers.appending(path: entry.revision).path)
    }

    func cached(_ entry: ShelfEntry) -> Bool {
        let folder = offline.appending(path: entry.revision)
        return entry.book.chapters.indices.allSatisfy { i in
            let audio = folder.appending(path: "\(i).m4a")
            let text = folder.appending(path: "\(i).json")
            return fm.fileExists(atPath: audio.path) && fm.fileExists(atPath: text.path)
        }
    }

    func clear(_ entry: ShelfEntry) throws {
        for dir in [offline, scratch] {
            let url = dir.appending(path: entry.revision)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        }
    }

    func clearDownloads() throws {
        for url in [offline, scratch] where fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
    }

    func footprint() -> Int64 {
        [offline, scratch].reduce(0) { bytes, url in
            guard let paths = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
                return bytes
            }
            var total = bytes
            for case let path as URL in paths {
                if let values = try? path.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                   values.isRegularFile == true { total += Int64(values.fileSize ?? 0) }
            }
            return total
        }
    }

    func download(_ entry: ShelfEntry, from source: ShelfSource,
                  progress: @Sendable (Double) async -> Void) async throws {
        try directory(offline)
        let folder = offline.appending(path: entry.revision)
        let staging = base.appending(path: "partial-\(UUID().uuidString)")
        try directory(staging)
        defer { try? fm.removeItem(at: staging) }
        let chapters = entry.book.chapters
        for (i, chapter) in chapters.enumerated() {
            try Task.checkCancellation()
            _ = try await load(entry, source, chapter, in: staging)
            await progress(Double(i + 1) / Double(chapters.count))
        }
        try Task.checkCancellation()
        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
        try fm.moveItem(at: staging, to: folder)
        // The current AVPlayerItem may still be reading from scratch until the next launch.
    }

    func prepare(_ entry: ShelfEntry, from source: ShelfSource, chapter: Chapter) async throws -> PreparedChapter {
        let saved = cached(entry)
        let dir = (saved ? offline : scratch).appending(path: entry.revision)
        try directory(dir)
        return try await load(entry, source, chapter, in: dir)
    }

    private func load(_ entry: ShelfEntry, _ source: ShelfSource, _ chapter: Chapter, in dir: URL) async throws -> PreparedChapter {
        guard let i = entry.book.chapters.firstIndex(of: chapter) else { throw BookError.changed }
        let audio = dir.appending(path: "\(i).m4a")
        let text = dir.appending(path: "\(i).json")
        for (path, destination) in [(chapter.textFile, text), (chapter.audioFile, audio)] {
            try Task.checkCancellation()
            guard let resource = entry.files[path] else { throw BookError.missing(path) }
            if fm.fileExists(atPath: destination.path) { continue }
            let temp = dir.appending(path: UUID().uuidString)
            defer { try? fm.removeItem(at: temp) }
            let prior = scratch.appending(path: entry.revision).appending(path: destination.lastPathComponent)
            if prior != destination, fm.fileExists(atPath: prior.path) {
                try fm.copyItem(at: prior, to: temp)
                if let checksum = resource.sha256Checksum {
                    do {
                        try DriveAPI.verifyContents(of: temp, expected: checksum)
                    } catch DriveError.invalidDownload {
                        // The player may still be using the original scratch file.
                        try fm.removeItem(at: temp)
                    }
                }
            }
            if !fm.fileExists(atPath: temp.path) {
                try await source.fetch(resource, to: temp)
            }
            try Task.checkCancellation()
            if !fm.fileExists(atPath: destination.path) { try fm.moveItem(at: temp, to: destination) }
        }
        do {
            let timeline = try Transcript.read(Data(contentsOf: text), for: chapter)
            let asset = AVURLAsset(url: audio)
            let duration = try await asset.load(.duration).seconds
            guard abs(duration - chapter.durationSec) < 0.1,
                  try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw BookError.audio }
            return PreparedChapter(audioURL: audio, cues: timeline.cues ?? [], paragraphs: timeline.plainParagraphs ?? [])
        } catch {
            if !Task.isCancelled && dir.deletingLastPathComponent().standardizedFileURL.path == scratch.standardizedFileURL.path {
                try? fm.removeItem(at: text)
                try? fm.removeItem(at: audio)
            }
            throw error
        }
    }

    func discardInterruptedDownloads() {
        if let files = try? fm.contentsOfDirectory(at: scratch, includingPropertiesForKeys: nil) {
            for dir in files where fm.fileExists(atPath: offline.appending(path: dir.lastPathComponent).path) {
                try? fm.removeItem(at: dir)
            }
        }
        guard let items = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else { return }
        for file in items where file.lastPathComponent.hasPrefix("partial-") { try? fm.removeItem(at: file) }
    }
}
