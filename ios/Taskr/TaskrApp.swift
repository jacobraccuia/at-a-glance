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
            if palette.isDark && palette.stars > 0 {
                Canvas { context, size in
                    // Few, varied stars in the upper sky. The bright ones get a faint halo
                    // so they read as stars, not specks of dust.
                    let stars: [(x: CGFloat, y: CGFloat, r: CGFloat, a: Double)] = [
                        (0.12, 0.07, 1.3, 0.75), (0.81, 0.05, 1.0, 0.55), (0.64, 0.13, 1.6, 0.85),
                        (0.34, 0.035, 0.9, 0.45), (0.92, 0.19, 0.8, 0.4), (0.05, 0.22, 0.9, 0.45),
                        (0.47, 0.27, 0.7, 0.35), (0.24, 0.16, 0.7, 0.35), (0.73, 0.31, 0.8, 0.3),
                    ]
                    for star in stars {
                        let c = CGPoint(x: star.x * size.width, y: star.y * size.height)
                        if star.r >= 1.3 {
                            let halo = star.r * 5
                            context.fill(
                                Path(ellipseIn: CGRect(x: c.x - halo, y: c.y - halo, width: halo * 2, height: halo * 2)),
                                with: .radialGradient(
                                    Gradient(colors: [.white.opacity(star.a * 0.22), .clear]),
                                    center: c, startRadius: 0, endRadius: halo
                                )
                            )
                        }
                        let rect = CGRect(x: c.x - star.r, y: c.y - star.r, width: star.r * 2, height: star.r * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(star.a)))
                    }
                }
                .opacity(palette.stars)
                .allowsHitTesting(false)
            }
        }
    }
}
