import SwiftUI
import WidgetKit

struct MacGlance: Codable {
    var day: String
    var count: Int
    var titles: [String]
    var accentHex: String

    static let group = "group.app.taskr.mac"
    static let empty = MacGlance(day: "", count: 0, titles: [], accentHex: "#2F5BD3")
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
        return MacGlance(day: "", count: titles.count, titles: Array(titles.prefix(6)), accentHex: read().accentHex)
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
            let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
            completion(Timeline(entries: [TodayEntry(date: Date(), glance: glance)], policy: .after(next)))
        }
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let glance: MacGlance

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
                if glance.titles.isEmpty {
                    Text("Nothing waiting.").foregroundStyle(.secondary)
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
                Text(glance.titles.first ?? (glance.count == 0 ? "Nothing waiting." : "Open Taskr"))
                    .font(.subheadline)
                    .lineLimit(3)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var headline: String {
        glance.count == 0 ? "Today is clear" : "\(glance.count) today"
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: TodayProvider()) { entry in
            TodayWidgetView(glance: entry.glance)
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
