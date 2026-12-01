import AppKit
import CryptoKit
import Foundation
import Security

enum GoogleAuth {
    static let clientID = "856078218533-63m6a2ls55r9o208oea7ctked8tideer.apps.googleusercontent.com"
    static let serverClientID = "856078218533-rs6q4rhbvnbc1llb3tmcllhphe48dbaf.apps.googleusercontent.com"
    private static let callbackScheme = "com.googleusercontent.apps.856078218533-63m6a2ls55r9o208oea7ctked8tideer"
    private static let redirectURI = "\(callbackScheme):/oauth2callback"

    private static var waiter: CheckedContinuation<URL, Error>?
    private static var verifier = ""
    private static var expectedState = ""

    static func configure() {}

    /// Nil when the person closes Google or denies access.
    /// Opens the default browser. Apple's sign-in sheet only offers Safari to browsers that do not
    /// advertise its private auth API, so Ardia never received it.
    static func signIn() async throws -> String? {
        let verifier = randomToken()
        let state = randomToken()
        self.verifier = verifier
        expectedState = state
        guard let url = authURL(verifier: verifier, state: state) else {
            throw MacAPIError.message("Could not open Google sign-in.")
        }

        let timeout = Task {
            try? await Task.sleep(for: .seconds(180))
            finish(.failure(MacAPIError.message("Google sign-in was not finished.")))
        }
        defer { timeout.cancel() }

        let callback = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            waiter = continuation
            guard NSWorkspace.shared.open(url) else {
                waiter = nil
                continuation.resume(throwing: MacAPIError.message("Could not open the default browser."))
                return
            }
        }
        return try await exchange(callback)
    }

    /// True when this is the Google redirect back into Taskr.
    static func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == callbackScheme else { return false }
        finish(.success(url))
        return true
    }

    private static func finish(_ result: Result<URL, Error>) {
        let resume = {
            waiter?.resume(with: result)
            waiter = nil
        }
        if Thread.isMainThread {
            resume()
        } else {
            DispatchQueue.main.async(execute: resume)
        }
    }

    private static func authURL(verifier: String, state: String) -> URL? {
        var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        parts?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "code_challenge", value: challenge(verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "audience", value: serverClientID),
            URLQueryItem(name: "include_granted_scopes", value: "true"),
        ]
        return parts?.url
    }

    private static func exchange(_ callback: URL) async throws -> String? {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.compactMap { item in
            item.value.map { (item.name, $0) }
        })
        if query["error"] == "access_denied" { return nil }
        if let message = query["error"] {
            throw MacAPIError.message(message)
        }
        guard query["state"] == expectedState, let code = query["code"], !code.isEmpty else {
            throw MacAPIError.message("Google did not return a sign-in token.")
        }

        var body = URLComponents()
        body.queryItems = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code_verifier", value: verifier),
        ]
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        let token = try? JSONDecoder().decode(TokenBody.self, from: data)
        if let idToken = token?.id_token, !idToken.isEmpty {
            return idToken
        }
        let message = token?.error_description ?? token?.error ?? "Google did not return a sign-in token."
        if http?.statusCode == 200 {
            throw MacAPIError.message("Google did not return a sign-in token.")
        }
        throw MacAPIError.message(message)
    }

    private static func challenge(_ verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URL()
    }

    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URL()
    }
}

private struct TokenBody: Decodable {
    let id_token: String?
    let error: String?
    let error_description: String?
}

private extension Data {
    func base64URL() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
