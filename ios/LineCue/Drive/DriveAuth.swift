import GoogleSignIn
import UIKit

struct DriveAccount {
    let id: String
    let email: String?
}

@MainActor
extension DriveAPI {
    private static let scope = "https://www.googleapis.com/auth/drive.readonly"
    private static var restoring: Task<Void, Error>?

    // The SDK raises an Objective-C exception for a missing client ID or callback scheme.
    static var isConfigured: Bool {
        guard let client = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String,
              let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        else { return false }
        return validConfiguration(client: client, schemes: types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] })
    }

    static func validConfiguration(client: String, schemes: [String]) -> Bool {
        let suffix = ".apps.googleusercontent.com"
        guard client.hasSuffix(suffix), client.count > suffix.count else { return false }
        let callback = client.components(separatedBy: ".").reversed().joined(separator: ".").lowercased()
        return schemes.contains { $0.lowercased() == callback }
    }

    static func handle(_ url: URL) -> Bool {
        isConfigured && GIDSignIn.sharedInstance.handle(url)
    }

    static func signOut() {
        guard isConfigured else { return }
        restoring?.cancel()
        GIDSignIn.sharedInstance.signOut()
    }

    private static func resumeSession() async throws {
        guard isConfigured else { throw DriveError.configuration }
        if let restoring { return try await restoring.value }
        let sdk = GIDSignIn.sharedInstance
        guard sdk.currentUser == nil, sdk.hasPreviousSignIn() else { return }
        let task = Task {
            do {
                _ = try await sdk.restorePreviousSignIn()
            } catch {
                throw DriveError.login
            }
            if Task.isCancelled {
                sdk.signOut()
                throw CancellationError()
            }
        }
        restoring = task
        defer { restoring = nil }
        try await task.value
    }

    static func previousAccount() async throws -> DriveAccount? {
        try await resumeSession()
        guard let user = GIDSignIn.sharedInstance.currentUser else { return nil }
        return try account(for: user)
    }

    static func signIn() async throws -> DriveAccount {
        guard isConfigured else { throw DriveError.configuration }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var presenter = scene?.keyWindow?.rootViewController else { throw DriveError.login }
        while let presented = presenter.presentedViewController { presenter = presented }
        let result: GIDSignInResult
        do {
            result = try await GIDSignIn.sharedInstance.signIn(
                withPresenting: presenter, hint: nil, additionalScopes: [scope]
            )
        } catch let error as NSError where error.domain == kGIDSignInErrorDomain &&
                                             error.code == GIDSignInError.canceled.rawValue {
            throw CancellationError()
        } catch {
            throw DriveError.login
        }
        return try account(for: result.user)
    }

    private static func account(for user: GIDGoogleUser) throws -> DriveAccount {
        guard let id = user.userID, !id.isEmpty else { throw DriveError.login }
        guard user.grantedScopes?.contains(scope) == true else { throw DriveError.permission }
        return DriveAccount(id: id, email: user.profile?.email)
    }

    static func checkAccount(_ accountID: String) throws {
        guard let user = GIDSignIn.sharedInstance.currentUser else { throw DriveError.login }
        guard try account(for: user).id == accountID else { throw DriveError.account }
    }

    static func authorizedRequest(_ url: URL, accountID: String) async throws -> URLRequest {
        guard url.scheme == "https", url.host == "www.googleapis.com",
              url.port == nil, url.user == nil, url.password == nil else { throw DriveError.missing }
        try Task.checkCancellation()
        try await resumeSession()
        try checkAccount(accountID)
        guard let user = GIDSignIn.sharedInstance.currentUser else { throw DriveError.login }
        let refreshed: GIDGoogleUser
        do {
            refreshed = try await user.refreshTokensIfNeeded()
        } catch {
            throw DriveError.login
        }
        try Task.checkCancellation()
        try checkAccount(accountID)
        guard refreshed.userID == accountID else { throw DriveError.account }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Bearer " + refreshed.accessToken.tokenString, forHTTPHeaderField: "Authorization")
        return request
    }
}
