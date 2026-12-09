import Foundation

enum MacDue {
    static func task(_ task: MacTask, zone: String?) -> Bool {
        guard task.status != "completed" else { return false }
        guard let when = task.attentionDate.flatMap(ISO.date) else { return false }
        guard !MacDay.isDateOnly(when, zone: zone) else { return false }
        if let rule = task.recurrenceRule {
            guard MacRepeatPhrase.hits(rule, on: Date()) else { return false }
            guard let due = combine(day: iso(Date()), time: when) else { return false }
            return due < Date()
        }
        if task.recurrenceRuleId != nil { return false }
        return when < Date()
    }

    static func note(_ item: MacOccurrence, format: String? = nil) -> String? {
        guard let task = item.task, let raw = task.attentionDate, let when = ISO.date(raw), let day = item.occurrenceDate else { return nil }
        guard let due = combine(day: day, time: when) else { return nil }
        let timeText = format == "24h" ? due.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) : due.formatted(date: .omitted, time: .shortened)
        let text = "\(due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) \(timeText)"
        return text
    }

    static func occurrence(_ item: MacOccurrence, zone: String?) -> Bool {
        guard item.status != "completed", let task = item.task else { return false }
        guard let when = task.attentionDate.flatMap(ISO.date) else { return false }
        guard !MacDay.isDateOnly(when, zone: zone) else { return false }
        guard let day = item.occurrenceDate, let due = combine(day: day, time: when) else { return false }
        return due < Date()
    }

    static func combine(day: String, time: Date) -> Date? {
        let parts = day.prefix(10).split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let date = Int(parts[2]) else { return nil }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Calendar.current.date(from: DateComponents(year: year, month: month, day: date, hour: clock.hour, minute: clock.minute))
    }

    static func iso(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

enum MacRepeatPhrase {
    static let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    static func nextDate(_ rule: MacRepeat, from today: Date) -> Date? {
        let cal = Calendar.current
        let start = cal.startOfDay(for: today)
        for offset in 0..<120 {
            guard let day = cal.date(byAdding: .day, value: offset, to: start) else { return nil }
            if hits(rule, on: day) { return day }
        }
        return nil
    }

    static func line(_ rule: MacRepeat) -> String {
        let interval = max(1, rule.interval)
        switch rule.frequency {
        case "daily":
            return interval == 1 ? "Every day" : "Every \(interval) days"
        case "monthly":
            let unit = interval == 1 ? "month" : "\(interval) months"
            if let day = rule.byMonthday { return "Every \(unit) on day \(day)" }
            return "Every \(unit)"
        default:
            let unit = interval == 1 ? "week" : "\(interval) weeks"
            let days = rule.byWeekday.compactMap { names.indices.contains($0) ? names[$0] : nil }
            if days.isEmpty { return "Every \(unit)" }
            return "Every \(unit) on \(days.joined(separator: ", "))"
        }
    }

    static func hits(_ rule: MacRepeat, on day: Date) -> Bool {
        let todayISO = MacDue.iso(day)
        let startISO = String(rule.startDate.prefix(10))
        guard todayISO >= startISO else { return false }
        if let end = rule.endDate, todayISO > String(end.prefix(10)) { return false }
        let interval = max(1, rule.interval)
        guard let start = date(startISO), let todayDate = date(todayISO) else { return false }
        switch rule.frequency {
        case "daily":
            let days = Calendar(identifier: .gregorian).dateComponents([.day], from: start, to: todayDate).day ?? 0
            return days >= 0 && days % interval == 0
        case "monthly":
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
            let wanted = rule.byMonthday ?? utc.component(.day, from: start)
            let months = (utc.component(.year, from: todayDate) - utc.component(.year, from: start)) * 12
                + (utc.component(.month, from: todayDate) - utc.component(.month, from: start))
            guard months >= 0, months % interval == 0 else { return false }
            let dim = utc.range(of: .day, in: .month, for: todayDate)?.count ?? 31
            return utc.component(.day, from: todayDate) == min(wanted, dim)
        default:
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
            let weekday = utc.component(.weekday, from: todayDate) - 1
            let days = rule.byWeekday.isEmpty ? [utc.component(.weekday, from: start) - 1] : rule.byWeekday
            guard days.contains(weekday) else { return false }
            let weeks = utc.dateComponents([.day], from: sunday(start, utc), to: sunday(todayDate, utc)).day ?? 0
            return weeks >= 0 && (weeks / 7) % interval == 0
        }
    }

    static func day(_ raw: String) -> Date? { date(String(raw.prefix(10))) }

    private static func date(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return utc.date(from: DateComponents(year: year, month: month, day: day))
    }

    private static func sunday(_ date: Date, _ calendar: Calendar) -> Date {
        let weekday = calendar.component(.weekday, from: date) - 1
        return calendar.date(byAdding: .day, value: -weekday, to: date) ?? date
    }
}

struct MacRepeatPayload: Encodable {
    let frequency: String
    let interval: Int
    let byWeekday: [Int]
    let byMonthday: Int?
    let startDate: String
    let endDate: String?
}

struct MacRepeatWrite: Encodable {
    let recurrence: MacRepeatPayload?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let recurrence {
            try c.encode(recurrence, forKey: .recurrence)
        } else {
            try c.encodeNil(forKey: .recurrence)
        }
    }

    private enum CodingKeys: String, CodingKey { case recurrence }
}
