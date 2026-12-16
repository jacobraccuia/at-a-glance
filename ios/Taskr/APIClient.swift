import Foundation

enum APIError: LocalizedError {
    case message(String)
    case http(Int, String)
    /// The request never reached the server.
    case offline

    var status: Int? {
        if case .http(let code, _) = self { return code }
        return nil
    }

    var isOffline: Bool {
        if case .offline = self { return true }
        return false
    }

    var errorDescription: String? {
        switch self {
        case .message(let text), .http(_, let text): return text
        case .offline: return "No connection."
        }
    }
}

final class APIClient {
    private let base = Branding.apiBase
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

    func discard(_ path: String) async throws {
        try await sendVoid("POST", path: path, body: Optional<String>.none)
    }

    func patch<T: Decodable>(_ path: String, body: any Encodable) async throws -> T {
        try await send("PATCH", path: path, body: body)
    }

    func delete(_ path: String) async throws {
        try await sendVoid("DELETE", path: path, body: Optional<String>.none)
    }

    func data(_ path: String, json: any Encodable) async throws -> Data {
        var request = URLRequest(url: url(path))
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(AnyEncodable(json))
        let (data, response) = try await fetch(request)
        try check(response, data: data, allowEmpty: false)
        SessionShare.persist()
        return data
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
        let (data, response) = try await fetch(request)
        try check(response, data: data, allowEmpty: true)
        SessionShare.persist()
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
        let (data, response) = try await fetch(request)
        try check(response, data: data, allowEmpty: false)
        SessionShare.persist()
        if data.isEmpty {
            throw APIError.message("Could not read the server response.")
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.message("Could not read the server response.")
        }
    }

    private func url(_ path: String) -> URL {
        var root = base.absoluteString
        if !root.hasSuffix("/") { root += "/" }
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return URL(string: root + trimmed) ?? base
    }

    private func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw error }
            switch error.code {
            case .timedOut:
                throw APIError.message("The server didn’t answer. Try again.")
            default:
                throw APIError.offline
            }
        }
    }

    private func check(_ response: URLResponse, data: Data, allowEmpty: Bool) throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.message("No response")
        }
        if (200..<300).contains(http.statusCode) { return }
        if allowEmpty, http.statusCode == 204 { return }
        throw APIError.http(http.statusCode, Self.readable(status: http.statusCode, data: data))
    }

    private static func readable(status: Int, data: Data) -> String {
        let raw = String(data: data, encoding: .utf8) ?? ""
        if status == 502 || status == 503 || status == 504 || raw.contains("failed to respond") {
            return "The server didn’t answer. Try again."
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = obj["error"] as? String, !error.isEmpty {
                return error
            }
            if let message = obj["message"] as? String, !message.isEmpty {
                return message
            }
        }
        if raw.count > 160 || raw.hasPrefix("{") {
            return HTTPURLResponse.localizedString(forStatusCode: status).capitalized
        }
        if raw.isEmpty {
            return HTTPURLResponse.localizedString(forStatusCode: status).capitalized
        }
        return raw
    }
}

private struct AnyEncodable: Encodable {
    let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
