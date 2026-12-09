import Foundation
import UserNotifications

/// A local alert for a task that has a clock, or a date plus the default time.
enum DueAlerts {
    static let categoryId = "due"
    static let completeAction = "complete"
    /// First lock-screen button. Fifteen minutes, then the alert rings again.
    static let snoozeAction = "snooze"
    static let snoozeHourAction = "snooze-hour"
    static let snoozeTomorrowAction = "snooze-tomorrow"
    static let snoozeActions: Set<String> = [snoozeAction, snoozeHourAction, snoozeTomorrowAction]
    static let prefix = "taskr.due."
    /// A date with no clock rings at this time until the person picks another.
    static let dayDefaultMinutes = 9 * 60

    static let leadChoices: [Lead] = [
        Lead(minutes: 0, label: "At the time"),
        Lead(minutes: 5, label: "5 minutes before"),
        Lead(minutes: 15, label: "15 minutes before"),
        Lead(minutes: 30, label: "30 minutes before"),
        Lead(minutes: 60, label: "1 hour before"),
        Lead(minutes: 1440, label: "1 day before"),
    ]

    struct Lead: Identifiable, Hashable {
        let minutes: Int
        let label: String
        var id: Int { minutes }
    }

    private static let enabledKey = "taskr.due.enabled"
    private static let leadKey = "taskr.due.lead"
    private static let defaultKey = "taskr.due.defaultMinutes"
    private static let snoozeKey = "taskr.due.localSnooze"
    private static let offSentinel = -1

    static var enabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var leadMinutes: Int {
        get {
            let stored = UserDefaults.standard.object(forKey: leadKey) as? Int ?? 0
            return leadChoices.contains { $0.minutes == stored } ? stored : 0
        }
        set { UserDefaults.standard.set(newValue, forKey: leadKey) }
    }

    /// Minutes after midnight for a dated task with no clock. Nil leaves that task quiet.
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

    /// True after the person saves a default time. The implicit 9:00 stays off the calendar.
    static var defaultTimeChosen: Bool {
        guard let stored = UserDefaults.standard.object(forKey: defaultKey) as? Int else { return false }
        return (0..<1440).contains(stored)
    }

    static var defaultTimeDate: Date {
        timeDate(defaultMinutes ?? dayDefaultMinutes)
    }

    static func timeDate(_ minutes: Int) -> Date {
        Calendar.current.date(from: DateComponents(hour: minutes / 60, minute: minutes % 60)) ?? Date()
    }

    static func minutes(from date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return min(23 * 60 + 59, max(0, (parts.hour ?? 9) * 60 + (parts.minute ?? 0)))
    }

    static var category: UNNotificationCategory {
        let snooze = UNNotificationAction(identifier: snoozeAction, title: "Snooze", options: [])
        let hour = UNNotificationAction(identifier: snoozeHourAction, title: "1 hour", options: [])
        let tomorrow = UNNotificationAction(identifier: snoozeTomorrowAction, title: "Tomorrow", options: [])
        let complete = UNNotificationAction(identifier: completeAction, title: "Mark as complete", options: [])
        return UNNotificationCategory(identifier: categoryId, actions: [snooze, hour, tomorrow, complete], intentIdentifiers: [])
    }

    private static let lock = NSLock()
    private static var tail: Task<Void, Never> = Task {}

    private static func enqueue(_ work: @escaping () async -> Void) async {
        let next: Task<Void, Never> = lock.withLock {
            let previous = tail
            let created = Task {
                await previous.value
                await work()
            }
            tail = created
            return created
        }
        await next.value
    }

    static func clear() async {
        await enqueue {
            await performClear()
            await TaskrCalendar.remove()
        }
    }

    static func refresh(api: APIClient, accountTimeZone: String?, timeStyle: TimeStyle = .standard12h) async {
        await enqueue {
            guard let tasks: [TaskItem] = try? await api.get("tasks?view=all") else { return }
            await writeAlerts(tasks, accountTimeZone: accountTimeZone, timeStyle: timeStyle)
            await TaskrCalendar.apply(tasks, accountTimeZone: accountTimeZone)
        }
    }

    static func schedule(_ tasks: [TaskItem], accountTimeZone: String?, timeStyle: TimeStyle = .standard12h) async {
        await enqueue {
            await writeAlerts(tasks, accountTimeZone: accountTimeZone, timeStyle: timeStyle)
            await TaskrCalendar.apply(tasks, accountTimeZone: accountTimeZone)
        }
    }

    /// Lock-screen Snooze. Rings again without opening the app. A failed save still rings on this phone.
    static func snoozeFromLock(action: String, taskId: String, title: String) async {
        guard let until = snoozeUntil(action) else { return }
        rememberSnooze(taskId, until: until)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        await enqueue {
            await silence(taskId)
            await scheduleOne(id: taskId, title: name.isEmpty ? "Task" : name, fire: until, ringing: true)
        }
        _ = await postSnooze(id: taskId, until: until)
    }

    /// Lock-screen complete. Stops the alert, then marks the task done.
    static func completeFromLock(taskId: String) async {
        forgetSnooze(taskId)
        await enqueue { await silence(taskId) }
        _ = await postComplete(id: taskId)
    }

    static func snoozeUntil(_ action: String, now: Date = Date()) -> Date? {
        switch action {
        case snoozeAction:
            return now.addingTimeInterval(15 * 60)
        case snoozeHourAction:
            return now.addingTimeInterval(60 * 60)
        case snoozeTomorrowAction:
            let day = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
            return clock(defaultMinutes ?? dayDefaultMinutes, on: day)
        default:
            return nil
        }
    }

    private static func postSnooze(id: String, until: Date) async -> Bool {
        let stamp = ISO8601.string(until)
        do {
            try await APIClient().postVoid("tasks/\(id)/snooze", body: SnoozeBody(until: stamp))
            return true
        } catch {
            return await LiveTaskRemote.snooze(id, until: stamp)
        }
    }

    private static func postComplete(id: String) async -> Bool {
        do {
            try await APIClient().postVoid("tasks/\(id)/complete")
            return true
        } catch {
            return await LiveTaskRemote.complete(id)
        }
    }

    private struct SnoozeBody: Encodable {
        let until: String
    }

    private static func writeAlerts(_ tasks: [TaskItem], accountTimeZone: String?, timeStyle: TimeStyle = .standard12h) async {
        guard enabled else {
            await performClear()
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        pruneSnoozes(openIds: Set(tasks.map(\.id)), now: Date())
        await performSchedule(tasks, accountTimeZone: accountTimeZone, timeStyle: timeStyle)
    }

    private static func performClear() async {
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
        let nid = prefix + id
        center.removePendingNotificationRequests(withIdentifiers: [nid])
        center.removeDeliveredNotifications(withIdentifiers: [nid])
    }

    private static func performSchedule(_ tasks: [TaskItem], accountTimeZone: String?, timeStyle: TimeStyle = .standard12h) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let now = Date()
        let wanted = moments(tasks, accountTimeZone: accountTimeZone, now: now)
        let upcoming = wanted.filter { $0.fire > now.addingTimeInterval(5) }.sorted { $0.fire < $1.fire }

        let pending = await center.pendingNotificationRequests()
        let dueIds = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: dueIds)
        let room = max(0, 64 - (pending.count - dueIds.count))

        let keep = Set(wanted.map(\.id))
        let delivered = await center.deliveredNotifications()
        let stale = delivered.map(\.request.identifier).filter { id in
            guard id.hasPrefix(prefix) else { return false }
            let taskId = String(id.dropFirst(prefix.count))
            return !keep.contains(taskId)
        }
        center.removeDeliveredNotifications(withIdentifiers: stale)

        for hit in upcoming.prefix(room) {
            if hit.ringing {
                await scheduleOne(id: hit.id, title: hit.title, fire: hit.fire, ringing: true, timeStyle: timeStyle)
            } else {
                await scheduleOne(id: hit.id, title: hit.title, fire: hit.fire, ringing: false, dueLabel: hit.due, timeStyle: timeStyle)
            }
        }
    }

    private static func scheduleOne(id: String, title: String, fire: Date, ringing: Bool, dueLabel: Date? = nil, timeStyle: TimeStyle = .standard12h) async {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        if ringing {
            content.body = "Time for this"
            content.sound = .defaultRingtone
        } else if let dueLabel {
            content.body = "Due at \(DayStamp.formatTime(dueLabel, style: timeStyle))"
            content.sound = .default
        } else {
            content.body = "Time for this"
            content.sound = .defaultRingtone
        }
        content.relevanceScore = 1
        content.categoryIdentifier = categoryId
        content.threadIdentifier = "taskr.due"
        content.userInfo = ["taskId": id]
        let interval = fire.timeIntervalSinceNow
        let trigger: UNNotificationTrigger
        if ringing && dueLabel == nil && interval > 1 {
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        } else {
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        }
        try? await center.add(UNNotificationRequest(identifier: prefix + id, content: content, trigger: trigger))
    }

    struct Moment {
        let id: String
        let title: String
        let due: Date
        let fire: Date
        let durationMinutes: Int
        /// Snooze coming back. Lead time does not apply, and the sound is the ringtone.
        let ringing: Bool
    }

    static func moments(_ tasks: [TaskItem], accountTimeZone: String?, now: Date = Date()) -> [Moment] {
        tasks.compactMap { moment(for: $0, accountTimeZone: accountTimeZone, now: now) }
    }

    /// Clock the person set, for the calendar. A snooze does not move the event. Implicit 9:00 stays off it.
    static func calendarMoments(_ tasks: [TaskItem], accountTimeZone: String?) -> [Moment] {
        tasks.compactMap { task -> Moment? in
            guard task.status == .captured || task.status == .active else { return nil }
            let stamps = dates(on: task)
            if let explicit = stamps.first(where: { !DayStamp.isDateOnly($0, accountTimeZone: accountTimeZone) }) {
                return listed(task, due: explicit, fire: explicit, ringing: false)
            }
            guard defaultTimeChosen, let minutes = defaultMinutes, let day = stamps.first else { return nil }
            let due = clock(minutes, on: day)
            return listed(task, due: due, fire: due, ringing: false)
        }
    }

    private static func moment(for task: TaskItem, accountTimeZone: String?, now: Date) -> Moment? {
        guard task.status == .captured || task.status == .active else { return nil }
        if let until = wakeTime(for: task, now: now) {
            return listed(task, due: until, fire: until, ringing: true)
        }
        let stamps = dates(on: task)
        let explicit = stamps.first { !DayStamp.isDateOnly($0, accountTimeZone: accountTimeZone) }
        let due: Date
        if let explicit {
            due = explicit
        } else if let minutes = defaultMinutes, let day = stamps.first {
            due = clock(minutes, on: day)
        } else {
            return nil
        }
        let fire = due.addingTimeInterval(TimeInterval(-leadMinutes * 60))
        return listed(task, due: due, fire: fire, ringing: false)
    }

    private static func dates(on task: TaskItem) -> [Date] {
        [task.attentionDate, task.hardDeadline].compactMap { raw -> Date? in
            guard let raw else { return nil }
            return ISO8601.date(raw)
        }
    }

    private static func listed(_ task: TaskItem, due: Date, fire: Date, ringing: Bool) -> Moment? {
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let duration = min(240, max(15, task.estimateMinutes ?? 30))
        return Moment(id: task.id, title: title, due: due, fire: fire, durationMinutes: duration, ringing: ringing)
    }

    private static func wakeTime(for task: TaskItem, now: Date) -> Date? {
        let local = localSnooze(task.id, now: now)
        let remote: Date? = {
            guard let raw = task.snoozedUntil, let until = ISO8601.date(raw), until > now else { return nil }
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
        map[id] = ISO8601.string(until)
        UserDefaults.standard.set(map, forKey: snoozeKey)
    }

    private static func forgetSnooze(_ id: String) {
        var map = snoozeMap()
        map.removeValue(forKey: id)
        UserDefaults.standard.set(map, forKey: snoozeKey)
    }

    private static func localSnooze(_ id: String, now: Date) -> Date? {
        guard let raw = snoozeMap()[id], let until = ISO8601.date(raw), until > now else { return nil }
        return until
    }

    private static func pruneSnoozes(openIds: Set<String>, now: Date) {
        var map = snoozeMap()
        for (id, raw) in map {
            let until = ISO8601.date(raw)
            if until == nil || until! <= now || !openIds.contains(id) {
                map.removeValue(forKey: id)
            }
        }
        UserDefaults.standard.set(map, forKey: snoozeKey)
    }
}
