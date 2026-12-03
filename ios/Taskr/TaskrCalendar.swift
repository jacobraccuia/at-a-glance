import EventKit
import UIKit

/// Writes timed tasks onto a Taskr calendar. Calendar edits are not copied back.
enum TaskrCalendar {
    private static let enabledKey = "taskr.calendar.enabled"
    private static let idKey = "taskr.calendar.id"
    private static let store = EKEventStore()

    static var enabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var isDenied: Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .denied, .restricted: return true
        default: return false
        }
    }

    static func apply(_ tasks: [TaskItem], accountTimeZone: String?) async {
        guard enabled else {
            await remove()
            return
        }
        guard await access() else { return }
        guard let calendar = ensureCalendar() else { return }

        let calendarNow = Calendar.current
        let start = calendarNow.date(byAdding: .year, value: -1, to: Date()) ?? Date()
        let end = calendarNow.date(byAdding: .year, value: 1, to: Date()) ?? Date()
        let wanted = DueAlerts.calendarMoments(tasks, accountTimeZone: accountTimeZone).filter { $0.due >= start && $0.due <= end }
        let wantedIds = Set(wanted.map(\.id))
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [calendar])
        var existing: [String: EKEvent] = [:]
        for event in store.events(matching: predicate) {
            guard let id = taskId(from: event) else { continue }
            existing[id] = event
        }

        var dirty = false
        for moment in wanted {
            let event = existing[moment.id] ?? EKEvent(eventStore: store)
            event.calendar = calendar
            event.title = moment.title
            event.startDate = moment.due
            event.endDate = moment.due.addingTimeInterval(TimeInterval(moment.durationMinutes * 60))
            event.isAllDay = false
            event.timeZone = .current
            event.availability = .free
            event.url = URL(string: "taskr://task/\(moment.id)")
            event.notes = nil
            for alarm in event.alarms ?? [] { event.removeAlarm(alarm) }
            if (try? store.save(event, span: .thisEvent, commit: false)) != nil { dirty = true }
        }
        for (id, event) in existing where !wantedIds.contains(id) {
            if (try? store.remove(event, span: .thisEvent, commit: false)) != nil { dirty = true }
        }
        if dirty { try? store.commit() }
    }

    static func remove() async {
        guard await access(prompt: false) else { return }
        guard let id = UserDefaults.standard.string(forKey: idKey),
              let calendar = store.calendar(withIdentifier: id) else { return }
        try? store.removeCalendar(calendar, commit: true)
        UserDefaults.standard.removeObject(forKey: idKey)
    }

    private static func access(prompt: Bool = true) async -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .fullAccess || status == .authorized { return true }
        guard prompt, status == .notDetermined else { return false }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    private static func ensureCalendar() -> EKCalendar? {
        if let id = UserDefaults.standard.string(forKey: idKey),
           let calendar = store.calendar(withIdentifier: id) {
            return calendar
        }
        if let found = store.calendars(for: .event).first(where: { $0.title == "Taskr" && $0.allowsContentModifications }) {
            UserDefaults.standard.set(found.calendarIdentifier, forKey: idKey)
            return found
        }
        guard let source = writableSource() else { return nil }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "Taskr"
        calendar.source = source
        calendar.cgColor = UIColor(red: 0.30, green: 0.62, blue: 0.44, alpha: 1).cgColor
        do {
            try store.saveCalendar(calendar, commit: true)
            UserDefaults.standard.set(calendar.calendarIdentifier, forKey: idKey)
            return calendar
        } catch {
            return nil
        }
    }

    private static func writableSource() -> EKSource? {
        let sources = store.sources
        return sources.first { $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveContains("icloud") }
            ?? sources.first { $0.sourceType == .calDAV }
            ?? sources.first { $0.sourceType == .local }
            ?? store.defaultCalendarForNewEvents?.source
    }

    private static func taskId(from event: EKEvent) -> String? {
        guard event.url?.scheme == "taskr", event.url?.host == "task" else { return nil }
        let id = event.url?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        return id.isEmpty ? nil : id
    }
}
