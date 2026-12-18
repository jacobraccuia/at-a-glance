import Foundation
import SwiftUI

struct MacUser: Codable {
    let id: String
    let email: String
    let displayName: String
    let timezone: String?
    let isGuest: Bool?
    let personalityId: String?
    let assistantFocus: String?
    let look: String?
    let home: String?
    let hideWork: Bool?
    let hideFinished: Bool?
    let winMinutes: Int?
    let boardSet: Bool?
}

struct MacBucket: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var color: String?
    var sortOrder: Int
    var isDefault: Bool
    var archivedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, name, color, sortOrder, isDefault, archivedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        archivedAt = try c.decodeIfPresent(String.self, forKey: .archivedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encode(sortOrder, forKey: .sortOrder)
        try c.encode(isDefault, forKey: .isDefault)
        try c.encodeIfPresent(archivedAt, forKey: .archivedAt)
    }
}

struct MacTask: Codable, Identifiable {
    let id: String
    var title: String
    var notes: String?
    var status: String
    var bucketId: String?
    var bucket: MacBucket?
    var attentionDate: String?
    var hardDeadline: String?
    var estimateMinutes: Int?
    var importance: String?
    var effort: String?
    var waitingOn: String?
    var completedAt: String?
    var createdAt: String?
    var snoozedUntil: String?
    var recurrenceRuleId: String?
    var recurrenceRule: MacRepeat?
    var featureRequest: MacFeature?
    var preps: [PrepMark]?

    init(id: String, title: String, status: String) {
        self.id = id
        self.title = title
        self.notes = nil
        self.status = status
        self.bucketId = nil
        self.bucket = nil
        self.attentionDate = nil
        self.hardDeadline = nil
        self.estimateMinutes = nil
        self.importance = nil
        self.effort = nil
        self.waitingOn = nil
        self.completedAt = nil
        self.createdAt = nil
        self.snoozedUntil = nil
        self.recurrenceRuleId = nil
        self.recurrenceRule = nil
        self.featureRequest = nil
        self.preps = nil
    }
}

struct MacFeature: Codable {
    var status: String
    var prUrl: String?
}

struct MacRepeat: Codable {
    var frequency: String
    var interval: Int
    var byWeekday: [Int]
    var byMonthday: Int?
    /// Monthly only: week of the month for byWeekday[0]. 1...5, or -1 for the last.
    var bySetPos: Int? = nil
    var startDate: String
    var endDate: String?
}

struct MacOccurrence: Codable, Identifiable {
    let id: String
    let taskId: String
    var occurrenceDate: String?
    var status: String
    var task: MacTask?
}

struct MacPulse: Decodable {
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

struct TodayPayload: Decodable {
    let tasks: [MacTask]
    let occurrences: [MacOccurrence]
}

enum SideList: String, CaseIterable, Identifiable {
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
}

enum Horizon: String, CaseIterable, Identifiable {
    case past, today, tomorrow, nextWeek, later, waiting
    var id: String { rawValue }
    var label: String {
        switch self {
        case .waiting: return "Waiting"
        case .past: return "Past"
        case .today: return "Today"
        case .tomorrow: return "Tomorrow"
        case .nextWeek: return "Upcoming"
        case .later: return "Later"
        }
    }
}

@MainActor
final class MacModel: ObservableObject {
    let api = MacAPI()
    @Published var user: MacUser?
    @Published var booting = true
    @Published var list: SideList = .all
    /// "" is every open bucket. "__archive" is the archive list.
    @Published var bucketSpot = ""
    @Published var search = ""
    @Published var statusFilter = ""
    @Published var hideWork = false
    @Published var hideFinished = false
    @Published var look = UserDefaults.standard.string(forKey: "taskr.palette") ?? "auto"
    @Published var home = UserDefaults.standard.string(forKey: "taskr.home") ?? "all"
    private var winMinutes = 30
    private var applyingBoard = false
    private var appliedHome = false
    private var boardPush: Task<Void, Never>?
    @Published var buckets: [MacBucket] = []
    @Published var tasks: [MacTask] = []
    @Published var occurrences: [MacOccurrence] = []
    @Published var tomorrowTasks: [MacTask] = []
    @Published var tomorrowOccurrences: [MacOccurrence] = []
    @Published var finished: [MacTask] = []
    @Published var archived: [MacTask] = []
    @Published var openCount: Int?
    @Published var followUps: [MacReviewCandidate] = []
    /// Possible tasks from recent meetings, scanned in Pending under each meeting's name.
    @Published var maybeCount = 0
    @Published var meetingsToScan = 0
    @Published var readWarning: MacIntegrationNotice?
    @Published var pulse: MacPulse?
    @Published var error: String?
    /// A quiet line in the list after an add. Not part of the add bar.
    @Published var landedLine: String?
    @Published var landedPlace: String?
    private var landedFade: Task<Void, Never>?
    @Published var talkOpen = false
    /// Select mode: click rows to pick them, then delete them together.
    @Published var picking = false
    @Published var picked: Set<String> = []
    /// Task a notification or calendar link asked to open.
    @Published var incoming: MacTask?
    /// Typed tasks shown before the server answers.
    @Published var localAdds: [MacLocalAdd] = []

    func restore() async {
        hideWork = UserDefaults.standard.bool(forKey: "taskr.hideWork")
        hideFinished = UserDefaults.standard.bool(forKey: "taskr.hideFinished")
        if let saved = MacDisk.loadAccount() {
            user = saved
            restoreOutbox()
        }
        do {
            let fresh: MacUser = try await api.get("auth/me")
            keep(fresh)
        } catch {
            if (error as? MacAPIError)?.status == 401 {
                resetOutbox()
                MacDisk.clear()
                user = nil
                tasks = []
                finished = []
            }
        }
        adoptBoard()
        if tasks.isEmpty, let snap = MacDisk.loadSnap(view: list.rawValue) {
            apply(snap)
        }
        booting = false
        if user != nil { await reload() }
    }

    private func keep(_ account: MacUser) {
        if MacDisk.loadAccount()?.id != account.id {
            resetOutbox()
            MacDisk.clearBoards()
        }
        user = account
        MacDisk.saveAccount(account)
    }

    func login(email: String, password: String) async throws {
        let fresh: MacUser = try await api.post("auth/login", body: ["email": email, "password": password])
        keep(fresh)
        adoptBoard()
        await reload()
    }

    func register(email: String, password: String, displayName: String) async throws {
        let fresh: MacUser = try await api.post("auth/register", body: [
            "email": email,
            "password": password,
            "displayName": displayName,
            "timezone": TimeZone.current.identifier,
        ])
        keep(fresh)
        adoptBoard()
        await reload()
    }

    func loginWithGoogle(idToken: String) async throws {
        let fresh: MacUser = try await api.post("auth/google", body: [
            "idToken": idToken,
            "timezone": TimeZone.current.identifier,
        ])
        keep(fresh)
        adoptBoard()
        await reload()
    }

    func guest() async throws {
        let fresh: MacUser = try await api.post("auth/guest", body: ["timezone": TimeZone.current.identifier])
        keep(fresh)
        adoptBoard()
        await reload()
    }

    func logout() async {
        try? await api.discard("auth/logout")
        HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        GlanceStore.clear()
        resetOutbox()
        MacDisk.clear()
        Task { await MacAlerts.clear() }
        user = nil
        tasks = []
        occurrences = []
        tomorrowTasks = []
        tomorrowOccurrences = []
        finished = []
        archived = []
        buckets = []
        openCount = nil
        landedLine = nil
        landedPlace = nil
        talkOpen = false
    }

    func setHideWork(_ on: Bool) {
        hideWork = on
        UserDefaults.standard.set(on, forKey: "taskr.hideWork")
        guard !applyingBoard else { return }
        scheduleBoardPush()
    }

    func setHideFinished(_ on: Bool) {
        hideFinished = on
        UserDefaults.standard.set(on, forKey: "taskr.hideFinished")
        guard !applyingBoard else { return }
        scheduleBoardPush()
    }

    func noteLookChange() {
        UserDefaults.standard.set(look, forKey: "taskr.palette")
        guard !applyingBoard else { return }
        scheduleBoardPush()
    }

    func noteHomeChange() {
        UserDefaults.standard.set(home, forKey: "taskr.home")
        guard !applyingBoard else { return }
        appliedHome = true
        list = home == "today" ? .today : .all
        scheduleBoardPush()
    }

    private func adoptBoard() {
        if let user, user.boardSet == true { applyBoard(user) }
    }

    private func applyBoard(_ account: MacUser) {
        applyingBoard = true
        if let look = account.look, LookCode.all.contains(look) {
            self.look = look
            UserDefaults.standard.set(look, forKey: "taskr.palette")
        }
        if let home = account.home, home == "today" || home == "all" {
            self.home = home
            UserDefaults.standard.set(home, forKey: "taskr.home")
            if !appliedHome {
                appliedHome = true
                list = home == "today" ? .today : .all
            }
        }
        if let hideWork = account.hideWork {
            self.hideWork = hideWork
            UserDefaults.standard.set(hideWork, forKey: "taskr.hideWork")
        }
        if let hideFinished = account.hideFinished {
            self.hideFinished = hideFinished
            UserDefaults.standard.set(hideFinished, forKey: "taskr.hideFinished")
        }
        if let winMinutes = account.winMinutes, winMinutes == 15 || winMinutes == 30 || winMinutes == 45 {
            self.winMinutes = winMinutes
        }
        applyingBoard = false
    }

    private func scheduleBoardPush() {
        guard user != nil else { return }
        boardPush?.cancel()
        boardPush = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await pushBoard()
        }
    }

    private func pushBoard() async {
        struct Body: Encodable {
            let look: String
            let home: String
            let hideWork: Bool
            let hideFinished: Bool
            let winMinutes: Int
            let boardSet: Bool
        }
        let homeValue = home == "today" ? "today" : "all"
        let lookValue = LookCode.all.contains(look) ? look : "auto"
        let body = Body(
            look: lookValue,
            home: homeValue,
            hideWork: hideWork,
            hideFinished: hideFinished,
            winMinutes: winMinutes == 15 || winMinutes == 45 ? winMinutes : 30,
            boardSet: true
        )
        guard let saved: MacUser = try? await api.patch("auth/preferences", body: body) else { return }
        user = saved
        MacDisk.saveAccount(saved)
    }

    /// The zone this Mac is in. Sent on the request. Not saved on the account.
    private func zoned(_ path: String) -> String {
        let zone = TimeZone.current.identifier.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "UTC"
        return path + (path.contains("?") ? "&" : "?") + "tz=\(zone)"
    }

    func reload() async {
        guard user != nil else { return }
        do {
            buckets = (try? await api.get("buckets")) ?? buckets
            if bucketSpot == "__archive" {
                archived = try await api.get("tasks?view=archived")
                error = nil
                await refreshGlance()
                return
            }
            var query = ["view": list.rawValue, "tz": TimeZone.current.identifier]
            if !search.isEmpty { query["search"] = search }
            if list == .all, !statusFilter.isEmpty { query["status"] = statusFilter }
            let qs = query.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }.joined(separator: "&")
            if list == .all {
                tasks = try await api.get("tasks?\(qs)")
                if let past: TodayPayload = try? await api.get(zoned("tasks?view=past")) {
                    occurrences = past.occurrences.filter { $0.status != "completed" }
                } else {
                    occurrences = []
                }
                tomorrowTasks = []
                tomorrowOccurrences = []
            } else {
                let page: TodayPayload = try await api.get("tasks?\(qs)")
                tasks = page.tasks
                occurrences = page.occurrences
                if list == .today, let soon: TodayPayload = try? await api.get(zoned("tasks?view=tomorrow")) {
                    tomorrowTasks = soon.tasks
                    tomorrowOccurrences = soon.occurrences
                } else {
                    tomorrowTasks = []
                    tomorrowOccurrences = []
                }
            }
            finished = statusFilter == "completed" ? [] : ((try? await api.get("tasks?status=completed")) ?? [])
            if list == .today, let next: MacPulse = try? await api.get(zoned("stats")), next.available {
                pulse = next
            }
            await refreshFollowUps()
            if search.isEmpty && statusFilter.isEmpty && (list == .today || list == .all) {
                MacDisk.saveSnap(MacDisk.Snap(
                    savedAt: Date(),
                    tasks: tasks,
                    occurrences: occurrences,
                    tomorrowTasks: tomorrowTasks,
                    tomorrowOccurrences: tomorrowOccurrences,
                    finished: finished,
                    buckets: buckets
                ), view: list.rawValue)
            }
            let seen = Set(tasks.map(\.id) + tomorrowTasks.map(\.id) + finished.map(\.id))
            localAdds.removeAll { add in
                if let sid = add.serverId, seen.contains(sid) { return true }
                return false
            }
            error = nil
            await refreshGlance()
            await flushOutbox()
        } catch {
            if tasks.isEmpty, let snap = MacDisk.loadSnap(view: list.rawValue) {
                apply(snap)
            }
            if let snap = MacDisk.loadSnap(view: list.rawValue), MacDisk.isStale(snap.savedAt), !tasks.isEmpty {
                self.error = "Out of date"
            } else if !tasks.isEmpty {
                self.error = nil
            } else {
                self.error = error.localizedDescription
            }
        }
    }

    func refreshFollowUps() async {
        guard let rows: [MacReviewCandidate] = try? await api.get("integrations/candidates?pending=1") else { return }
        followUps = rows.filter { ($0.reviewState ?? "pending") == "pending" }
        if let reviews: [MacMeetingReview] = try? await api.get("integrations/meeting-review") {
            maybeCount = reviews.reduce(0) { $0 + $1.maybes.count }
            meetingsToScan = reviews.count
        }
        let notices: [MacIntegrationNotice]? = try? await api.get("integrations/notices")
        readWarning = notices?.first { $0.kind == "read_failed" }
    }

    func dismissReadWarning() async {
        guard let notice = readWarning else { return }
        readWarning = nil
        try? await api.postVoid("integrations/notices/\(notice.id)/seen")
    }

    private func apply(_ snap: MacDisk.Snap) {
        tasks = snap.tasks
        occurrences = snap.occurrences
        tomorrowTasks = snap.tomorrowTasks
        tomorrowOccurrences = snap.tomorrowOccurrences
        finished = snap.finished
        if buckets.isEmpty { buckets = snap.buckets }
    }

    func move(_ task: MacTask, horizon: String, label: String) async {
        guard !task.id.hasPrefix("local-") else { return }
        struct Body: Encodable { let horizon: String; let tz: String }
        do {
            try await api.postVoid("tasks/\(task.id)/horizon", body: Body(horizon: horizon, tz: TimeZone.current.identifier))
            let back = ["today", "tomorrow", "nextWeek", "later"].contains(place(task).rawValue) ? place(task).rawValue : nil
            MacRecent.add(taskId: task.id, title: task.title, action: "Moved to \(label)", horizon: back, reopen: false)
            await reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func archive(_ task: MacTask) async {
        guard !task.id.hasPrefix("local-") else { return }
        withAnimation(.easeOut(duration: 0.2)) { removeLocally(task.id) }
        do {
            try await api.postVoid("tasks/\(task.id)/archive")
            MacRecent.add(taskId: task.id, title: task.title, action: "Archived", horizon: nil, reopen: true)
            await reload()
        } catch {
            self.error = error.localizedDescription
            await reload()
        }
    }

    func drop(_ task: MacTask) async {
        guard !task.id.hasPrefix("local-") else { return }
        withAnimation(.easeOut(duration: 0.2)) { removeLocally(task.id) }
        do {
            try await api.postVoid("tasks/\(task.id)/drop")
            MacRecent.add(taskId: task.id, title: task.title, action: "Deleted", horizon: nil, reopen: true)
            await reload()
        } catch {
            self.error = error.localizedDescription
            await reload()
        }
    }

    private func removeLocally(_ id: String) {
        tasks.removeAll { $0.id == id }
        tomorrowTasks.removeAll { $0.id == id }
        finished.removeAll { $0.id == id }
    }

    /// Deletes every picked task. Rows leave the list at once, then the list reloads.
    func dropPicked() async {
        let ids = picked
        guard !ids.isEmpty else { return }
        let titles = Dictionary(
            (tasks + tomorrowTasks + finished).map { ($0.id, $0.title) },
            uniquingKeysWith: { first, _ in first }
        )
        var gone: Set<String> = []
        for id in ids {
            do {
                try await api.postVoid("tasks/\(id)/drop")
                gone.insert(id)
                MacRecent.add(taskId: id, title: titles[id] ?? "Task", action: "Deleted", horizon: nil, reopen: true)
            } catch {}
        }
        withAnimation(.easeOut(duration: 0.25)) {
            tasks.removeAll { gone.contains($0.id) }
            tomorrowTasks.removeAll { gone.contains($0.id) }
            finished.removeAll { gone.contains($0.id) }
            picked.subtract(gone)
        }
        if picked.isEmpty {
            picking = false
        } else {
            self.error = "Couldn't delete \(picked.count) of them. Try again."
        }
        await reload()
    }

    func reopen(_ id: String) async {
        do {
            try await api.postVoid("tasks/\(id)/reopen")
            await reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func refreshGlance() async {
        let today: TodayPayload
        if list == .today, search.isEmpty {
            today = TodayPayload(tasks: tasks, occurrences: occurrences)
        } else if let fresh: TodayPayload = try? await api.get(zoned("tasks?view=today")) {
            today = fresh
        } else {
            return
        }
        let openTitles = today.tasks.filter { $0.status != "completed" }.map(\.title)
            + today.occurrences.filter { $0.status == "pending" }.compactMap { $0.task?.title }
        let finished = today.tasks.filter { $0.status == "completed" }.count
            + today.occurrences.filter { $0.status == "completed" }.count
        openCount = openTitles.count
        GlanceStore.publish(titles: openTitles, finished: finished)
        await MacAlerts.sync(api: api, zone: user?.timezone, todayCount: openTitles.count, todayFirst: openTitles.first)
    }

    func reveal(_ id: String) async {
        guard let task: MacTask = try? await api.get("tasks/\(id)") else { return }
        incoming = task
    }

    func toggle(_ task: MacTask) async {
        guard !task.id.hasPrefix("local-") else { return }
        let done = task.status == "completed"
        let path = done ? "tasks/\(task.id)/undo" : "tasks/\(task.id)/complete"
        // Show the change now; the reload after the save confirms it (or puts it back).
        withAnimation(.easeOut(duration: 0.15)) {
            if let i = tasks.firstIndex(where: { $0.id == task.id }) { tasks[i].status = done ? "active" : "completed" }
            if let i = tomorrowTasks.firstIndex(where: { $0.id == task.id }) { tomorrowTasks[i].status = done ? "active" : "completed" }
        }
        await post(path)
    }

    func toggle(_ item: MacOccurrence) async {
        let done = item.status == "completed"
        let action = done ? "undo" : "complete"
        withAnimation(.easeOut(duration: 0.15)) {
            if let i = occurrences.firstIndex(where: { $0.id == item.id }) { occurrences[i].status = done ? "pending" : "completed" }
            if let i = tomorrowOccurrences.firstIndex(where: { $0.id == item.id }) { tomorrowOccurrences[i].status = done ? "pending" : "completed" }
        }
        await post("tasks/\(item.taskId)/occurrences/\(item.id)/\(action)")
    }

    func capture(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let spot = bucketSpot
        let bucketId = (spot.isEmpty || spot == "__archive") ? nil : spot
        let ids = stageAdds(trimmed, bucketId: bucketId)
        struct Body: Encodable { let text: String; let addToToday: Bool; let bucketId: String? }
        do {
            let created: [MacCaptured] = try await api.post("tasks/quick-capture", body: Body(text: trimmed, addToToday: true, bucketId: bucketId))
            commitAdds(ids, server: created)
            noteLanding(created.map { $0.horizon ?? "later" })
            error = nil
            await reload()
        } catch let error as MacAPIError where error.isOffline {
            // No connection: keep the row, save it, send it when we are back online.
            outbox.append(MacDisk.QueuedCapture(ids: ids, text: trimmed, bucketId: bucketId))
            MacDisk.saveOutbox(outbox)
            self.error = nil
        } catch {
            dropAdds(ids)
            self.error = error.localizedDescription
        }
    }

    /// Adds that could not reach the server. They stay on screen and on disk until sent.
    private var outbox: [MacDisk.QueuedCapture] = MacDisk.loadOutbox()
    private var flushing = false

    /// Put saved offline adds back on screen after a relaunch.
    private func restoreOutbox() {
        for item in outbox where !localAdds.contains(where: { item.ids.contains($0.id) }) {
            _ = stageAdds(item.text, bucketId: item.bucketId, ids: item.ids)
        }
    }

    /// Different account or signed out: queued adds must not go to someone else.
    private func resetOutbox() {
        dropAdds(outbox.flatMap(\.ids))
        outbox = []
        MacDisk.saveOutbox([])
    }

    /// Send queued adds in order. Stops at the first connection failure.
    /// A server refusal drops that add so it cannot block the rest.
    private func flushOutbox() async {
        guard !flushing, !outbox.isEmpty, user != nil else { return }
        flushing = true
        defer { flushing = false }
        struct Body: Encodable { let text: String; let addToToday: Bool; let bucketId: String? }
        var sent = false
        while let item = outbox.first {
            do {
                let created: [MacCaptured] = try await api.post("tasks/quick-capture", body: Body(text: item.text, addToToday: true, bucketId: item.bucketId))
                commitAdds(item.ids, server: created)
                sent = true
            } catch let error as MacAPIError where error.status.map({ $0 >= 500 }) ?? true {
                // Offline, timed out, or a server error: keep it and try again later.
                break
            } catch {
                dropAdds(item.ids)
            }
            outbox.removeFirst()
            MacDisk.saveOutbox(outbox)
        }
        if sent { await reload() }
    }

    private func stageAdds(_ text: String, bucketId: String? = nil, ids reuse: [String]? = nil) -> [String] {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let titles = lines.isEmpty ? [text] : lines
        let now = ISO.string(Date())
        var ids: [String] = []
        var made: [MacLocalAdd] = []
        for (index, title) in titles.enumerated() {
            let id = reuse?.indices.contains(index) == true ? reuse![index] : "local-\(UUID().uuidString)"
            ids.append(id)
            var task = MacTask(id: id, title: title, status: "active")
            task.bucketId = bucketId
            task.attentionDate = now
            task.createdAt = now
            task.importance = "medium"
            made.append(MacLocalAdd(id: id, serverId: nil, task: task))
        }
        localAdds.insert(contentsOf: made, at: 0)
        return ids
    }

    private func commitAdds(_ ids: [String], server: [MacCaptured]) {
        // A repeating task shows up as its dated rows after the reload, not as a one-off row.
        if ids.count == server.count, server.contains(where: { $0.recurrenceRuleId != nil }) {
            let repeating = zip(ids, server).filter { $0.1.recurrenceRuleId != nil }.map { $0.0 }
            localAdds.removeAll { repeating.contains($0.id) }
            let rest = zip(ids, server).filter { $0.1.recurrenceRuleId == nil }
            return commitAdds(rest.map { $0.0 }, server: rest.map { $0.1 })
        }
        let tasks = server.filter { $0.recurrenceRuleId == nil }.map(\.task)
        if ids.count == tasks.count {
            for (id, item) in zip(ids, tasks) {
                guard let index = localAdds.firstIndex(where: { $0.id == id }) else { continue }
                localAdds[index].task = painted(item, id: id)
                localAdds[index].serverId = item.id
            }
            return
        }
        localAdds.removeAll { ids.contains($0.id) }
        for item in tasks.reversed() {
            let id = "local-\(UUID().uuidString)"
            localAdds.insert(MacLocalAdd(id: id, serverId: item.id, task: painted(item, id: id)), at: 0)
        }
    }

    private func dropAdds(_ ids: [String]) {
        localAdds.removeAll { ids.contains($0.id) }
    }

    private func painted(_ item: MacTask, id: String) -> MacTask {
        var copy = MacTask(id: id, title: item.title, status: item.status)
        copy.notes = item.notes
        copy.bucketId = item.bucketId
        copy.bucket = item.bucket
        copy.attentionDate = item.attentionDate
        copy.hardDeadline = item.hardDeadline
        copy.estimateMinutes = item.estimateMinutes
        copy.importance = item.importance
        copy.effort = item.effort
        copy.waitingOn = item.waitingOn
        copy.completedAt = item.completedAt
        copy.createdAt = item.createdAt
        return copy
    }

    func stacks() -> [(Horizon, [MacTask])] {
        Horizon.allCases.compactMap { horizon in
            let rows = tasks.filter { place($0) == horizon }
            return rows.isEmpty ? nil : (horizon, rows)
        }
    }

    private func post(_ path: String) async {
        do {
            try await api.postVoid(path)
            error = nil
            await reload()
        } catch {
            self.error = error.localizedDescription
            await reload()
        }
    }

    /// Same windows as the phone. Before today is Past. No date, or past Upcoming, is Later.
    private func place(_ task: MacTask) -> Horizon {
        if let wait = task.waitingOn, !wait.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .waiting }
        let raw = task.attentionDate ?? task.hardDeadline
        guard let raw, let instant = ISO.date(raw) else { return .later }
        let cal = Calendar.current
        let day = cal.startOfDay(for: instant)
        let today = cal.startOfDay(for: Date())
        if day < today, let rule = task.recurrenceRule, let next = MacRepeatPhrase.nextDate(rule, from: today) {
            return bucket(next, today: today, cal: cal)
        }
        return bucket(day, today: today, cal: cal)
    }

    private func bucket(_ day: Date, today: Date, cal: Calendar) -> Horizon {
        if day < today { return .past }
        if day == today { return .today }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: today), day == tomorrow { return .tomorrow }
        guard let upcomingStart = cal.date(byAdding: .day, value: 2, to: today) else { return .later }
        let weekday = cal.component(.weekday, from: today)
        let thisWeekStart = cal.date(byAdding: .day, value: -(weekday - 1), to: today) ?? today
        let upcomingEnd = cal.date(byAdding: .day, value: 13, to: thisWeekStart) ?? upcomingStart
        let end = cal.startOfDay(for: upcomingEnd)
        if day >= upcomingStart && day <= max(upcomingStart, end) { return .nextWeek }
        return .later
    }

    private func noteLanding(_ horizons: [String]) {
        let labels = ["today": "Today", "tomorrow": "Tomorrow", "nextWeek": "Upcoming", "later": "Later"]
        let names = Array(Set(horizons.map { labels[$0] ?? "Later" }))
        let keys = Array(Set(horizons))
        let line: String
        let place: String?
        if horizons.count == 1 {
            line = names[0] == "Today" || names[0] == "Tomorrow" ? "On \(names[0])." : "In \(names[0])."
            place = keys[0]
        } else if names.count == 1 {
            let whereTo = names[0] == "Today" || names[0] == "Tomorrow" ? "on \(names[0])" : "in \(names[0])"
            line = horizons.count == 2 ? "Both \(whereTo)." : "\(horizons.count) \(whereTo)."
            place = keys[0]
        } else {
            line = "Each one found its day."
            place = nil
        }
        landedLine = line
        landedPlace = place
        landedFade?.cancel()
        landedFade = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            landedLine = nil
            landedPlace = nil
        }
    }
}

enum ISO {
    static func date(_ raw: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = withFraction.date(from: raw) { return parsed }
        return ISO8601DateFormatter().date(from: raw)
    }

    static func string(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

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

struct MacLocalAdd: Identifiable {
    let id: String
    var serverId: String?
    var task: MacTask
}

struct MacCaptured: Decodable {
    let id: String
    let title: String
    let notes: String?
    let status: String
    let bucketId: String?
    let attentionDate: String?
    let hardDeadline: String?
    let estimateMinutes: Int?
    let importance: String?
    let effort: String?
    let waitingOn: String?
    let completedAt: String?
    let createdAt: String?
    let horizon: String?
    let recurrenceRuleId: String?

    var task: MacTask {
        var row = MacTask(id: id, title: title, status: status)
        row.notes = notes
        row.bucketId = bucketId
        row.attentionDate = attentionDate
        row.hardDeadline = hardDeadline
        row.estimateMinutes = estimateMinutes
        row.importance = importance
        row.effort = effort
        row.waitingOn = waitingOn
        row.completedAt = completedAt
        row.createdAt = createdAt
        row.recurrenceRuleId = recurrenceRuleId
        return row
    }
}

struct MacRecentMove: Codable, Identifiable {
    let id: UUID
    let taskId: String
    let title: String
    let action: String
    let horizon: String?
    let reopen: Bool
    let at: Date
}

enum MacRecent {
    private static let key = "taskr.mac.recent"

    static func all() -> [MacRecentMove] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let rows = try? JSONDecoder().decode([MacRecentMove].self, from: data) else { return [] }
        return rows
    }

    static func add(taskId: String, title: String, action: String, horizon: String?, reopen: Bool) {
        var rows = all()
        rows.insert(MacRecentMove(id: UUID(), taskId: taskId, title: title, action: action, horizon: horizon, reopen: reopen, at: Date()), at: 0)
        if rows.count > 20 { rows = Array(rows.prefix(20)) }
        guard let data = try? JSONEncoder().encode(rows) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func remove(_ id: UUID) {
        let rows = all().filter { $0.id != id }
        guard let data = try? JSONEncoder().encode(rows) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
