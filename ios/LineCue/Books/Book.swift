import Foundation

struct Book: Identifiable, Codable, Equatable, Sendable {
    let schemaVersion: Int
    let id: String
    let title: String
    let author: String
    let sourceFile: String
    let coverFile: String?
    let chapters: [Chapter]

    static func read(_ data: Data) throws -> Book {
        let book = try JSONDecoder().decode(Book.self, from: data)
        guard book.schemaVersion == 1 else { throw BookError.unsupported }
        guard book.id.utf8.count == 20, book.id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              !book.title.isBlank, !book.chapters.isEmpty else { throw BookError.invalid }
        var ids = Set<String>()
        var files = Set<String>()
        for path in book.paths + ["book.json"] {
            try validatePath(path)
            guard files.insert(path).inserted else { throw BookError.invalid }
        }
        for chapter in book.chapters {
            guard !chapter.id.isBlank, ids.insert(chapter.id).inserted,
                  chapter.durationSec > 0, chapter.durationSec < Double(Int32.max) else { throw BookError.invalid }
            var previous = -1.0
            for marker in chapter.subsections {
                guard !marker.id.isBlank, ids.insert(marker.id).inserted,
                      marker.startSec >= 0, marker.startSec > previous,
                      marker.startSec < chapter.durationSec else { throw BookError.invalid }
                previous = marker.startSec
            }
        }
        return book
    }

    var paths: [String] {
        [sourceFile, coverFile].compactMap { $0 } + chapters.flatMap { [$0.audioFile, $0.textFile] }
    }

    static func validatePath(_ path: String) throws {
        guard !path.contains("\\"), !path.contains(":"), !path.contains("\0"),
              path.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw BookError.unsafePath
        }
    }
}

struct Chapter: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let title: String
    let audioFile: String
    let textFile: String
    let durationSec: Double
    let subsections: [Subsection]
}

struct Subsection: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let title: String
    let startSec: Double
}

struct Cue: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let text: String
    let startSec: Double
    let endSec: Double
    let subsectionId: String?

    // Older exports kept XHTML source wrapping inside cues. Paragraphs and
    // explicit <br> elements already start separate cues.
    var displayText: String {
        guard text.contains(where: \.isNewline) else { return text }
        return text.replacingOccurrences(
            of: #"(?<=[\u3400-\u9fff、。！？：；，])[ \t]*[\r\n]+[ \t]*(?=[\u3400-\u9fff、。！？：；，])"#,
            with: "", options: .regularExpression
        ).replacingOccurrences(of: #"[ \t]*[\r\n]+[ \t]*"#, with: " ", options: .regularExpression)
    }
}

struct PreparedChapter: Sendable {
    let audioURL: URL
    let cues: [Cue]
    let paragraphs: [String]
}

struct Transcript: Decodable, Sendable {
    let id: String
    let title: String
    let durationSec: Double
    let subsections: [Subsection]
    let cues: [Cue]?
    // Optional extension for older resources with readable text but no timings.
    let plainParagraphs: [String]?

    static func read(_ data: Data, for chapter: Chapter) throws -> Transcript {
        let text = try JSONDecoder().decode(Transcript.self, from: data)
        guard text.id == chapter.id, text.durationSec == chapter.durationSec,
              text.subsections == chapter.subsections else { throw BookError.timeline }
        guard let cues = text.cues, !cues.isEmpty else {
            guard let paragraphs = text.plainParagraphs, paragraphs.contains(where: { !$0.isBlank })
            else { throw BookError.timeline }
            return text
        }
        var ids = Set<String>()
        var previousEnd = 0.0
        var index = 0
        var sectionID: String?
        for cue in cues {
            guard !cue.id.isBlank, ids.insert(cue.id).inserted, !cue.text.isBlank,
                  previousEnd <= cue.startSec, cue.startSec < cue.endSec, cue.endSec <= chapter.durationSec
            else { throw BookError.timeline }
            if sectionID != cue.subsectionId {
                guard index < chapter.subsections.count,
                      chapter.subsections[index].id == cue.subsectionId,
                      chapter.subsections[index].startSec == cue.startSec else { throw BookError.timeline }
                index += 1
                sectionID = cue.subsectionId
            }
            previousEnd = cue.endSec
        }
        guard index == chapter.subsections.count else { throw BookError.timeline }
        return text
    }
}

private extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

enum BookError: LocalizedError {
    case unsupported, invalid, unsafePath, timeline, audio, access, changed
    case missing(String), duplicate(String)

    var errorDescription: String? {
        switch self {
        case .unsupported: "暂不支持这个版本的书籍清单。"
        case .invalid: "书籍清单不完整或格式有误。"
        case .unsafePath: "资源路径超出了书籍目录。"
        case .timeline: "原文时间轴与章节不匹配或存在重叠。"
        case .audio: "音频无法播放或与章节时长不符。"
        case .access: "无法打开书架，请重新选择文件夹。"
        case .changed: "书籍文件已有变化，请刷新书架。"
        case .missing(let name): "未找到有效文件「\(name)」。"
        case .duplicate(let name): "发现重复的「\(name)」，请整理书架后刷新。"
        }
    }
}
