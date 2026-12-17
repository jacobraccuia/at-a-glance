import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppModel: ObservableObject {
    let api = APIClient()
    @Published var user: UserAccount?
    @Published var booting = true
    @Published var paletteChoice: PaletteChoice {
        didSet {
            UserDefaults.standard.set(paletteChoice.rawValue, forKey: "taskr.palette")
            boardTouched(paletteChoice != oldValue)
        }
    }
    /// How the Auto sky moves. Saved on the account inside the look code.
    @Published var skyStyle: SkyStyle {
        didSet {
            UserDefaults.standard.set(skyStyle.rawValue, forKey: "taskr.skyStyle")
            boardTouched(skyStyle != oldValue && paletteChoice == .auto)
        }
    }
    /// Moves the Auto sky along. Bumped every two minutes and on wake.
    @Published var skyClock = Date()
    private var skyTimer: Timer?
    /// The local weather, as a light tint on the Auto sky.
    @Published var skyWeather: SkyWeather = WeatherWatch.current
    /// Follow the weather on the Auto sky. On by default; asks for location the first time.
    @Published var weatherSkyOn: Bool = WeatherWatch.enabled {
        didSet {
            UserDefaults.standard.set(weatherSkyOn, forKey: WeatherWatch.enabledKey)
            skyWeather = WeatherWatch.current
            if weatherSkyOn { weatherWatch.refresh(force: true) }
        }
    }
    private lazy var weatherWatch: WeatherWatch = {
        let watch = WeatherWatch()
        watch.onChange = { [weak self] kind in self?.skyWeather = kind }
        return watch
    }()
    @Published var talkOpen = false {
        didSet {
            if oldValue && !talkOpen { boardRevision += 1 }
        }
    }
    /// Bumps when Talk closes so Today/All reload what the assistant just did.
    @Published var boardRevision = 0
    /// Select mode: tapping rows picks them, and one button deletes the lot.
    @Published var picking = false
    @Published var picked: Set<String> = []
    /// Bumps when the Select bar's Delete is tapped. The board does the deleting.
    @Published var deletePickedAsk = 0
    @Published var deletingPicked = false
    @Published var talkKind: TalkKind = .live
    /// "" is All. A session filter, not remembered, so the board opens on All.
    @Published var bucketSpot = ""
    /// A quiet line in the list after an add. Not part of the add bar.
    @Published var landedLine: String?
    @Published var landedPlace: String?
    private var landedFade: Task<Void, Never>?
    /// Weekend switch. Hides the bucket named Work. Remembered.
    @Published var hideWork: Bool {
        didSet {
            UserDefaults.standard.set(hideWork, forKey: "taskr.hideWork")
            boardTouched(hideWork != oldValue)
        }
    }
    /// Leaves completed tasks out of the list. Remembered.
    @Published var hideFinished: Bool {
        didSet {
            UserDefaults.standard.set(hideFinished, forKey: "taskr.hideFinished")
            boardTouched(hideFinished != oldValue)
        }
    }
    /// Easy-win session length. 15, 30, or 45.
    @Published var winMinutes: Int {
        didSet {
            UserDefaults.standard.set(winMinutes, forKey: "taskr.winMinutes")
            boardTouched(winMinutes != oldValue)
        }
    }
    /// Which list opens. Today or Everything.
    @Published var homeView: BoardView {
        didSet {
            UserDefaults.standard.set(homeView.rawValue, forKey: "taskr.home")
            boardTouched(homeView != oldValue)
        }
    }
    /// Hex from the current bucket. Nil on All.
    @Published var bucketTintHex: String?
    /// Set by a widget tap or the morning note. The shell consumes it.
    @Published var link: AppLink?
    @Published var pendingTaskId: String?
    /// Typed tasks shown before the server answers. Cleared once a list contains the real id.
    @Published var localAdds: [LocalAdd] = []
    private var applyingBoard = false
    private var boardPush: Task<Void, Never>?

    var palette: Palette {
        Palette.resolve(paletteChoice, style: skyStyle, systemDark: Self.systemDark, now: skyClock, weather: skyWeather)
    }

    /// The device's own light or dark setting, even while the app forces one.
    static var systemDark: Bool {
        UIScreen.main.traitCollection.userInterfaceStyle == .dark
    }

    /// The look as saved on the account: auto, auto-light, auto-daynight, auto-system, night, clear, warm, dusk.
    var lookCode: String {
        paletteChoice == .auto ? LookCode.code(for: skyStyle) : paletteChoice.rawValue
    }

    func startSky() {
        skyClock = Date()
        refreshWeather()
        guard skyTimer == nil else { return }
        skyTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.skyClock = Date()
                self?.refreshWeather()
            }
        }
    }

    /// Only the Auto sky follows the weather, so only it asks for location.
    private func refreshWeather() {
        skyWeather = WeatherWatch.current
        guard paletteChoice == .auto, weatherSkyOn else { return }
        weatherWatch.refresh()
    }
    var screenPalette: Palette {
        guard let hex = bucketTintHex, !bucketSpot.isEmpty else { return palette }
        return palette.tinted(with: hex)
    }

    init() {
        let raw = UserDefaults.standard.string(forKey: "taskr.palette") ?? "auto"
        if let style = LookCode.skyStyle(raw) {
            paletteChoice = .auto
            skyStyle = style
        } else {
            paletteChoice = PaletteChoice(rawValue: raw) ?? .auto
            skyStyle = SkyStyle(rawValue: UserDefaults.standard.string(forKey: "taskr.skyStyle") ?? "") ?? .dark
        }
        hideWork = UserDefaults.standard.bool(forKey: "taskr.hideWork")
        hideFinished = UserDefaults.standard.bool(forKey: "taskr.hideFinished")
        let storedMinutes = UserDefaults.standard.object(forKey: "taskr.winMinutes") as? Int
        winMinutes = storedMinutes == 15 || storedMinutes == 45 ? storedMinutes! : 30
        homeView = UserDefaults.standard.string(forKey: "taskr.home") == "today" ? .today : .all
    }

    func restore() async {
        defer { booting = false }
        if let saved = LocalBoard.loadAccount() {
            user = saved
        }
        restoreOutbox()
        do {
            let fresh: UserAccount = try await api.get("auth/me")
            adopt(fresh)
            await syncBoard()
            await flushOutbox()
        } catch {
            if (error as? APIError)?.status == 401 {
                resetOutbox()
                LocalBoard.clear()
                user = nil
            }
        }
    }

    func login(email: String, password: String) async throws {
        let fresh: UserAccount = try await api.post("auth/login", body: ["email": email, "password": password])
        adopt(fresh)
        await syncBoard()
    }

    func loginWithGoogle(idToken: String) async throws {
        let fresh: UserAccount = try await api.post("auth/google", body: [
            "idToken": idToken,
            "timezone": TimeZone.current.identifier,
        ])
        adopt(fresh)
        await syncBoard()
    }

    func register(email: String, password: String, displayName: String) async throws {
        let zone = TimeZone.current.identifier
        let fresh: UserAccount = try await api.post("auth/register", body: [
            "email": email,
            "password": password,
            "displayName": displayName,
            "timezone": zone,
        ])
        adopt(fresh)
        await syncBoard()
    }

    func guest() async throws {
        let fresh: UserAccount = try await api.post("auth/guest", body: ["timezone": TimeZone.current.identifier])
        adopt(fresh)
        await syncBoard()
    }

    /// Keep this account on disk. A different account drops the previous list.
    private func adopt(_ account: UserAccount) {
        if LocalBoard.loadAccount()?.id != account.id {
            resetOutbox()
            LocalBoard.clearBoards()
        }
        user = account
        LocalBoard.saveAccount(account)
    }

    /// The phone's saved Look, Home, and filters move onto the account once. After that, the account wins.
    private func syncBoard() async {
        guard let user else { return }
        if user.boardSet == false {
            await pushBoard()
        } else if user.boardSet == true {
            applyBoard(user)
        }
    }

    private func applyBoard(_ account: UserAccount) {
        applyingBoard = true
        if let look = account.look {
            if let style = LookCode.skyStyle(look) {
                paletteChoice = .auto
                skyStyle = style
            } else if let choice = PaletteChoice(rawValue: look) {
                paletteChoice = choice
            }
        }
        if account.home == "today" {
            homeView = .today
        } else if account.home == "all" {
            homeView = .all
        }
        if let hideWork = account.hideWork { self.hideWork = hideWork }
        if let hideFinished = account.hideFinished { self.hideFinished = hideFinished }
        if let winMinutes = account.winMinutes, winMinutes == 15 || winMinutes == 30 || winMinutes == 45 {
            self.winMinutes = winMinutes
        }
        applyingBoard = false
    }

    private func boardTouched(_ changed: Bool) {
        guard changed, !applyingBoard, user != nil else { return }
        scheduleBoardPush()
    }

    private func scheduleBoardPush() {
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
        let minutes = winMinutes == 15 || winMinutes == 45 ? winMinutes : 30
        let body = Body(
            look: lookCode,
            home: homeView == .today ? "today" : "all",
            hideWork: hideWork,
            hideFinished: hideFinished,
            winMinutes: minutes,
            boardSet: true
        )
        guard let saved: UserAccount = try? await api.patch("auth/preferences", body: body) else { return }
        user = saved
        LocalBoard.saveAccount(saved)
    }

    /// Where the add landed. The list shows it, then lets it go.
    func noteLanding(_ horizons: [String]) {
        let labels = ["today": "Today", "tomorrow": "Tomorrow", "nextWeek": "Upcoming", "later": "Later"]
        let names = Array(Set(horizons.map { labels[$0] ?? "Later" }))
        let keys = Array(Set(horizons))
        let line: String
        let place: String?
        if horizons.count == 1 {
            line = landingPhrase(names[0])
            place = keys[0]
        } else if names.count == 1 {
            let whereTo = landingWhere(names[0])
            line = horizons.count == 2 ? "Both \(whereTo)." : "\(horizons.count) \(whereTo)."
            place = keys[0]
        } else {
            line = "Each one found its day."
            place = nil
        }
        withAnimation(.easeOut(duration: 0.25)) {
            landedLine = line
            landedPlace = place
        }
        landedFade?.cancel()
        landedFade = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.45)) {
                landedLine = nil
                landedPlace = nil
            }
        }
    }

    private func landingPhrase(_ name: String) -> String {
        name == "Today" || name == "Tomorrow" ? "On \(name)." : "In \(name)."
    }

    private func landingWhere(_ name: String) -> String {
        name == "Today" || name == "Tomorrow" ? "on \(name)" : "in \(name)"
    }

    /// One row per line, on screen now. Today until the server says otherwise.
    func stageAdds(_ text: String, bucketId: String? = nil, ids reuse: [String]? = nil) -> [String] {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let titles = lines.isEmpty ? [text] : lines
        let now = ISO8601.string(Date())
        var ids: [String] = []
        var made: [LocalAdd] = []
        for (index, title) in titles.enumerated() {
            let id = reuse?.indices.contains(index) == true ? reuse![index] : "local-\(UUID().uuidString)"
            ids.append(id)
            made.append(LocalAdd(id: id, serverId: nil, task: TaskItem(
                id: id,
                title: title,
                notes: nil,
                status: .active,
                bucketId: bucketId,
                bucket: nil,
                attentionDate: now,
                hardDeadline: nil,
                estimateMinutes: nil,
                importance: .medium,
                effort: nil,
                waitingOn: nil,
                recurrenceRuleId: nil,
                snoozedUntil: nil,
                completedAt: nil,
                createdAt: now
            )))
        }
        localAdds.insert(contentsOf: made, at: 0)
        return ids
    }

    /// Keep the same row, then let the next list drop it once the real id is present.
    func commitAdds(_ ids: [String], server: [TaskItem]) {
        // A repeating task shows up as its dated rows after the refresh, not as a one-off row.
        let repeating = Set(zip(ids, server).filter { $0.1.recurrenceRuleId != nil }.map { $0.0 })
        if !repeating.isEmpty, ids.count == server.count {
            localAdds.removeAll { repeating.contains($0.id) }
            let rest = zip(ids, server).filter { !repeating.contains($0.0) }
            return commitAdds(rest.map { $0.0 }, server: rest.map { $0.1 })
        }
        if ids.count == server.count {
            for (id, item) in zip(ids, server) {
                guard let index = localAdds.firstIndex(where: { $0.id == id }) else { continue }
                localAdds[index].task = copyTask(item, id: id)
                localAdds[index].serverId = item.id
            }
            return
        }
        localAdds.removeAll { ids.contains($0.id) }
        for item in server.reversed() where item.recurrenceRuleId == nil {
            let id = "local-\(UUID().uuidString)"
            localAdds.insert(LocalAdd(id: id, serverId: item.id, task: copyTask(item, id: id)), at: 0)
        }
    }

    func dropAdds(_ ids: [String]) {
        localAdds.removeAll { ids.contains($0.id) }
    }

    /// Adds that could not reach the server. They stay on screen and on disk until sent.
    private var outbox: [LocalBoard.QueuedCapture] = LocalBoard.loadOutbox()
    private var flushing = false

    var hasQueuedAdds: Bool { !outbox.isEmpty }

    /// Different account or signed out: queued adds must not go to someone else.
    private func resetOutbox() {
        dropAdds(outbox.flatMap(\.ids))
        outbox = []
        LocalBoard.saveOutbox([])
    }

    /// Put saved offline adds back on screen after a relaunch.
    func restoreOutbox() {
        for item in outbox where !localAdds.contains(where: { item.ids.contains($0.id) }) {
            _ = stageAdds(item.text, bucketId: item.bucketId, ids: item.ids)
        }
    }

    func enqueue(_ ids: [String], text: String, bucketId: String?) {
        outbox.append(LocalBoard.QueuedCapture(ids: ids, text: text, bucketId: bucketId))
        LocalBoard.saveOutbox(outbox)
    }

    /// Send queued adds in order. Stops at the first connection failure.
    /// A server refusal drops that add so it cannot block the rest.
    func flushOutbox() async {
        guard !flushing, !outbox.isEmpty, user != nil else { return }
        flushing = true
        defer { flushing = false }
        struct Body: Encodable { let text: String; let addToToday: Bool; let bucketId: String? }
        var sent = false
        while let item = outbox.first {
            do {
                let created: [CapturedTask] = try await api.post("tasks/quick-capture", body: Body(text: item.text, addToToday: true, bucketId: item.bucketId))
                commitAdds(item.ids, server: created.map(\.task))
                sent = true
            } catch let error as APIError where error.status.map({ $0 >= 500 }) ?? true {
                // Offline, timed out, or a server error: keep it and try again later.
                break
            } catch {
                dropAdds(item.ids)
            }
            outbox.removeFirst()
            LocalBoard.saveOutbox(outbox)
        }
        if sent { NotificationCenter.default.post(name: .taskrTasksChanged, object: nil) }
    }

    func sweepAdds(_ seen: Set<String>) {
        guard !seen.isEmpty else { return }
        localAdds.removeAll { add in
            if let sid = add.serverId, seen.contains(sid) { return true }
            return seen.contains(add.id)
        }
    }

    private func copyTask(_ item: TaskItem, id: String) -> TaskItem {
        TaskItem(
            id: id,
            title: item.title,
            notes: item.notes,
            status: item.status,
            bucketId: item.bucketId,
            bucket: item.bucket,
            attentionDate: item.attentionDate,
            hardDeadline: item.hardDeadline,
            estimateMinutes: item.estimateMinutes,
            importance: item.importance,
            effort: item.effort,
            waitingOn: item.waitingOn,
            recurrenceRuleId: item.recurrenceRuleId,
            snoozedUntil: item.snoozedUntil,
            completedAt: item.completedAt,
            createdAt: item.createdAt
        )
    }

    func logout() async {
        try? await api.discard("auth/logout")
        HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        SessionShare.clear()
        resetOutbox()
        LocalBoard.clear()
        await DueAlerts.clear()
        user = nil
        talkOpen = false
    }

    func open(_ url: URL) {
        guard url.scheme == "taskr" else { return }
        switch url.host {
        case "talk":
            link = .talk
        case "task":
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            link = id.isEmpty ? .today : .task(id)
        default:
            link = .today
        }
    }

    var accentHex: String {
        let palette = screenPalette.accent
        let ui = UIColor(palette)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: nil)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

struct LocalAdd: Identifiable {
    let id: String
    var serverId: String?
    var task: TaskItem
}

enum TalkKind {
    case live, quick
}

enum AppLink: Equatable {
    case today
    case talk
    case task(String)
}
