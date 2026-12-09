import AppKit
import EventKit
import Foundation
import UserNotifications

/// Morning note, timed alerts, and the Taskr calendar. Same rules as the phone.
enum MacNotice {
    case open(String)
    case talk
    case changed
}

enum MacAlerts {
    static let categoryId = "due"
    static let completeAction = "complete"
    static let snoozeAction = "snooze"
    static let snoozeHourAction = "snooze-hour"
    static let snoozeTomorrowAction = "snooze-tomorrow"
    static let snoozeActions: Set<String> = [snoozeAction, snoozeHourAction, snoozeTomorrowAction]
    static let prefix = "taskr.due."
    static let dayDefaultMinutes = 9 * 60
    static let morningId = "taskr.morning"
    static let morningDefault = 8 * 60 + 30

    struct Lead: Identifiable, Hashable {
        let minutes: Int
        let label: String
        var id: Int { minutes }
    }

    static let leadChoices: [Lead] = [
        Lead(minutes: 0, label: "At the time"),
        Lead(minutes: 5, label: "5 minutes before"),
        Lead(minutes: 15, label: "15 minutes before"),
        Lead(minutes: 30, label: "30 minutes before"),
        Lead(minutes: 60, label: "1 hour before"),
        Lead(minutes: 1440, label: "1 day before"),
    ]

    private static let dueEnabledKey = "taskr.due.enabled"
    private static let leadKey = "taskr.due.lead"
    private static let defaultKey = "taskr.due.defaultMinutes"
    private static let snoozeKey = "taskr.due.localSnooze"
    private static let nudgeEnabledKey = "taskr.nudge.enabled"
    private static let nudgeMinutesKey = "taskr.nudge.minutes"
    private static let openedDayKey = "taskr.nudge.opened"
    private static let calendarEnabledKey = "taskr.calendar.enabled"
    private static let calendarIdKey = "taskr.calendar.id"
    private static let offSentinel = -1
    private static let store = EKEventStore()
    private static var todayCount = 0
    private static var todayFirst: String?

    static var dueEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: dueEnabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: dueEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: dueEnabledKey) }
    }

    static var leadMinutes: Int {
        get {
            let stored = UserDefaults.standard.object(forKey: leadKey) as? Int ?? 0
            return leadChoices.contains { $0.minutes == stored } ? stored : 0
        }
        set { UserDefaults.standard.set(newValue, forKey: leadKey) }
    }

    static var defaultMinutes: Int? {
        get {
            guard let stored = UserDefaults.standard.object(forKey: defaultKey) as? Int else { return dayDefaultMinutes }
            if stored == offSentinel { return nil }
            return (0..<1440).contains(stored) ? stored : dayDefaultMinutes
        }
        set {
            if let newValue, (0..<1440).contains(newValue) {
                UserDefaults.standard.set(newValue, forKey: defaultKey)
            } else {
                UserDefaults.standard.set(offSentinel, forKey: defaultKey)
            }
        }
    }

    static var defaultTimeChosen: Bool {
        guard let stored = UserDefaults.standard.object(forKey: defaultKey) as? Int else { return false }
        return (0..<1440).contains(stored)
    }

    static var defaultTimeDate: Date { timeDate(defaultMinutes ?? dayDefaultMinutes) }

    static var nudgeEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: nudgeEnabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: nudgeEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: nudgeEnabledKey) }
    }

    static var nudgeMinutes: Int {
        get {
            guard let stored = UserDefaults.standard.object(forKey: nudgeMinutesKey) as? Int else { return morningDefault }
            return min(23 * 60 + 59, max(0, stored))
        }
        set { UserDefaults.standard.set(newValue, forKey: nudgeMinutesKey) }
    }

    static var nudgeTimeDate: Date { timeDate(nudgeMinutes) }

    static var calendarEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: calendarEnabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: calendarEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: calendarEnabledKey) }
    }

    static var calendarDenied: Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .denied, .restricted: return true
        default: return false
        }
    }

    static func timeDate(_ minutes: Int) -> Date {
        Calendar.current.date(from: DateComponents(hour: minutes / 60, minute: minutes % 60)) ?? Date()
    }

    static func minutes(from date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return min(23 * 60 + 59, max(0, (parts.hour ?? 9) * 60 + (parts.minute ?? 0)))
    }

    static func install(onNotice: @escaping (MacNotice) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.delegate = MacAlertDelegate.shared
        let start = UNNotificationAction(identifier: "start", title: "Start that one", options: [.foreground])
        let talk = UNNotificationAction(identifier: "talk", title: "Talk", options: [.foreground])
        let morning = UNNotificationCategory(identifier: "morning", actions: [start, talk], intentIdentifiers: [])
        let snooze = UNNotificationAction(identifier: snoozeAction, title: "Snooze", options: [])
        let hour = UNNotificationAction(identifier: snoozeHourAction, title: "1 hour", options: [])
        let tomorrow = UNNotificationAction(identifier: snoozeTomorrowAction, title: "Tomorrow", options: [])
        let complete = UNNotificationAction(identifier: completeAction, title: "Mark as complete", options: [])
        let due = UNNotificationCategory(identifier: categoryId, actions: [snooze, hour, tomorrow, complete], intentIdentifiers: [])
        center.setNotificationCategories([morning, due])
        MacAlertDelegate.shared.onNotice = onNotice
    }

    static func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default:
            return false
        }
    }

    static func notificationsDenied() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .denied
    }

    /// Opening the app cancels today's morning note. Later opens the same day do nothing.
    static func noteOpened() {
        let today = dayString()
        guard UserDefaults.standard.string(forKey: openedDayKey) != today else { return }
        UserDefaults.standard.set(today, forKey: openedDayKey)
        let count = todayCount
        let first = todayFirst
        Task { await writeMorning(count: count, first: first) }
    }

    static func reschedule(api: MacAPI, zone: String?, timeStyle: TimeStyle = .standard12h) async {
        await writeMorning(count: todayCount, first: todayFirst)
        guard let tasks: [MacTask] = try? await api.get("tasks?view=all") else { return }
        await writeAlerts(tasks, zone: zone, timeStyle: timeStyle)
        await applyCalendar(tasks, zone: zone)
    }

    static func sync(api: MacAPI, zone: String?, todayCount count: Int, todayFirst first: String?, timeStyle: TimeStyle = .standard12h) async {
        todayCount = count
        todayFirst = first
        await writeMorning(count: count, first: first)
        guard let tasks: [MacTask] = try? await api.get("tasks?view=all") else { return }
        await writeAlerts(tasks, zone: zone, timeStyle: timeStyle)
        await applyCalendar(tasks, zone: zone)
    }

    static func clear() async {
        await clearDue()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [morningId])
        await removeCalendar()
    }

    private struct Hit {
        let id: String
        let title: String
        let due: Date
        let fire: Date
        let durationMinutes: Int
        let ringing: Bool
    }

    private static func writeAlerts(_ tasks: [MacTask], zone: String?, timeStyle: TimeStyle = .standard12h) async {
        guard dueEnabled else {
            await clearDue()
            return
        }
        guard await requestPermission() else { return }
        let now = Date()
        pruneSnoozes(openIds: Set(tasks.map(\.id)), now: now)
        let wanted = moments(tasks, zone: zone, now: now)
        let upcoming = wanted.filter { $0.fire > now.addingTimeInterval(5) }.sorted { $0.fire < $1.fire }
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let dueIds = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: dueIds)
        let room = max(0, 64 - (pending.count - dueIds.count))
        let keep = Set(wanted.map(\.id))
        let delivered = await center.deliveredNotifications()
        let stale = delivered.map(\.request.identifier).filter { id in
            guard id.hasPrefix(prefix) else { return false }
            return !keep.contains(String(id.dropFirst(prefix.count)))
        }
        center.removeDeliveredNotifications(withIdentifiers: stale)
        for hit in upcoming.prefix(room) {
            await scheduleOne(id: hit.id, title: hit.title, fire: hit.fire, ringing: hit.ringing, dueLabel: hit.ringing ? nil : hit.due, timeStyle: timeStyle)
        }
    }

    private static func scheduleOne(id: String, title: String, fire: Date, ringing: Bool, dueLabel: Date?, timeStyle: TimeStyle = .standard12h) async {
        let content = UNMutableNotificationContent()
        content.title = title
        if ringing || dueLabel == nil {
            content.body = "Time for this"
        } else if let dueLabel {
            content.body = "Due at \(MacDay.formatTime(dueLabel, style: timeStyle))"
        }
        content.sound = .default
        content.categoryIdentifier = categoryId
        content.threadIdentifier = "taskr.due"
        content.userInfo = ["taskId": id]
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: prefix + id, content: content, trigger: trigger)
        )
    }

    static func snooze(action: String, id: String, title: String) async {
        guard let until = snoozeUntil(action) else { return }
        rememberSnooze(id, until: until)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        await silence(id)
        await scheduleOne(id: id, title: name.isEmpty ? "Task" : name, fire: until, ringing: true, dueLabel: nil)
        struct Body: Encodable { let until: String }
        try? await MacAPI().postVoid("tasks/\(id)/snooze", body: Body(until: ISO.string(until)))
    }

    static func finish(id: String) async {
        forgetSnooze(id)
        await silence(id)
        try? await MacAPI().postVoid("tasks/\(id)/complete")
    }

    private static func snoozeUntil(_ action: String, now: Date = Date()) -> Date? {
        switch action {
        case snoozeAction: return now.addingTimeInterval(15 * 60)
        case snoozeHourAction: return now.addingTimeInterval(60 * 60)
        case snoozeTomorrowAction:
            let day = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
            return clock(defaultMinutes ?? dayDefaultMinutes, on: day)
        default: return nil
        }
    }

    private static func moments(_ tasks: [MacTask], zone: String?, now: Date) -> [Hit] {
        tasks.compactMap { task -> Hit? in
            guard task.status == "captured" || task.status == "active" else { return nil }
            if let until = wakeTime(for: task, now: now) {
                return hit(task, due: until, fire: until, ringing: true)
            }
            let stamps = dates(on: task)
            let due: Date
            if let explicit = stamps.first(where: { !MacDay.isDateOnly($0, zone: zone) }) {
                due = explicit
            } else if let minutes = defaultMinutes, let day = stamps.first {
                due = clock(minutes, on: day)
            } else {
                return nil
            }
            return hit(task, due: due, fire: due.addingTimeInterval(TimeInterval(-leadMinutes * 60)), ringing: false)
        }
    }

    private static func calendarHits(_ tasks: [MacTask], zone: String?) -> [Hit] {
        tasks.compactMap { task -> Hit? in
            guard task.status == "captured" || task.status == "active" else { return nil }
            let stamps = dates(on: task)
            if let explicit = stamps.first(where: { !MacDay.isDateOnly($0, zone: zone) }) {
                return hit(task, due: explicit, fire: explicit, ringing: false)
            }
            guard defaultTimeChosen, let minutes = defaultMinutes, let day = stamps.first else { return nil }
            let due = clock(minutes, on: day)
            return hit(task, due: due, fire: due, ringing: false)
        }
    }

    private static func hit(_ task: MacTask, due: Date, fire: Date, ringing: Bool) -> Hit? {
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return Hit(
            id: task.id,
            title: title,
            due: due,
            fire: fire,
            durationMinutes: min(240, max(15, task.estimateMinutes ?? 30)),
            ringing: ringing
        )
    }

    private static func dates(on task: MacTask) -> [Date] {
        [task.attentionDate, task.hardDeadline].compactMap { raw in
            guard let raw else { return nil }
            return ISO.date(raw)
        }
    }

    private static func wakeTime(for task: MacTask, now: Date) -> Date? {
        let local = localSnooze(task.id, now: now)
        let remote: Date? = {
            guard let raw = task.snoozedUntil, let until = ISO.date(raw), until > now else { return nil }
            return until
        }()
        switch (local, remote) {
        case let (left?, right?): return max(left, right)
        case let (left?, nil): return left
        case let (nil, right?): return right
        default: return nil
        }
    }

    private static func clock(_ minutes: Int, on day: Date) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        return Calendar.current.date(from: parts) ?? day
    }

    private static func snoozeMap() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: snoozeKey) as? [String: String] ?? [:]
    }

    private static func rememberSnooze(_ id: String, until: Date) {
        var map = snoozeMap()
        map[id] = ISO.string(until)
        UserDefaults.standard.set(map, forKey: snoozeKey)
    }

    private static func forgetSnooze(_ id: String) {
        var map = snoozeMap()
        map.removeValue(forKey: id)
        UserDefaults.standard.set(map, forKey: snoozeKey)
    }

    private static func localSnooze(_ id: String, now: Date) -> Date? {
        guard let raw = snoozeMap()[id], let until = ISO.date(raw), until > now else { return nil }
        return until
    }

    private static func pruneSnoozes(openIds: Set<String>, now: Date) {
        var map = snoozeMap()
        for (id, raw) in map {
            let until = ISO.date(raw)
            if until == nil || until! <= now || !openIds.contains(id) {
                map.removeValue(forKey: id)
            }
        }
        UserDefaults.standard.set(map, forKey: snoozeKey)
    }

    private static func clearDue() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        let ids = (pending.map(\.identifier) + delivered.map(\.request.identifier)).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        UserDefaults.standard.removeObject(forKey: snoozeKey)
    }

    private static func silence(_ id: String) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [prefix + id])
        center.removeDeliveredNotifications(withIdentifiers: [prefix + id])
    }

    private static func writeMorning(count: Int, first: String?) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [morningId])
        guard nudgeEnabled, count > 0 else { return }
        guard await requestPermission() else { return }
        guard let fire = nextMorning(openedDay: UserDefaults.standard.string(forKey: openedDayKey)) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Taskr"
        if let first, !first.isEmpty {
            content.body = "\(count) today. \(first)."
        } else {
            content.body = "\(count) on today."
        }
        content.sound = .default
        content.categoryIdentifier = "morning"
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: morningId, content: content, trigger: trigger))
    }

    private static func nextMorning(openedDay: String?) -> Date? {
        let calendar = Calendar.current
        let now = Date()
        var parts = calendar.dateComponents([.year, .month, .day], from: now)
        parts.hour = nudgeMinutes / 60
        parts.minute = nudgeMinutes % 60
        guard var fire = calendar.date(from: parts) else { return nil }
        if openedDay == dayString(now) || fire <= now {
            guard let next = calendar.date(byAdding: .day, value: 1, to: fire) else { return nil }
            fire = next
        }
        return fire
    }

    private static func dayString(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func applyCalendar(_ tasks: [MacTask], zone: String?) async {
        guard calendarEnabled else {
            await removeCalendar()
            return
        }
        guard await calendarAccess() else { return }
        guard let calendar = ensureCalendar() else { return }
        let span = Calendar.current
        let start = span.date(byAdding: .year, value: -1, to: Date()) ?? Date()
        let end = span.date(byAdding: .year, value: 1, to: Date()) ?? Date()
        let wanted = calendarHits(tasks, zone: zone).filter { $0.due >= start && $0.due <= end }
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

    private static func removeCalendar() async {
        guard await calendarAccess(prompt: false) else { return }
        guard let id = UserDefaults.standard.string(forKey: calendarIdKey),
              let calendar = store.calendar(withIdentifier: id) else { return }
        try? store.removeCalendar(calendar, commit: true)
        UserDefaults.standard.removeObject(forKey: calendarIdKey)
    }

    private static func calendarAccess(prompt: Bool = true) async -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .fullAccess || status == .authorized { return true }
        guard prompt, status == .notDetermined else { return false }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    private static func ensureCalendar() -> EKCalendar? {
        if let id = UserDefaults.standard.string(forKey: calendarIdKey),
           let calendar = store.calendar(withIdentifier: id) {
            return calendar
        }
        if let found = store.calendars(for: .event).first(where: { $0.title == "Taskr" && $0.allowsContentModifications }) {
            UserDefaults.standard.set(found.calendarIdentifier, forKey: calendarIdKey)
            return found
        }
        guard let source = writableSource() else { return nil }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "Taskr"
        calendar.source = source
        calendar.color = NSColor(red: 0.30, green: 0.62, blue: 0.44, alpha: 1)
        do {
            try store.saveCalendar(calendar, commit: true)
            UserDefaults.standard.set(calendar.calendarIdentifier, forKey: calendarIdKey)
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

final class MacAlertDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MacAlertDelegate()
    var onNotice: ((MacNotice) -> Void)?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let action = response.actionIdentifier
        let info = response.notification.request.content.userInfo
        let taskId = info["taskId"] as? String
        let title = response.notification.request.content.title
        Task {
            if MacAlerts.snoozeActions.contains(action), let taskId {
                await MacAlerts.snooze(action: action, id: taskId, title: title)
            } else if action == MacAlerts.completeAction, let taskId {
                await MacAlerts.finish(id: taskId)
            }
            completionHandler()
            let notice: MacNotice?
            if MacAlerts.snoozeActions.contains(action) || action == MacAlerts.completeAction {
                notice = .changed
            } else if action == "talk" {
                notice = .talk
            } else if let taskId {
                notice = .open(taskId)
            } else if action == "start" || action == UNNotificationDefaultActionIdentifier {
                notice = nil
            } else {
                notice = nil
            }
            if let notice {
                await MainActor.run { self.onNotice?(notice) }
            }
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
