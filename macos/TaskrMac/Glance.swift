import Foundation
import WidgetKit

/// Snapshot the desktop widget reads. Same fields the widget decodes.
enum GlanceStore {
    static let group = "group.app.taskr.mac"
    static let accent = "#2F5BD3"

    struct Snapshot: Codable {
        var day: String
        var count: Int
        var titles: [String]
        var accentHex: String
        var finished: Int
    }

    static func publish(titles: [String], finished: Int) {
        let snap = Snapshot(
            day: dayString(),
            count: titles.count,
            titles: Array(titles.prefix(6)),
            accentHex: accent,
            finished: finished
        )
        if let url = fileURL(), let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: url, options: .atomic)
        }
        if let header = cookieHeader() {
            UserDefaults(suiteName: group)?.set(header, forKey: "cookie")
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func clear() {
        if let url = fileURL() { try? FileManager.default.removeItem(at: url) }
        UserDefaults(suiteName: group)?.removeObject(forKey: "cookie")
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func fileURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("today-glance.json")
    }

    private static func cookieHeader() -> String? {
        var parts = URLComponents(url: MacAPI.base, resolvingAgainstBaseURL: false)
        parts?.path = "/"
        guard let root = parts?.url,
              let cookies = HTTPCookieStorage.shared.cookies(for: root),
              !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    private static func dayString() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}
