import Foundation

/// Same JSON the app writes into the shared group. Keep the fields in step with the app.
struct TodayGlance: Codable {
    var day: String
    var count: Int
    var easyTitle: String?
    var easyMinutes: Int?
    var easyId: String?
    var titles: [String]
    var accentHex: String
    var finished: Int

    static let appGroup = "group.app.taskr.ios"
    static let empty = TodayGlance(day: "", count: 0, easyTitle: nil, easyMinutes: nil, easyId: nil, titles: [], accentHex: "#2f5bd3", finished: 0)

    init(day: String, count: Int, easyTitle: String?, easyMinutes: Int?, easyId: String?, titles: [String], accentHex: String, finished: Int = 0) {
        self.day = day
        self.count = count
        self.easyTitle = easyTitle
        self.easyMinutes = easyMinutes
        self.easyId = easyId
        self.titles = titles
        self.accentHex = accentHex
        self.finished = finished
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decodeIfPresent(String.self, forKey: .day) ?? ""
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        easyTitle = try c.decodeIfPresent(String.self, forKey: .easyTitle)
        easyMinutes = try c.decodeIfPresent(Int.self, forKey: .easyMinutes)
        easyId = try c.decodeIfPresent(String.self, forKey: .easyId)
        titles = try c.decodeIfPresent([String].self, forKey: .titles) ?? []
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "#2f5bd3"
        finished = try c.decodeIfPresent(Int.self, forKey: .finished) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(day, forKey: .day)
        try c.encode(count, forKey: .count)
        try c.encodeIfPresent(easyTitle, forKey: .easyTitle)
        try c.encodeIfPresent(easyMinutes, forKey: .easyMinutes)
        try c.encodeIfPresent(easyId, forKey: .easyId)
        try c.encode(titles, forKey: .titles)
        try c.encode(accentHex, forKey: .accentHex)
        try c.encode(finished, forKey: .finished)
    }

    private enum CodingKeys: String, CodingKey {
        case day, count, easyTitle, easyMinutes, easyId, titles, accentHex, finished
    }
    /// Same host as the app's Branding.apiBase.
    static let apiBase = "https://server-production-1374.up.railway.app/api"

    static func fileURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("today-glance.json")
    }

    static func read() -> TodayGlance {
        guard let url = fileURL(),
              let data = try? Data(contentsOf: url),
              let glance = try? JSONDecoder().decode(TodayGlance.self, from: data) else {
            return .empty
        }
        return glance
    }

    func save() {
        guard let url = Self.fileURL(), let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func current() async -> TodayGlance {
        if let fresh = await fetch() {
            fresh.save()
            return fresh
        }
        return read()
    }

    private static func fetch() async -> TodayGlance? {
        guard let header = UserDefaults(suiteName: appGroup)?.string(forKey: "cookie"), !header.isEmpty else { return nil }
        let zone = TimeZone.current.identifier.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "UTC"
        guard let today = await get("tasks?view=today&tz=\(zone)", cookie: header, as: WireToday.self) else { return nil }
        let active = today.tasks.filter { $0.status == "active" }
        let pending = today.occurrences.filter { $0.status == "pending" }
        let titles = Array((active.map(\.title) + pending.compactMap { $0.task?.title }).prefix(3))
        let done = today.tasks.filter { $0.status == "completed" }.count + today.occurrences.filter { $0.status == "completed" }.count
        let previous = read()
        return TodayGlance(
            day: dayString(),
            count: active.count + pending.count,
            easyTitle: titles.first,
            easyMinutes: nil,
            easyId: active.first?.id ?? pending.first?.task?.id,
            titles: titles,
            accentHex: previous.accentHex,
            finished: done
        )
    }

    private static func get<T: Decodable>(_ path: String, cookie: String, as type: T.Type) async -> T? {
        guard let url = URL(string: apiBase + "/" + path) else { return nil }
        var request = URLRequest(url: url)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func dayString() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}

private struct WireToday: Decodable {
    let tasks: [WireTask]
    let occurrences: [WireOccurrence]
}

private struct WireTask: Decodable {
    let id: String
    let title: String
    let status: String
    let estimateMinutes: Int?
}

private struct WireOccurrence: Decodable {
    let status: String
    let task: WireTask?
}

