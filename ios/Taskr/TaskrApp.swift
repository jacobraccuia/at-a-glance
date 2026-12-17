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
                .preferredColorScheme(model.screenPalette.isDark ? .dark : .light)
                .animation(.easeInOut(duration: 2), value: model.skyClock)
                .task { await model.restore() }
                .onOpenURL { url in
                    if GIDSignIn.sharedInstance.handle(url) { return }
                    model.open(url)
                }
                .onAppear {
                    GoogleAuth.configure()
                    model.startSky()
                    TalkLaunch.model = model
                    TalkLaunch.consume()
                    MorningNudge.install { action, id in
                        if action == UNNotificationDismissActionIdentifier { return }
                        if action == "snoozed" {
                            Task {
                                model.boardRevision += 1
                                await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone)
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
                    if phase == .active { model.startSky() }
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
        await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone)
    }

    /// The lock-screen action already saved the complete. This only updates the open board.
    private func refreshAfterComplete(_ id: String) async {
        await LiveTaskControls.end(taskId: id)
        model.boardRevision += 1
        await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone)
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            SkyBackdrop().ignoresSafeArea()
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

/// The sky behind every screen: a soft gradient, with a few quiet stars when it is dark.
struct SkyBackdrop: View {
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            LinearGradient(colors: [palette.bgTop, palette.bg], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.6))
            RadialGradient(colors: [palette.accent.opacity(0.12), .clear], center: .top, startRadius: 0, endRadius: 420)
            if palette.isDark {
                Canvas { context, size in
                    let stars: [(CGFloat, CGFloat, CGFloat)] = [
                        (0.12, 0.08, 1.1), (0.78, 0.05, 0.9), (0.63, 0.14, 1.2), (0.33, 0.04, 0.9),
                        (0.9, 0.2, 0.8), (0.06, 0.24, 0.8), (0.48, 0.3, 0.7),
                    ]
                    for (x, y, r) in stars {
                        let rect = CGRect(x: x * size.width, y: y * size.height, width: r * 2, height: r * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.35)))
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }
}
