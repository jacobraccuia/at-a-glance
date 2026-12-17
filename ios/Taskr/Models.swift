import Foundation

struct UserAccount: Codable, Identifiable {
    let id: String
    let email: String
    let displayName: String
    let timezone: String
    let isGuest: Bool?
    let look: String?
    let home: String?
    let hideWork: Bool?
    let hideFinished: Bool?
    let winMinutes: Int?
    /// False until this account has saved board settings. Missing on an older server.
    let boardSet: Bool?
}

struct Bucket: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let color: String?
    let icon: String?
    let sortOrder: Int
    let isDefault: Bool
    let archivedAt: String?
}

enum TaskStatus: String, Codable {
    case captured, active, completed, dropped
}

enum Importance: String, Codable, CaseIterable {
    case low, medium, high
}

enum Effort: String, Codable, CaseIterable {
    case low, medium, high
    var label: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

struct TaskItem: Codable, Identifiable {
    let id: String
    var title: String
    var notes: String?
    var status: TaskStatus
    var bucketId: String?
    var bucket: Bucket?
    var attentionDate: String?
    var hardDeadline: String?
    var estimateMinutes: Int?
    var importance: Importance
    var effort: Effort?
    var waitingOn: String?
    var recurrenceRuleId: String?
    var snoozedUntil: String?
    var completedAt: String?
    var createdAt: String?
    var recurrenceRule: RecurrenceRule? = nil
    var featureRequest: FeatureMark? = nil
    var preps: [PrepMark]? = nil
}

struct FeatureMark: Codable {
    var status: String
    var prUrl: String?
}

struct RecurrenceRule: Codable {
    var frequency: String
    var interval: Int
    var byWeekday: [Int]
    var byMonthday: Int?
    /// Monthly only: week of the month for byWeekday[0]. 1...5, or -1 for the last.
    var bySetPos: Int? = nil
    var startDate: String
    var endDate: String?
}

enum OccurrenceStatus: String, Codable {
    case pending, completed, skipped
}

struct TaskOccurrence: Codable, Identifiable {
    let id: String
    let taskId: String
    let occurrenceDate: String
    var status: OccurrenceStatus
    var completedAt: String?
    var createdAt: String?
    var task: TaskItem?
}

struct TodayPayload: Codable {
    let tasks: [TaskItem]
    let occurrences: [TaskOccurrence]
}

/// Fun counts from /stats. `available` is false on a server that only has the old weekly total.
struct TaskPulse: Decodable {
    var available: Bool
    var made: Int
    var madeThisWeek: Int
    var solved: Int
    var solvedThisWeek: Int
    var typicalSolveMinutes: Int?
    var dueCompared: Int
    var dueEarly: Int
    var dueOnTime: Int
    var dueLate: Int
    var dueMedianMinutes: Int?

    private enum CodingKeys: String, CodingKey {
        case made, madeThisWeek, solved, solvedThisWeek, typicalSolveMinutes
        case dueCompared, dueEarly, dueOnTime, dueLate, dueMedianMinutes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = c.contains(.made)
        made = try c.decodeIfPresent(Int.self, forKey: .made) ?? 0
        madeThisWeek = try c.decodeIfPresent(Int.self, forKey: .madeThisWeek) ?? 0
        solved = try c.decodeIfPresent(Int.self, forKey: .solved) ?? 0
        solvedThisWeek = try c.decodeIfPresent(Int.self, forKey: .solvedThisWeek) ?? 0
        typicalSolveMinutes = try c.decodeIfPresent(Int.self, forKey: .typicalSolveMinutes)
        dueCompared = try c.decodeIfPresent(Int.self, forKey: .dueCompared) ?? 0
        dueEarly = try c.decodeIfPresent(Int.self, forKey: .dueEarly) ?? 0
        dueOnTime = try c.decodeIfPresent(Int.self, forKey: .dueOnTime) ?? 0
        dueLate = try c.decodeIfPresent(Int.self, forKey: .dueLate) ?? 0
        dueMedianMinutes = try c.decodeIfPresent(Int.self, forKey: .dueMedianMinutes)
    }
}

enum PersonalityMark {
    static func symbol(for name: String) -> String {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "atlas": return "mountain.2"
        case "sage": return "book.closed"
        case "mercury": return "bolt"
        case "logos": return "text.alignleft"
        default: return "sparkles"
        }
    }
}

struct EasyWin: Codable, Identifiable {
    let id: String
    let title: String
    let estimateMinutes: Int?
    let assumedMinutes: Int
}

struct EasyWinsPayload: Codable {
    let minutes: Int
    let wins: [EasyWin]
    let tasks: [TaskItem]?
}

struct ExecutedAction: Decodable, Identifiable {
    var id: String { "\(type)-\(taskId ?? summary)" }
    let type: String
    let ok: Bool
    let summary: String
    let taskId: String?
    let undo: UndoPayload?

    struct UndoPayload: Decodable {
        let kind: String
        let taskId: String
    }

    private enum CodingKeys: String, CodingKey {
        case type, ok, summary, taskId, undo
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "none"
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        taskId = try c.decodeIfPresent(String.self, forKey: .taskId)
        undo = try c.decodeIfPresent(UndoPayload.self, forKey: .undo)
    }
}

struct ChatMessage: Identifiable {
    let id: String
    let role: String
    let content: String
    var actions: [ExecutedAction]?
}

struct ConversationPayload: Decodable {
    let id: String
    let messages: [StoredMessage]

    struct StoredMessage: Decodable, Identifiable {
        let id: String
        let role: String
        let content: String
        let actions: [ExecutedAction]?
    }
}

struct AssistantReply: Decodable {
    let conversationId: String
    let message: ConversationPayload.StoredMessage
    let spoken: String?
    let executed: [ExecutedAction]
}

enum DayStamp {
    /// Midnight in the phone zone, the account zone, or UTC means no clock was chosen.
    static func isDateOnly(_ date: Date, accountTimeZone: String?) -> Bool {
        calendars(accountTimeZone).contains { calendar in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return parts.hour == 0 && parts.minute == 0
        }
    }

    /// The calendar day a date-only stamp means, as noon on that day in the phone zone.
    /// A day saved as midnight in the account zone or UTC can fall on the evening before here.
    static func intendedDay(_ date: Date, accountTimeZone: String?) -> Date {
        guard let calendar = calendars(accountTimeZone).first(where: { calendar in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return parts.hour == 0 && parts.minute == 0
        }) else { return date }
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        parts.hour = 12
        parts.minute = 0
        return Calendar.current.date(from: parts) ?? date
    }

    static func phrase(_ date: Date, time: Date?) -> String {
        let day = date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        guard let time else { return day }
        return "\(day) · \(time.formatted(date: .omitted, time: .shortened))"
    }

    static func shortDay(_ date: Date, time: Date?) -> String {
        let day = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        guard let time else { return day }
        return "\(day) \(time.formatted(date: .omitted, time: .shortened))"
    }

    static func combine(day: Date, time: Date?) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        if let time {
            let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
            parts.hour = clock.hour
            parts.minute = clock.minute
        } else {
            parts.hour = 0
            parts.minute = 0
        }
        return Calendar.current.date(from: parts) ?? day
    }

    static func at(hour: Int, on day: Date) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        parts.hour = hour
        parts.minute = 0
        return Calendar.current.date(from: parts) ?? day
    }

    private static func calendars(_ accountTimeZone: String?) -> [Calendar] {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        var zones = [Calendar.current, utc]
        if let accountTimeZone, let zone = TimeZone(identifier: accountTimeZone) {
            var account = Calendar(identifier: .gregorian)
            account.timeZone = zone
            zones.append(account)
        }
        return zones
    }
}

enum ISO8601 {
    static func date(_ raw: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = withFraction.date(from: raw) { return parsed }
        return ISO8601DateFormatter().date(from: raw)
    }

    static func string(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    static func isToday(_ raw: String?) -> Bool {
        guard let raw, let parsed = date(raw) else { return false }
        return Calendar.current.isDateInToday(parsed)
    }

    /// Calendar time from add to check-off. Nil when either stamp is missing.
    static func doneIn(from start: String?, to end: String?) -> String? {
        guard let start, let end, let a = date(start), let b = date(end) else { return nil }
        let minutes = Int(b.timeIntervalSince(a) / 60)
        guard minutes >= 0 else { return nil }
        if minutes < 1 { return "Done in under a minute" }
        if minutes < 60 { return minutes == 1 ? "Done in 1 minute" : "Done in \(minutes) minutes" }
        let hours = minutes / 60
        if hours < 24 { return hours == 1 ? "Done in 1 hour" : "Done in \(hours) hours" }
        let days = hours / 24
        return days == 1 ? "Done in 1 day" : "Done in \(days) days"
    }
}

enum BoardView: String, CaseIterable, Identifiable {
    case past, today, tomorrow, nextWeek, later, waiting, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .waiting: return "Waiting"
        case .today: return "Today"
        case .tomorrow: return "Tomorrow"
        case .nextWeek: return "Upcoming"
        case .later: return "Later"
        case .past: return "Past"
        case .all: return "Everything"
        }
    }
    var usesHorizonPayload: Bool { self != .all }
}
