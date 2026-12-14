import SwiftUI
import WidgetKit

struct MacGlance: Codable {
    var day: String
    var count: Int
    var titles: [String]
    var accentHex: String
    var finished: Int

    static let group = "group.app.taskr.mac"
    static let empty = MacGlance(day: "", count: 0, titles: [], accentHex: "#2F5BD3", finished: 0)

    init(day: String, count: Int, titles: [String], accentHex: String, finished: Int = 0) {
        self.day = day
        self.count = count
        self.titles = titles
        self.accentHex = accentHex
        self.finished = finished
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decodeIfPresent(String.self, forKey: .day) ?? ""
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        titles = try c.decodeIfPresent([String].self, forKey: .titles) ?? []
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "#2F5BD3"
        finished = try c.decodeIfPresent(Int.self, forKey: .finished) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(day, forKey: .day)
        try c.encode(count, forKey: .count)
        try c.encode(titles, forKey: .titles)
        try c.encode(accentHex, forKey: .accentHex)
        try c.encode(finished, forKey: .finished)
    }

    private enum CodingKeys: String, CodingKey {
        case day, count, titles, accentHex, finished
    }
    static let apiBase = "https://server-production-1374.up.railway.app/api"

    static func read() -> MacGlance {
        guard let url = fileURL(),
              let data = try? Data(contentsOf: url),
              let glance = try? JSONDecoder().decode(MacGlance.self, from: data) else {
            return .empty
        }
        return glance
    }

    static func current() async -> MacGlance {
        if let fresh = await fetch() {
            if let url = fileURL(), let data = try? JSONEncoder().encode(fresh) {
                try? data.write(to: url, options: .atomic)
            }
            return fresh
        }
        return read()
    }

    private static func fileURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("today-glance.json")
    }

    private static func fetch() async -> MacGlance? {
        guard let header = UserDefaults(suiteName: group)?.string(forKey: "cookie"), !header.isEmpty else { return nil }
        let zone = TimeZone.current.identifier.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "UTC"
        guard let url = URL(string: apiBase + "/tasks?view=today&tz=\(zone)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue(header, forHTTPHeaderField: "Cookie")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let today = try? JSONDecoder().decode(WireToday.self, from: data) else { return nil }
        let titles = today.tasks.filter { $0.status != "completed" }.map(\.title)
            + today.occurrences.filter { $0.status == "pending" }.compactMap { $0.task?.title }
        let done = today.tasks.filter { $0.status == "completed" }.count
            + today.occurrences.filter { $0.status == "completed" }.count
        return MacGlance(day: "", count: titles.count, titles: Array(titles.prefix(6)), accentHex: read().accentHex, finished: done)
    }
}

private struct WireToday: Decodable {
    let tasks: [WireTask]
    let occurrences: [WireOccurrence]
}

private struct WireTask: Decodable {
    let title: String
    let status: String
}

private struct WireOccurrence: Decodable {
    let status: String
    let task: WireTask?
}

struct TodayEntry: TimelineEntry {
    let date: Date
    let glance: MacGlance
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: Date(), glance: MacGlance(day: "", count: 2, titles: ["Water the plants", "Reply to the promoter"], accentHex: "#2F5BD3"))
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        let glance = MacGlance.read()
        completion(TodayEntry(date: Date(), glance: glance.count == 0 && glance.titles.isEmpty ? placeholder(in: context).glance : glance))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        Task {
            let glance = await MacGlance.current()
            let start = Date()
            if glance.count > 0 {
                let next = start.addingTimeInterval(30 * 60)
                completion(Timeline(entries: [TodayEntry(date: start, glance: glance)], policy: .after(next)))
                return
            }
            // A new line only when a ClearLines slot (a few hours) rolls over.
            let slot = Double(ClearLines.hoursPerLine * 60 * 60)
            let boundary = (start.timeIntervalSince1970 / slot).rounded(.down) * slot
            let entries = (0..<4).map { step in
                TodayEntry(date: step == 0 ? start : Date(timeIntervalSince1970: boundary + Double(step) * slot), glance: glance)
            }
            completion(Timeline(entries: entries, policy: .after(start.addingTimeInterval(8 * 60 * 60))))
        }
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let glance: MacGlance
    var when: Date = Date()

    private var accent: Color { Color(hex: glance.accentHex) ?? Color(red: 0.184, green: 0.357, blue: 0.827) }

    var body: some View {
        content
            .containerBackground(Color(red: 0.953, green: 0.969, blue: 0.988), for: .widget)
            .widgetURL(URL(string: "taskr://today"))
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemMedium, .systemLarge:
            VStack(alignment: .leading, spacing: 6) {
                Text(headline).font(.headline).foregroundStyle(accent)
                if glance.count == 0 {
                    if glance.finished > 0 {
                        Text(quiet).foregroundStyle(.secondary)
                    }
                } else if glance.titles.isEmpty {
                    Text("Open Taskr").foregroundStyle(.secondary)
                } else {
                    let limit = family == .systemLarge ? 6 : 3
                    ForEach(Array(glance.titles.prefix(limit).enumerated()), id: \.offset) { _, title in
                        Text(title).font(.subheadline).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Text(headline).font(.headline).foregroundStyle(accent)
                if glance.count > 0 {
                    Text(glance.titles.first ?? "Open Taskr")
                        .font(.subheadline)
                        .lineLimit(3)
                } else if glance.finished > 0 {
                    Text(quiet).font(.subheadline).lineLimit(3)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var quiet: String { ClearLines.line(finished: glance.finished > 0, at: when) }

    private var headline: String {
        if glance.count > 0 { return "\(glance.count) today" }
        if glance.finished > 0 { return "All finished" }
        return quiet
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: TodayProvider()) { entry in
            TodayWidgetView(glance: entry.glance, when: entry.date)
        }
        .configurationDisplayName("Today")
        .description("What's on today.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct TaskrMacWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
    }
}

private extension Color {
    init?(hex: String) {
        var raw = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("#") { raw.removeFirst() }
        guard raw.count == 6, let value = Int(raw, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
