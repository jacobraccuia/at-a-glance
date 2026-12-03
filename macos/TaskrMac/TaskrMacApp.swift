import AppKit
import ServiceManagement
import SwiftUI

enum Dockless {
    static var show: () -> Void = {}
    static var settings: () -> Void = {}
    static var logout: () -> Void = {}
    static var didOpen = false
    /// Menu-bar Quit is the only way out. Cmd-Q closes the window.
    static var reallyQuit = false
}

/// Dock icon is off by default (menu bar only). Turn it on in Settings when you want the Dock.
enum DockIcon {
    static let key = "taskr.mac.dockIcon"

    static var on: Bool {
        get {
            if UserDefaults.standard.object(forKey: key) == nil { return false }
            return UserDefaults.standard.bool(forKey: key)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            apply()
        }
    }

    static func apply() {
        NSApp.setActivationPolicy(on ? .regular : .accessory)
        if on {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

enum FloatWindow {
    static let key = "taskr.mac.float"
    static let frameKey = "taskr.mac.window"
    /// Windows still receiving SwiftUI's default size. Don't save that over the user's frame.
    private static var placed = Set<ObjectIdentifier>()
    private static var settling = Set<ObjectIdentifier>()
    private static var applying = false

    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static func apply() {
        for window in NSApp.windows where window.title == "Taskr" {
            window.level = on ? .floating : .normal
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isRestorable = false
            place(window)
        }
    }

    static func remember(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        guard !applying, window.title == "Taskr", !settling.contains(id) else { return }
        let frame = window.frame
        guard frame.width >= 360, frame.height >= 400 else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: frameKey)
    }

    /// Each Show Taskr builds a new window at the default size. Put the saved frame back after that.
    private static func place(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        guard !placed.contains(id) else { return }
        placed.insert(id)
        settling.insert(id)
        putBack(window)
        DispatchQueue.main.async {
            putBack(window)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                putBack(window)
                settling.remove(id)
            }
        }
    }

    private static func putBack(_ window: NSWindow) {
        let frame = onScreen(savedFrame() ?? defaultFrame())
        guard abs(window.frame.width - frame.width) > 1 || abs(window.frame.height - frame.height) > 1
            || abs(window.frame.origin.x - frame.origin.x) > 1
            || abs(window.frame.origin.y - frame.origin.y) > 1 else { return }
        applying = true
        window.setFrame(frame, display: true)
        applying = false
    }

    private static func savedFrame() -> NSRect? {
        guard let raw = UserDefaults.standard.string(forKey: frameKey) else { return nil }
        let saved = NSRectFromString(raw)
        guard saved.width >= 360, saved.height >= 400 else { return nil }
        return saved
    }

    /// Right side of the screen, fully visible. The old 1080×760 frame hung off the edge.
    private static func defaultFrame() -> NSRect {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: 640, height: 680)
        return NSRect(
            x: visible.maxX - size.width - 12,
            y: visible.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private static func onScreen(_ frame: NSRect) -> NSRect {
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(frame) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return frame }
        var next = frame
        next.size.width = min(max(next.width, 360), visible.width)
        next.size.height = min(max(next.height, 400), visible.height)
        if next.maxX > visible.maxX { next.origin.x = visible.maxX - next.width }
        if next.minX < visible.minX { next.origin.x = visible.minX }
        if next.maxY > visible.maxY { next.origin.y = visible.maxY - next.height }
        if next.minY < visible.minY { next.origin.y = visible.minY }
        return next
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Dockless.reallyQuit { return .terminateNow }
        if Self.commandQ {
            NSApp.keyWindow?.close()
            return .terminateCancel
        }
        return .terminateNow
    }

    /// True when this quit came from Cmd-Q, not logout or the menu-bar Quit item.
    private static var commandQ: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option)
        return command && event.charactersIgnoringModifiers?.lowercased() == "q"
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where GoogleAuth.handle(url) { return }
        Dockless.show()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        DockIcon.apply()
        MenuBarIcon.shared.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MacUpdates.shared.start()
    }
}

/// Small checklist in the menu bar. SwiftUI's menu-bar item was disappearing once the app left the Dock.
final class MenuBarIcon: NSObject, NSMenuDelegate {
    static let shared = MenuBarIcon()
    private var item: NSStatusItem?
    private var loggedIn = false
    private var showingMenu = false

    func install() {
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        }
        guard let button = item?.button else { return }
        let image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "Taskr")
        image?.isTemplate = true
        image?.size = NSSize(width: 16, height: 16)
        button.image = image
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item?.menu = nil
    }

    @objc private func clicked() {
        if showingMenu { return }
        let event = NSApp.currentEvent
        let right = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if right {
            showMenu()
        } else {
            Dockless.show()
        }
    }

    private func showMenu() {
        guard let button = item?.button else { return }
        let menu = NSMenu()
        menu.delegate = self
        showingMenu = true
        item?.menu = menu
        button.performClick(nil)
        item?.menu = nil
        showingMenu = false
    }

    func setCount(_ count: Int?) {
        item?.button?.title = count.map { " \($0)" } ?? ""
    }

    func setLoggedIn(_ on: Bool) {
        loggedIn = on
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(menu, "Show Taskr", #selector(showWindow), "")
        add(menu, "Settings…", #selector(openSettings), ",")
        add(menu, "Check for Updates…", #selector(checkUpdates), "")
        menu.addItem(.separator())
        let float = add(menu, "Keep above other windows", #selector(toggleFloat), "")
        float.state = FloatWindow.on ? .on : .off
        let dock = add(menu, "Show in Dock", #selector(toggleDock), "")
        dock.state = DockIcon.on ? .on : .off
        if loggedIn {
            menu.addItem(.separator())
            add(menu, "Log out", #selector(logOut), "")
        }
        menu.addItem(.separator())
        add(menu, "Quit Taskr", #selector(quit), "q")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func showWindow() { Dockless.show() }
    @objc private func checkUpdates() { MacUpdates.shared.check() }
    @objc private func openSettings() {
        // Status menu is still closing. Opening in this call gets dropped.
        DispatchQueue.main.async { Dockless.settings() }
    }
    @objc private func toggleFloat() {
        FloatWindow.on.toggle()
        FloatWindow.apply()
    }
    @objc private func toggleDock() {
        DockIcon.on.toggle()
        if DockIcon.on { Dockless.show() }
    }
    @objc private func logOut() { Dockless.logout() }
    @objc private func quit() {
        Dockless.reallyQuit = true
        NSApp.terminate(nil)
    }
}

@main
struct TaskrMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var model = MacModel()

    var body: some Scene {
        Window("Taskr", id: "main") {
            Sideboard()
                .environmentObject(model)
                .frame(minWidth: 360, minHeight: 520)
                .onAppear {
                    Dockless.show = present
                    Dockless.settings = presentSettings
                    Dockless.logout = { Task { await model.logout() } }
                    MenuBarIcon.shared.setCount(model.openCount)
                    MenuBarIcon.shared.setLoggedIn(model.user != nil)
                    if !Dockless.didOpen {
                        Dockless.didOpen = true
                        GoogleAuth.configure()
                        MacAlerts.install { notice in
                            switch notice {
                            case .open(let id):
                                present()
                                Task { await model.reveal(id) }
                            case .talk:
                                present()
                                model.talkOpen = true
                            case .changed:
                                Task { await model.reload() }
                            }
                        }
                        present()
                    }
                }
                .onOpenURL { url in
                    guard url.scheme == "taskr", url.host == "task" else { return }
                    let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    guard !id.isEmpty else { return }
                    present()
                    Task { await model.reveal(id) }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                    guard let window = note.object as? NSWindow, window.title == "Taskr" else { return }
                    MacAlerts.noteOpened()
                }
                .onChange(of: model.openCount) { _, count in
                    MenuBarIcon.shared.setCount(count)
                }
                .onChange(of: model.user?.id) { _, id in
                    MenuBarIcon.shared.setLoggedIn(id != nil)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                    FloatWindow.apply()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { note in
                    guard let window = note.object as? NSWindow else { return }
                    FloatWindow.remember(window)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification)) { note in
                    guard let window = note.object as? NSWindow else { return }
                    FloatWindow.remember(window)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)) { note in
                    guard let window = note.object as? NSWindow else { return }
                    FloatWindow.remember(window)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                    guard let window = note.object as? NSWindow else { return }
                    FloatWindow.remember(window)
                }
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 640, height: 680)
        .defaultPosition(.trailing)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { presentSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .appTermination) {
                Button("Close Window") { NSApp.keyWindow?.close() }
                    .keyboardShortcut("q", modifiers: .command)
            }
        }

        Window("Settings", id: "settings") {
            MacSettingsView()
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 420, height: 260)
        .defaultPosition(.center)
    }

    private func present() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
        DispatchQueue.main.async { FloatWindow.apply() }
    }

    private func presentSettings() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "settings")
        DispatchQueue.main.async {
            NSApp.windows.first { $0.title == "Settings" }?.makeKeyAndOrderFront(nil)
        }
    }
}

private struct MacSettingsView: View {
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
    @State private var showInDock = DockIcon.on
    @State private var note: String?

    var body: some View {
        Form {
            Toggle("Open at login", isOn: $openAtLogin)
                .onChange(of: openAtLogin) { _, on in
                    setLogin(on)
                }
            if SMAppService.mainApp.status == .requiresApproval {
                Text("Allow Taskr in System Settings → General → Login Items.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle("Show in Dock", isOn: $showInDock)
                .onChange(of: showInDock) { _, on in
                    DockIcon.on = on
                    if on { Dockless.show() }
                }
            Text("Off keeps Taskr in the menu bar only. On puts the icon in the Dock.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text(versionLine)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Checks for a new version every night while Taskr is open.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Check for Updates…") { MacUpdates.shared.check() }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear { showInDock = DockIcon.on }
    }

    private var versionLine: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "2"
        return "Version \(short) (\(build))"
    }

    private func setLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            note = nil
            let status = SMAppService.mainApp.status
            openAtLogin = status == .enabled || status == .requiresApproval
        } catch {
            note = error.localizedDescription
            openAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
