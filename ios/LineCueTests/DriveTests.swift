import XCTest
@testable import LineCue

final class DriveTests: XCTestCase {
    private let checksum = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    @MainActor
    func testMissingOrMismatchedCallbackDisablesSignIn() async {
        let client = "example.apps.googleusercontent.com"
        let callback = "com.googleusercontent.apps.example"
        XCTAssertFalse(DriveAPI.validConfiguration(client: "", schemes: [callback]))
        XCTAssertFalse(DriveAPI.validConfiguration(client: client, schemes: ["unconfigured"]))
        XCTAssertTrue(DriveAPI.validConfiguration(client: client, schemes: [callback]))
    }

    func testChildPagesExcludeTrashAndShortcutsAndPreserveNameCollisions() async throws {
        var page = 0
        let files = try await DriveAPI.list("folder_1") { url in
            page += 1
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, "www.googleapis.com")
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let query = try XCTUnwrap(items.first(where: { $0.name == "q" })?.value)
            XCTAssertTrue(items.first(where: { $0.name == "fields" })?.value?.contains("sha256Checksum") == true)
            XCTAssertTrue(query.contains("'folder_1' in parents"))
            XCTAssertTrue(query.contains("trashed = false"))
            XCTAssertTrue(query.contains("mimeType != 'application/vnd.google-apps.shortcut'"))
            if page == 1 {
                return Data("""
                {"nextPageToken":"a+b/c==&d","files":[
                  {"id":"1","name":"岛上","mimeType":"application/vnd.google-apps.folder","version":"7"},
                  {"id":"x","name":"链接","mimeType":"application/vnd.google-apps.shortcut"},
                  {"id":"y","name":"旧书","mimeType":"text/plain","trashed":true}
                ]}
                """.utf8)
            }
            XCTAssertEqual(items.first(where: { $0.name == "pageToken" })?.value, "a+b/c==&d")
            XCTAssertTrue(url.absoluteString.contains("%2B"))
            return Data("""
            {"files":[
              {"id":"2","name":"岛上","mimeType":"application/vnd.google-apps.folder","version":"2"},
              {"id":"3","name":"01.m4a","mimeType":"audio/mp4","version":"24","size":"12345678901",
               "sha256Checksum":"\(checksum.uppercased())"}
            ]}
            """.utf8)
        }
        XCTAssertEqual(page, 2)
        XCTAssertEqual(files.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(files.filter(\.isFolder).map(\.name), ["岛上", "岛上"])
        XCTAssertEqual(files.last?.version, "24")
        XCTAssertEqual(files.last?.size, 12_345_678_901)
        XCTAssertEqual(files.last?.sha256Checksum, checksum)
    }

    func testRejectsInvalidFolderAndIncompleteResults() async throws {
        do {
            _ = try await DriveAPI.list("../folder' or trashed = true") { _ in
                XCTFail("Invalid folder ID reached the loader")
                return Data()
            }
            XCTFail("Invalid folder accepted")
        } catch DriveError.missing {}
        for fixture in [
            #"{"incompleteSearch":true,"files":[]}"#,
            #"{"files":[{"id":"1","name":"a","mimeType":"audio/mp4","version":"1","sha256Checksum":"bad"}]}"#,
            #"{"nextPageToken":"repeated","files":[]}"#
        ] {
            do {
                _ = try await DriveAPI.list("root") { _ in Data(fixture.utf8) }
                XCTFail("Incomplete list accepted")
            } catch DriveError.incomplete {}
        }
    }

    func testMissingChecksumRequiresOriginalVersion() throws {
        let current = Data(#"{"version":"4","trashed":false}"#.utf8)
        let removed = Data(#"{"version":"4","trashed":true}"#.utf8)
        try DriveAPI.verifyVersion(current, expected: "4")
        XCTAssertThrowsError(try DriveAPI.verifyVersion(current, expected: "3"))
        XCTAssertThrowsError(try DriveAPI.verifyVersion(removed, expected: "4"))
    }

    func testMetadataOnlyChangeAcceptedButReplacedOrTrashedFileRejected() throws {
        func details(_ digest: String, trashed: Bool = false) -> Data {
            Data("""
            {"version":"5","trashed":\(trashed),"sha256Checksum":"\(digest)"}
            """.utf8)
        }
        try DriveAPI.verifyVersion(details(checksum), expected: "4", sha256Checksum: checksum)
        XCTAssertThrowsError(try DriveAPI.verifyVersion(details(checksum), expected: "4"))
        XCTAssertThrowsError(try DriveAPI.verifyVersion(details(checksum, trashed: true), expected: "5",
                                                        sha256Checksum: checksum))
        let replaced = details(String(repeating: "1", count: 64))
        XCTAssertThrowsError(try DriveAPI.verifyVersion(replaced, expected: "5", sha256Checksum: checksum))
        let missing = Data(#"{"version":"5","trashed":false}"#.utf8)
        XCTAssertThrowsError(try DriveAPI.verifyVersion(missing, expected: "4", sha256Checksum: checksum))
    }

    func testDownloadedBytesMustMatchEvenAtSameLength() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("abc".utf8).write(to: file)
        try DriveAPI.verifyContents(of: file, expected: checksum)
        for invalid in ["abd", "ab", ""] {
            try Data(invalid.utf8).write(to: file)
            XCTAssertThrowsError(try DriveAPI.verifyContents(of: file, expected: checksum)) { error in
                guard case DriveError.invalidDownload = error else { return XCTFail("\(error)") }
            }
        }
    }
}
