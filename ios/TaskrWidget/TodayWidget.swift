import SwiftUI
import WidgetKit

struct TodayEntry: TimelineEntry {
    let date: Date
    let glance: TodayGlance
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: Date(), glance: TodayGlance(
            day: "",
            count: 2,
            easyTitle: "Water the plants",
            easyMinutes: nil,
            easyId: nil,
            titles: ["Water the plants", "Reply to the promoter"],
            accentHex: "#2f5bd3"
        ))
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        let glance = TodayGlance.read()
        completion(TodayEntry(date: Date(), glance: glance.count == 0 && glance.easyTitle == nil ? placeholder(in: context).glance : glance))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        Task {
            let glance = await TodayGlance.current()
            let start = Date()
            if glance.count > 0 {
                let next = start.addingTimeInterval(30)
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
    let glance: TodayGlance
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
        case .accessoryCircular:
            if glance.count == 0 {
                Text(glance.finished > 0 ? "Done" : quiet)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
            } else {
                VStack(spacing: 0) {
                    Text("\(glance.count)")
                        .font(.headline)
                    Text("today")
                        .font(.caption2)
                }
            }
        case .accessoryInline:
            Text(inline)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(.headline)
                if !detail.isEmpty { Text(detail).font(.caption) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            VStack(alignment: .leading, spacing: 6) {
                Text(headline).font(.headline).foregroundStyle(accent)
                if glance.count == 0 {
                    if glance.finished > 0 {
                        Text(quiet).foregroundStyle(.secondary)
                    }
                } else if glance.titles.isEmpty {
                    Text("Open Taskr").foregroundStyle(.secondary)
                } else {
                    ForEach(glance.titles, id: \.self) { title in
                        Text(title).font(.subheadline).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Text(headline).font(.headline).foregroundStyle(accent)
                if !detail.isEmpty {
                    Text(detail).font(.subheadline).lineLimit(3)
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

    private var detail: String {
        if glance.count > 0 {
            if glance.titles.isEmpty { return "Open Taskr" }
            return glance.titles.prefix(2).joined(separator: "\n")
        }
        if glance.finished > 0 { return quiet }
        return ""
    }

    private var inline: String {
        if let first = glance.titles.first, glance.count > 0 { return "\(glance.count) today · \(first)" }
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
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryRectangular,
            .accessoryCircular,
            .accessoryInline,
        ])
    }
}

@main
struct TaskrWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        TaskLiveWidget()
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
