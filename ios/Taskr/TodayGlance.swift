import Foundation
import WidgetKit

/// What the home screen, lock screen, and morning note all read.
struct TodayGlance: Codable {
    var day: String
    var count: Int
    var easyTitle: String?
    var easyMinutes: Int?
    var easyId: String?
    var titles: [String]
    var accentHex: String
    /// Tasks finished today. Zero open and some finished is a completed day.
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

    static func dayString(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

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
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func publish(tasks: [TaskItem], occurrences: [TaskOccurrence], accentHex: String) {
        let active = tasks.filter { $0.status == .active }
        let pending = occurrences.filter { $0.status == .pending }
        let titles = Array((active.map(\.title) + pending.compactMap { $0.task?.title }).prefix(3))
        let done = tasks.filter { $0.status == .completed }.count + occurrences.filter { $0.status == .completed }.count
        let glance = TodayGlance(
            day: dayString(),
            count: active.count + pending.count,
            easyTitle: titles.first,
            easyMinutes: nil,
            easyId: active.first?.id ?? pending.first?.taskId,
            titles: titles,
            accentHex: accentHex,
            finished: done
        )
        glance.save()
        Task { await MorningNudge.reschedule(glance) }
    }

    /// Pull Today so the widget can move even when the list screen is not open.
    static func refresh(api: APIClient, accentHex: String) async {
        SessionShare.persist()
        do {
            let zone = TimeZone.current.identifier.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "UTC"
            let today: TodayPayload = try await api.get("tasks?view=today&tz=\(zone)")
            publish(tasks: today.tasks, occurrences: today.occurrences, accentHex: accentHex)
        } catch {
            await MorningNudge.reschedule(read())
        }
    }
}

enum SessionShare {
    static func persist() {
        guard let cookies = HTTPCookieStorage.shared.cookies(for: siteRoot()), !cookies.isEmpty else { return }
        let header = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        UserDefaults(suiteName: TodayGlance.appGroup)?.set(header, forKey: "cookie")
    }

    static func clear() {
        UserDefaults(suiteName: TodayGlance.appGroup)?.removeObject(forKey: "cookie")
        if let url = TodayGlance.fileURL() { try? FileManager.default.removeItem(at: url) }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func siteRoot() -> URL {
        var parts = URLComponents(url: Branding.apiBase, resolvingAgainstBaseURL: false)
        parts?.path = "/"
        return parts?.url ?? Branding.apiBase
    }
}
