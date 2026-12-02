import Foundation

enum MacAPIError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/// Same live API as the phone. Session cookie lasts 30 days.
final class MacAPI {
    static let base = URL(string: "https://server-production-1374.up.railway.app/api")!
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init() {
        let config = URLSessionConfiguration.default
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    func get<T: Decodable>(_ path: String) async throws -> T {
        try await send("GET", path: path, body: Optional<String>.none)
    }

    func post<T: Decodable>(_ path: String, body: (any Encodable)? = nil) async throws -> T {
        try await send("POST", path: path, body: body)
    }

    func postVoid(_ path: String, body: (any Encodable)? = nil) async throws {
        try await sendVoid("POST", path: path, body: body)
    }

    func patch<T: Decodable>(_ path: String, body: (any Encodable)? = nil) async throws -> T {
        try await send("PATCH", path: path, body: body)
    }

    func delete(_ path: String) async throws {
        try await sendVoid("DELETE", path: path, body: Optional<String>.none)
    }

    func discard(_ path: String) async throws {
        try await sendVoid("POST", path: path, body: Optional<String>.none)
    }

    private func sendVoid(_ method: String, path: String, body: (any Encodable)?) async throws {
        var request = URLRequest(url: url(path))
        request.httpMethod = method
        request.timeoutInterval = 25
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            request.httpBody = try encoder.encode(AnyEncodable(body))
        }
        let (data, response) = try await session.data(for: request)
        try check(response, data: data, allowEmpty: true)
    }

    private func send<T: Decodable>(_ method: String, path: String, body: (any Encodable)?) async throws -> T {
        var request = URLRequest(url: url(path))
        request.httpMethod = method
        request.timeoutInterval = 25
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            request.httpBody = try encoder.encode(AnyEncodable(body))
        }
        let (data, response) = try await session.data(for: request)
        try check(response, data: data, allowEmpty: false)
        if data.isEmpty {
            throw MacAPIError.message("Could not read the server response.")
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw MacAPIError.message("Could not read the server response.")
        }
    }

    private func url(_ path: String) -> URL {
        var root = Self.base.absoluteString
        if !root.hasSuffix("/") { root += "/" }
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return URL(string: root + trimmed) ?? Self.base
    }

    private func check(_ response: URLResponse, data: Data, allowEmpty: Bool) throws {
        guard let http = response as? HTTPURLResponse else {
            throw MacAPIError.message("No response")
        }
        if (200..<300).contains(http.statusCode) { return }
        if allowEmpty, http.statusCode == 204 { return }
        throw MacAPIError.message(Self.readable(data, status: http.statusCode))
    }

    private static func readable(_ data: Data, status: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = obj["error"] as? String, !error.isEmpty {
            return error
        }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty { return HTTPURLResponse.localizedString(forStatusCode: status) }
        return text.count > 180 ? String(text.prefix(180)) : text
    }
}

private struct AnyEncodable: Encodable {
    let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
