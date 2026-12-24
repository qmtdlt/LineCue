import Foundation

enum ShelfSource: Codable, Equatable, Sendable {
    case documents
    case samples
    case files(bookmark: Data, name: String)
    case drive(folderID: String, name: String, accountID: String)

    static var sampleURL: URL? {
        #if DEBUG
        Bundle.main.url(forResource: "LineCuePreview", withExtension: nil)
        #else
        nil
        #endif
    }

    var name: String {
        switch self {
        case .documents: "我的 iPhone · 随句"
        case .samples: "试听样书"
        case .files(_, let name): "文件 · \(name)"
        case .drive(_, let name, _): "Google Drive · \(name)"
        }
    }

    var isDrive: Bool {
        if case .drive = self { return true }
        return false
    }

    static func folder(_ url: URL) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        return .files(bookmark: data, name: url.lastPathComponent)
    }

    var root: String {
        if case let .drive(id, _, _) = self { return id }
        return ""
    }

    func children(_ parent: String) async throws -> [Resource] {
        if case let .drive(_, _, account) = self {
            return try await DriveAPI.children(of: parent, accountID: account).map {
                Resource(id: $0.id, name: $0.name, folder: $0.isFolder, size: $0.size, version: $0.version,
                         sha256Checksum: $0.sha256Checksum)
            }
        }
        return try withFile(parent) { directory in
            let items = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Resource.keys, options: [.skipsHiddenFiles]
            )
            return try items.compactMap { url in
                let name = url.lastPathComponent
                return try Resource.local(url, id: parent.isEmpty ? name : parent + "/" + name)
            }
        }
    }

    func fetch(_ resource: Resource, to target: URL) async throws {
        if case let .drive(_, _, account) = self {
            try await DriveAPI.download(resource, accountID: account, to: target)
        } else {
            try withFile(resource.id) { url in
                guard try Resource.local(url, id: resource.id) == resource else { throw BookError.changed }
                try FileManager.default.copyItem(at: url, to: target)
            }
        }
        let values = try target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        let size = Int64(values.fileSize ?? 0)
        guard values.isRegularFile == true, size > 0, resource.size == nil || resource.size == size else {
            if isDrive { throw DriveError.invalidDownload }
            throw BookError.changed
        }
    }

    private func withFile<T>(_ relative: String, read: (URL) throws -> T) throws -> T {
        let root: URL
        switch self {
        case .documents:
            root = URL.documentsDirectory
        case .samples:
            guard let url = Self.sampleURL else { throw BookError.access }
            root = url
        case let .files(data, _):
            var stale = false
            root = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
            guard !stale else { throw BookError.access }
        case .drive:
            throw BookError.access
        }
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        var file = root
        if !relative.isEmpty {
            try Book.validatePath(relative)
            for component in relative.split(separator: "/") {
                file.appendPathComponent(String(component))
                guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                    throw BookError.unsafePath
                }
            }
        }
        var error: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &error) { url in
            result = Result { try read(url) }
        }
        if let error { throw error }
        guard let result else { throw BookError.access }
        return try result.get()
    }
}

struct Resource: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let name: String
    let folder: Bool
    let size: Int64?
    let version: String
    var sha256Checksum: String?

    var cacheIdentity: Self {
        guard let sha256Checksum else { return self }
        return Self(id: id, name: name, folder: folder, size: size, version: "sha256:" + sha256Checksum)
    }

    func matches(_ previous: Self) -> Bool {
        if sha256Checksum != nil && previous.sha256Checksum != nil {
            return cacheIdentity == previous.cacheIdentity
        }
        // Before checksum support, only an exact Drive version could prove continuity.
        return id == previous.id && name == previous.name && folder == previous.folder &&
            size == previous.size && version == previous.version
    }

    static let keys: [URLResourceKey] = [
        .isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey
    ]

    static func local(_ url: URL, id: String) throws -> Self? {
        let values = try url.resourceValues(forKeys: Set(keys))
        guard values.isSymbolicLink != true, values.isDirectory == true || values.isRegularFile == true else {
            return nil
        }
        return Self(id: id, name: url.lastPathComponent, folder: values.isDirectory == true,
                    size: values.fileSize.map(Int64.init),
                    version: String(values.contentModificationDate?.timeIntervalSince1970 ?? 0))
    }
}

extension Array where Element == Resource {
    func unique(named name: String, folder: Bool) throws -> Resource {
        let matching = filter { $0.name == name }
        guard matching.count <= 1 else { throw BookError.duplicate(name) }
        guard let item = matching.first, item.folder == folder, folder || item.size != 0 else {
            throw BookError.missing(name)
        }
        return item
    }
}
