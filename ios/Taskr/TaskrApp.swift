import GoogleSignIn
import SwiftUI
import UserNotifications

@main
struct TaskrApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    private let wired: Bool = {
        TaskActivity.wire()
        MorningNudge.register()
        return true
    }()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environment(\.palette, model.screenPalette)
                .tint(model.screenPalette.accent)
                .task { await model.restore() }
                .onOpenURL { url in
                    if GIDSignIn.sharedInstance.handle(url) { return }
                    model.open(url)
                }
                .onAppear {
                    GoogleAuth.configure()
                    TalkLaunch.model = model
                    TalkLaunch.consume()
                    MorningNudge.install { action, id in
                        if action == UNNotificationDismissActionIdentifier { return }
                        if action == "snoozed" {
                            Task {
                                model.boardRevision += 1
                                await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone, timeFormat: model.timeFormat)
                            }
                            return
                        }
                        if action == DueAlerts.completeAction, let id, !id.isEmpty {
                            Task { await refreshAfterComplete(id) }
                            return
                        }
                        if action == "talk" {
                            model.link = .talk
                        } else if action == "start", let id, !id.isEmpty {
                            model.link = .task(id)
                            let hex = model.accentHex
                            Task { await TaskActivity.begin(taskId: id, accentHex: hex) }
                        } else if let id, !id.isEmpty {
                            model.link = .task(id)
                        } else {
                            model.link = .today
                        }
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active, model.user != nil else { return }
                    TalkLaunch.consume()
                    Task { await wake() }
                }
                .onChange(of: model.user?.id) { _, id in
                    guard id != nil else { return }
                    TalkLaunch.consume()
                    Task { await wake() }
                }
                .onReceive(NotificationCenter.default.publisher(for: TalkLaunch.notification)) { _ in
                    TalkLaunch.consume()
                }
        }
    }

    private func wake() async {
        MorningNudge.markOpened()
        if MorningNudge.enabled || DueAlerts.enabled { _ = await MorningNudge.requestPermission() }
        await TodayGlance.refresh(api: model.api, accentHex: model.accentHex)
        await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone, timeFormat: model.timeFormat)
    }

    /// The lock-screen action already saved the complete. This only updates the open board.
    private func refreshAfterComplete(_ id: String) async {
        await LiveTaskControls.end(taskId: id)
        model.boardRevision += 1
        await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone, timeFormat: model.timeFormat)
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            if model.booting {
                ProgressView()
            } else if model.user == nil {
                LoginView()
            } else {
                MainShell()
            }
        }
        .foregroundStyle(palette.ink)
    }
}
