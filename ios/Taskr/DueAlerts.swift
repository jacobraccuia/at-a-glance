import Foundation
import UserNotifications

/// A local alert for a task that has a clock, or a date plus the default time.
enum DueAlerts {
    static let categoryId = "due"
    static let completeAction = "complete"
    static let prefix = "taskr.due."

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
            guard let stored = UserDefaults.standard.object(forKey: defaultKey) as? Int, (0..<1440).contains(stored) else { return nil }
            return stored
        }
        set {
            if let newValue, (0..<1440).contains(newValue) {
                UserDefaults.standard.set(newValue, forKey: defaultKey)
            } else {
                UserDefaults.standard.removeObject(forKey: defaultKey)
            }
        }
    }

    static var defaultTimeDate: Date {
        timeDate(defaultMinutes ?? 15 * 60)
    }

    static func timeDate(_ minutes: Int) -> Date {
        Calendar.current.date(from: DateComponents(hour: minutes / 60, minute: minutes % 60)) ?? Date()
    }

    static func minutes(from date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return min(23 * 60 + 59, max(0, (parts.hour ?? 15) * 60 + (parts.minute ?? 0)))
    }

    static var category: UNNotificationCategory {
        let complete = UNNotificationAction(identifier: completeAction, title: "Mark as complete", options: [])
        return UNNotificationCategory(identifier: categoryId, actions: [complete], intentIdentifiers: [])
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

    static func refresh(api: APIClient, accountTimeZone: String?) async {
        await enqueue {
            guard let tasks: [TaskItem] = try? await api.get("tasks?view=all") else { return }
            await writeAlerts(tasks, accountTimeZone: accountTimeZone)
            await TaskrCalendar.apply(tasks, accountTimeZone: accountTimeZone)
        }
    }

    static func schedule(_ tasks: [TaskItem], accountTimeZone: String?) async {
        await enqueue {
            await writeAlerts(tasks, accountTimeZone: accountTimeZone)
            await TaskrCalendar.apply(tasks, accountTimeZone: accountTimeZone)
        }
    }

    private static func writeAlerts(_ tasks: [TaskItem], accountTimeZone: String?) async {
        guard enabled else {
            await performClear()
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        await performSchedule(tasks, accountTimeZone: accountTimeZone)
    }

    private static func performClear() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        let ids = (pending.map(\.identifier) + delivered.map(\.request.identifier)).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    private static func performSchedule(_ tasks: [TaskItem], accountTimeZone: String?) async {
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
            let content = UNMutableNotificationContent()
            content.title = hit.title
            content.body = "Due at \(hit.due.formatted(date: .omitted, time: .shortened))"
            content.sound = .default
            content.categoryIdentifier = categoryId
            content.threadIdentifier = "taskr.due"
            content.userInfo = ["taskId": hit.id]
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: hit.fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: prefix + hit.id, content: content, trigger: trigger))
        }
    }

    struct Moment {
        let id: String
        let title: String
        let due: Date
        let fire: Date
        let durationMinutes: Int
    }

    static func moments(_ tasks: [TaskItem], accountTimeZone: String?, now: Date = Date()) -> [Moment] {
        tasks.compactMap { moment(for: $0, accountTimeZone: accountTimeZone, now: now) }
    }

    private static func moment(for task: TaskItem, accountTimeZone: String?, now: Date) -> Moment? {
        guard task.status == .captured || task.status == .active else { return nil }
        if let raw = task.snoozedUntil, let until = ISO8601.date(raw), until > now { return nil }
        let stamps = [task.attentionDate, task.hardDeadline].compactMap { raw -> Date? in
            guard let raw else { return nil }
            return ISO8601.date(raw)
        }
        let explicit = stamps.first { !DayStamp.isDateOnly($0, accountTimeZone: accountTimeZone) }
        let due: Date
        if let explicit {
            due = explicit
        } else if let minutes = defaultMinutes, let day = stamps.first {
            due = clock(minutes, on: day)
        } else {
            return nil
        }
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let fire = due.addingTimeInterval(TimeInterval(-leadMinutes * 60))
        let duration = min(240, max(15, task.estimateMinutes ?? 30))
        return Moment(id: task.id, title: title, due: due, fire: fire, durationMinutes: duration)
    }

    private static func clock(_ minutes: Int, on day: Date) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        return Calendar.current.date(from: parts) ?? day
    }
}
