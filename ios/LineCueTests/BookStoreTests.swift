import XCTest
@testable import LineCue

final class BookStoreTests: XCTestCase {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var books: URL { root.appending(path: "电子书", directoryHint: .isDirectory) }
    private var store: BookStore {
        BookStore(base: root.appending(path: "library"), scratch: root.appending(path: "scratch"))
    }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func manifest(id: String = "ab0123456789abcdef00", audio: String = "audio/01.m4a",
                          sections: [Subsection] = [], coverFile: String? = nil) throws -> Data {
        let chapter = Chapter(id: "ch01", title: "出海", audioFile: audio, textFile: "text/01.json",
                              durationSec: 4, subsections: sections)
        let book = Book(schemaVersion: 1, id: id, title: "岛上", author: "林舟", sourceFile: "source.epub",
                        coverFile: coverFile, chapters: [chapter])
        return try JSONEncoder().encode(book)
    }

    func testManifestRejectsEscapesAndResourceAliases() throws {
        for path in ["", "/file", "../file", "a/../file", "a/./file", "a//file", "a/",
                     "a\\file", "a\0file", "file:other", "https://example.org/book"] {
            let data = try manifest(audio: path)
            XCTAssertThrowsError(try Book.read(data), path) { error in
                guard case BookError.unsafePath = error else { return XCTFail("\(error)") }
            }
        }
        for path in ["book.json", "source.epub", "text/01.json"] {
            XCTAssertThrowsError(try Book.read(manifest(audio: path)), path)
        }
        XCTAssertThrowsError(try Book.read(manifest(id: "../not-a-book")))
        let later = Subsection(id: "a", title: "甲", startSec: 2)
        let earlier = Subsection(id: "b", title: "乙", startSec: 1)
        XCTAssertThrowsError(try Book.read(manifest(sections: [later, earlier])))
        XCTAssertThrowsError(try Book.read(manifest(sections: [earlier, earlier])))
    }

    func testNameResolutionRejectsAmbiguityBeforeSelectingAType() throws {
        let file = Resource(id: "1", name: "book.json", folder: false, size: 12, version: "1")
        let second = Resource(id: "2", name: file.name, folder: false, size: 12, version: "1")
        let folder = Resource(id: "3", name: file.name, folder: true, size: nil, version: "1")
        let empty = Resource(id: "4", name: file.name, folder: false, size: 0, version: "1")
        XCTAssertEqual(try [file].unique(named: file.name, folder: false), file)
        for collision in [second, folder] {
            XCTAssertThrowsError(try [file, collision].unique(named: file.name, folder: false)) { error in
                guard case BookError.duplicate(let name) = error else { return XCTFail("\(error)") }
                XCTAssertEqual(name, file.name)
            }
        }
        XCTAssertThrowsError(try [folder].unique(named: file.name, folder: false))
        XCTAssertThrowsError(try [empty].unique(named: file.name, folder: false))
    }

    private func decode(_ chapter: Chapter, cues: [Cue]?, paragraphs: [String]? = nil) throws -> Transcript {
        struct TextFile: Encodable {
            let id, title: String
            let durationSec: Double
            let subsections: [Subsection]
            let cues: [Cue]?
            let plainParagraphs: [String]?
        }
        let text = TextFile(id: chapter.id, title: chapter.title, durationSec: chapter.durationSec,
                            subsections: chapter.subsections, cues: cues, plainParagraphs: paragraphs)
        return try Transcript.read(JSONEncoder().encode(text), for: chapter)
    }

    private func line(_ id: String, _ start: Double, _ end: Double, section: String? = nil) -> Cue {
        Cue(id: id, text: "岸边还有3艘船。", startSec: start, endSec: end, subsectionId: section)
    }

    func testDisplayReflowsSourceLinesWithoutChangingCachedCues() throws {
        let chapter = try XCTUnwrap(Book.read(manifest()).chapters.first)
        let source = "I\nwalked away \r\n  and waved. 风\n起了，\n海 面亮了。"
        let cue = Cue(id: "a", text: source, startSec: 0.5, endSec: 3, subsectionId: nil)
        let decoded = try XCTUnwrap(decode(chapter, cues: [cue]).cues?.first)
        XCTAssertEqual(decoded.displayText, "I walked away and waved. 风起了，海 面亮了。")
        XCTAssertEqual(decoded, cue)
    }

    func testGapsIntroductionAndChapterWithoutSubsections() throws {
        let intro = line("a", 0.125, 1)
        let withoutSections = try XCTUnwrap(Book.read(manifest()).chapters.first)
        let lines = [intro, line("b", 1.75, 4)]
        XCTAssertEqual(try decode(withoutSections, cues: lines).cues, lines)

        let section = Subsection(id: "s1", title: "渡口", startSec: 2)
        let chapter = try XCTUnwrap(Book.read(manifest(sections: [section])).chapters.first)
        let timed = [intro, line("b", 2, 3, section: "s1"), line("c", 3, 4, section: "s1")]
        XCTAssertEqual(try decode(chapter, cues: timed).cues, timed)
        XCTAssertThrowsError(try decode(chapter, cues: [intro]))
        XCTAssertThrowsError(try decode(chapter, cues: [intro, line("b", 2.01, 3, section: "s1")]))
        XCTAssertThrowsError(try decode(chapter, cues: [intro, line("b", 2, 3, section: "other")]))
    }

    func testInvalidCuesCannotBeSilentlyConvertedToPlainText() throws {
        let chapter = try XCTUnwrap(Book.read(manifest()).chapters.first)
        let first = line("a", 0, 1)
        for lines in [[line("a", -0.1, 1)], [line("a", 1, 1)], [line("a", 0, 4.001)],
                      [first, line("b", 0.999, 2)], [first, line("a", 1, 2)]] {
            XCTAssertThrowsError(try decode(chapter, cues: lines, paragraphs: ["正文"])) { error in
                guard case BookError.timeline = error else { return XCTFail("\(error)") }
            }
        }
        XCTAssertThrowsError(try decode(chapter, cues: nil))
        XCTAssertThrowsError(try decode(chapter, cues: [], paragraphs: [" \n"]))
        let plain = try decode(chapter, cues: nil, paragraphs: ["一段", "二段"])
        XCTAssertNil(plain.cues)
        XCTAssertEqual(plain.plainParagraphs, ["一段", "二段"])
    }

    // Metadata-only fixtures. Scanning must not decode the chapter audio or timing data.
    @discardableResult
    private func publish(_ name: String, id: String = "ab0123456789abcdef00") throws -> URL {
        let folder = books.appending(path: name, directoryHint: .isDirectory)
        for path in ["source.epub", "audio/01.m4a", "text/01.json"] {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1, 2, 3]).write(to: url)
        }
        try manifest(id: id).write(to: folder.appending(path: "book.json"))
        return folder
    }

    func testShelfScanLoadsCoverWithDifferentSizeFromManifest() async throws {
        let folder = try publish("有封面")
        // Synthetic 1 × 1 RGB PNG.
        let cover = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNw7CwCAAJLAT13mxsHAAAAAElFTkSuQmCC"))
        let data = try manifest(coverFile: "cover.png")
        XCTAssertNotEqual(cover.count, data.count)
        try cover.write(to: folder.appending(path: "cover.png"))
        try data.write(to: folder.appending(path: "book.json"))

        let library = store
        let (shelf, errors) = try await library.scan(.folder(books))
        XCTAssertTrue(errors.isEmpty)
        XCTAssertEqual(shelf.entries.count, 1)
        let entry = try XCTUnwrap(shelf.entries.first)
        let art = await library.art(entry)
        XCTAssertNotNil(art)
    }

    func testSingleBookFolderUsesRelativePathsAndRejectsMissingAudio() async throws {
        let folder = try publish("单本书")
        let source = try ShelfSource.folder(folder)
        let library = store
        let (shelf, errors) = try await library.scan(source)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertEqual(shelf.entries.count, 1)
        let entry = try XCTUnwrap(shelf.entries.first)
        for path in ["book.json", "source.epub", "audio/01.m4a", "text/01.json"] {
            XCTAssertEqual(entry.files[path]?.id, path)
        }

        try FileManager.default.removeItem(at: folder.appending(path: "audio/01.m4a"))
        do {
            _ = try await library.scan(source)
            XCTFail("缺失音频的单书目录不应通过扫描")
        } catch BookError.missing(let file) {
            XCTAssertEqual(file, "01.m4a")
        }
    }

    func testScanSkipsUnpublishedReportsIncompleteAndPersistsOnlyValidBook() async throws {
        try publish("成品")
        try FileManager.default.removeItem(at: publish("同步中").appending(path: "book.json"))
        try FileManager.default.removeItem(at: publish("缺音频").appending(path: "audio/01.m4a"))
        let library = store
        let (shelf, errors) = try await library.scan(.folder(books))
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(try XCTUnwrap(errors.first).contains("缺音频"))
        XCTAssertEqual(shelf.entries.count, 1)
        let entry = try XCTUnwrap(shelf.entries.first)
        XCTAssertEqual(entry.audioBytes, 3)
        XCTAssertEqual(entry.files["text/01.json"]?.id, "成品/text/01.json")
        XCTAssertNil(entry.book.coverFile)
        try await library.save(shelf)
        let restored = try await store.restore()
        XCTAssertEqual(restored.source, shelf.source)
        XCTAssertEqual(restored.entries.first?.book, entry.book)
        XCTAssertEqual(restored.entries.first?.revision, entry.revision)
    }

    func testDuplicateBookIDExcludesBothCopiesWithoutHidingOtherBooks() async throws {
        try publish("副本一")
        try publish("副本二")
        try publish("另一本", id: "00000000000000000002")
        let (shelf, errors) = try await store.scan(.folder(books))
        XCTAssertEqual(shelf.entries.map(\.book.id), ["00000000000000000002"])
        XCTAssertFalse(errors.isEmpty)
    }

    func testLinksAreExcludedAndIntermediateLinkIsRecheckedBeforeCopy() async throws {
        let fm = FileManager.default
        let folder = try publish("样书")
        let source = try ShelfSource.folder(books)
        let (shelf, _) = try await store.scan(source)
        let audio = try XCTUnwrap(shelf.entries.first?.files["audio/01.m4a"])
        let outside = root.appending(path: "其他目录")
        let directory = folder.appending(path: "audio")
        try fm.moveItem(at: directory, to: outside)
        try fm.createSymbolicLink(at: directory, withDestinationURL: outside)
        try fm.createSymbolicLink(at: books.appending(path: "外链"), withDestinationURL: outside)
        let children = try await source.children(source.root)
        XCTAssertFalse(children.contains { $0.name == "外链" })
        let destination = root.appending(path: "copy")
        do {
            try await source.fetch(audio, to: destination)
            XCTFail("不应追踪跨目录的符号链接")
        } catch BookError.unsafePath {}
        XCTAssertFalse(fm.fileExists(atPath: destination.path))
        let (after, errors) = try await store.scan(source)
        XCTAssertTrue(after.entries.isEmpty)
        XCTAssertEqual(errors.count, 1)
    }

    func testDriveShelfUsesContentIdentityAndPreservesUnchangedLegacyCache() throws {
        let book = try Book.read(manifest())
        let path = book.chapters[0].audioFile
        let legacyData = Data(#"{"id":"a","name":"01.m4a","folder":false,"size":10,"version":"4"}"#.utf8)
        let original = try JSONDecoder().decode(Resource.self, from: legacyData)
        XCTAssertNil(original.sha256Checksum)
        let legacy = try ShelfEntry(book: book, files: [path: original])
        func entry(_ version: String, _ digest: String, previous: ShelfEntry? = nil) throws -> ShelfEntry {
            let file = Resource(id: "a", name: "01.m4a", folder: false, size: 10, version: version,
                                sha256Checksum: String(repeating: digest, count: 64))
            return try ShelfEntry(book: book, files: [path: file], previous: previous)
        }
        let upgraded = try entry("4", "a", previous: legacy)
        XCTAssertEqual(upgraded.revision, legacy.revision)
        XCTAssertNotNil(upgraded.files[path]?.sha256Checksum)
        let restored = try JSONDecoder().decode(ShelfEntry.self, from: JSONEncoder().encode(upgraded))
        XCTAssertEqual(try entry("5", "a", previous: restored).revision, legacy.revision)
        XCTAssertNotEqual(try entry("5", "a", previous: legacy).revision, legacy.revision)
        XCTAssertNotEqual(try entry("4", "b", previous: restored).revision, restored.revision)
        XCTAssertEqual(try entry("4", "a").revision, try entry("5", "a").revision)
        XCTAssertNotEqual(try entry("4", "a").revision, try entry("4", "b").revision)
    }

    func testChangedResourceDoesNotCommitPartialDownload() async throws {
        let folder = try publish("样书")
        let source = try ShelfSource.folder(books)
        let library = store
        let (shelf, _) = try await library.scan(source)
        let entry = try XCTUnwrap(shelf.entries.first)
        try Data([1, 2, 3, 4]).write(to: folder.appending(path: "audio/01.m4a"))
        do {
            try await library.download(entry, from: source) { _ in XCTFail("缓存尚未成功") }
            XCTFail("不应将已更新的文件写入旧缓存")
        } catch BookError.changed {}
        let cached = await library.cached(entry)
        XCTAssertFalse(cached)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "library").path)
        XCTAssertFalse(files.contains { $0.hasPrefix("partial-") })
        let (updated, _) = try await library.scan(source)
        let replacement = try XCTUnwrap(updated.entries.first)
        XCTAssertEqual(entry.book.id, replacement.book.id)
        XCTAssertNotEqual(entry.revision, replacement.revision)
    }
}
