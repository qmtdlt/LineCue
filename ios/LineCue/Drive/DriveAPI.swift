import CryptoKit
import Foundation

struct DriveNode: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let isFolder: Bool
    let size: Int64?
    let version: String
    var sha256Checksum: String?
}

enum DriveError: LocalizedError {
    case configuration, login, account, permission, missing, incomplete, unavailable, invalidDownload

    var errorDescription: String? {
        switch self {
        case .configuration: "此版本未配置 Google 登录。请开发者设置 iOS 客户端 ID 和对应的回调 URL 方案。"
        case .login: "无法连接 Google 账号，请检查网络并重新登录。"
        case .account: "登录账号与书架不符，请用原账号登录或重新选择目录。"
        case .permission: "无法读取此内容，请检查 Google Drive 的只读授权和文件权限。"
        case .missing: "找不到云端文件或目录，请刷新书架。"
        case .incomplete: "Google Drive 返回的目录不完整，请重新刷新。"
        case .unavailable: "Google Drive 暂时无法访问，请稍后重试。"
        case .invalidDownload: "下载的文件校验失败，请重新下载。"
        }
    }
}

enum DriveAPI {
    private static let session = URLSession(configuration: .ephemeral)
    private static let folderType = "application/vnd.google-apps.folder"
    private static let shortcutType = "application/vnd.google-apps.shortcut"

    private struct Page: Decodable {
        struct Entry: Decodable {
            let id, name, mimeType: String
            let version, size, sha256Checksum: String?
            let trashed: Bool?
        }

        let files: [Entry]
        let nextPageToken: String?
        let incompleteSearch: Bool?
    }

    static func children(of folderID: String, accountID: String) async throws -> [DriveNode] {
        try await list(folderID) { url in
            try await metadata(url, accountID: accountID)
        }
    }

    private static func metadata(_ url: URL, accountID: String) async throws -> Data {
        let request = try await authorizedRequest(url, accountID: accountID)
        let (data, response) = try await session.data(for: request)
        try await check(response, accountID: accountID)
        return data
    }

    // Keep listing independent of OAuth so pages can be exercised with offline fixtures.
    static func list(_ folderID: String, load: (URL) async throws -> Data) async throws -> [DriveNode] {
        guard validID(folderID) else { throw DriveError.missing }
        let query = "'\(folderID)' in parents and trashed = false and mimeType != '\(shortcutType)'"
        var nodes: [DriveNode] = []
        var seenTokens = Set<String>()
        var seenIDs = Set<String>()
        var next: String?
        repeat {
            try Task.checkCancellation()
            var items = [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "spaces", value: "drive"),
                URLQueryItem(name: "pageSize", value: "1000"),
                URLQueryItem(name: "fields", value: "nextPageToken,incompleteSearch,files(id,name,mimeType,version,size,trashed,sha256Checksum)")
            ]
            if let next {
                guard seenTokens.insert(next).inserted else { throw DriveError.incomplete }
                items.append(URLQueryItem(name: "pageToken", value: next))
            }
            let data = try await load(endpoint(items: items))
            guard let page = try? JSONDecoder().decode(Page.self, from: data),
                  page.incompleteSearch != true else { throw DriveError.incomplete }
            for file in page.files where file.trashed != true && file.mimeType != shortcutType {
                guard validID(file.id), seenIDs.insert(file.id).inserted,
                      let version = file.version, !version.isEmpty else { throw DriveError.incomplete }
                let checksum = file.sha256Checksum?.lowercased()
                if let checksum, checksum.utf8.count != 64 || !checksum.allSatisfy(\.isHexDigit) {
                    throw DriveError.incomplete
                }
                nodes.append(DriveNode(id: file.id, name: file.name, isFolder: file.mimeType == folderType,
                                       size: file.size.flatMap(Int64.init), version: version, sha256Checksum: checksum))
            }
            next = page.nextPageToken
        } while next != nil
        return nodes
    }

    static func download(_ resource: Resource, accountID: String, to url: URL) async throws {
        let id = resource.id
        guard validID(id), url.isFileURL else { throw DriveError.missing }
        let source = try endpoint(suffix: "/" + id, items: [URLQueryItem(name: "alt", value: "media")])
        let request = try await authorizedRequest(source, accountID: accountID)
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try await check(response, accountID: accountID)
        // Check both the bytes we received and the cloud file after the transfer.
        let details = try endpoint(suffix: "/" + id, items: [
            URLQueryItem(name: "fields", value: "version,trashed,sha256Checksum")
        ])
        let data = try await metadata(details, accountID: accountID)
        try verifyVersion(data, expected: resource.version, sha256Checksum: resource.sha256Checksum)
        if let checksum = resource.sha256Checksum {
            try verifyContents(of: temporary, expected: checksum)
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: temporary, to: url)
    }

    static func verifyVersion(_ data: Data, expected: String, sha256Checksum: String? = nil) throws {
        struct Details: Decodable {
            let version: String
            let trashed: Bool
            let sha256Checksum: String?
        }
        guard let details = try? JSONDecoder().decode(Details.self, from: data) else {
            throw DriveError.incomplete
        }
        guard !details.trashed else { throw BookError.changed }
        // Drive also increments version for changes that leave the media untouched.
        if let sha256Checksum {
            guard details.sha256Checksum?.lowercased() == sha256Checksum else { throw BookError.changed }
        } else {
            guard details.version == expected else { throw BookError.changed }
        }
    }

    static func verifyContents(of url: URL, expected: String) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == expected else { throw DriveError.invalidDownload }
    }

    private static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static func endpoint(suffix: String = "", items: [URLQueryItem]) throws -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "www.googleapis.com"
        parts.path = "/drive/v3/files" + suffix
        parts.queryItems = items
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw DriveError.missing }
        return url
    }

    @MainActor private static func check(_ response: URLResponse, accountID: String) throws {
        try Task.checkCancellation()
        try checkAccount(accountID)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return
        case 401: throw DriveError.login
        case 403: throw DriveError.permission
        case 404: throw DriveError.missing
        default: throw DriveError.unavailable
        }
    }
}
