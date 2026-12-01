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
    @Published var talkOpen = false {
        didSet {
            if oldValue && !talkOpen { boardRevision += 1 }
        }
    }
    /// Bumps when Talk closes so Today/All reload what the assistant just did.
    @Published var boardRevision = 0
    @Published var talkKind: TalkKind = .live
    /// "" is All. A session filter, not remembered, so the board opens on All.
    @Published var bucketSpot = ""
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
    private var applyingBoard = false
    private var boardPush: Task<Void, Never>?

    var palette: Palette { Palette.resolve(paletteChoice) }
    var screenPalette: Palette {
        guard let hex = bucketTintHex, !bucketSpot.isEmpty else { return palette }
        return palette.tinted(with: hex)
    }

    init() {
        let raw = UserDefaults.standard.string(forKey: "taskr.palette") ?? "auto"
        paletteChoice = PaletteChoice(rawValue: raw) ?? .auto
        hideWork = UserDefaults.standard.bool(forKey: "taskr.hideWork")
        hideFinished = UserDefaults.standard.bool(forKey: "taskr.hideFinished")
        let storedMinutes = UserDefaults.standard.object(forKey: "taskr.winMinutes") as? Int
        winMinutes = storedMinutes == 15 || storedMinutes == 45 ? storedMinutes! : 30
        homeView = UserDefaults.standard.string(forKey: "taskr.home") == "today" ? .today : .all
    }

    func restore() async {
        defer { booting = false }
        do {
            user = try await api.get("auth/me")
            await syncBoard()
        } catch {
            user = nil
        }
    }

    func login(email: String, password: String) async throws {
        user = try await api.post("auth/login", body: ["email": email, "password": password])
        await syncBoard()
    }

    func loginWithGoogle(idToken: String) async throws {
        user = try await api.post("auth/google", body: [
            "idToken": idToken,
            "timezone": TimeZone.current.identifier,
        ])
        await syncBoard()
    }

    func register(email: String, password: String, displayName: String) async throws {
        let zone = TimeZone.current.identifier
        user = try await api.post("auth/register", body: [
            "email": email,
            "password": password,
            "displayName": displayName,
            "timezone": zone,
        ])
        await syncBoard()
    }

    func guest() async throws {
        user = try await api.post("auth/guest", body: ["timezone": TimeZone.current.identifier])
        await syncBoard()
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
        if let look = account.look, let choice = PaletteChoice(rawValue: look) {
            paletteChoice = choice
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
            look: paletteChoice.rawValue,
            home: homeView == .today ? "today" : "all",
            hideWork: hideWork,
            hideFinished: hideFinished,
            winMinutes: minutes,
            boardSet: true
        )
        guard let saved: UserAccount = try? await api.patch("auth/preferences", body: body) else { return }
        user = saved
    }

    func logout() async {
        try? await api.discard("auth/logout")
        HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        SessionShare.clear()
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

enum TalkKind {
    case live, quick
}

enum AppLink: Equatable {
    case today
    case talk
    case task(String)
}
