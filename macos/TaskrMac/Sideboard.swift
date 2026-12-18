import SwiftUI
import AppKit

struct Sideboard: View {
    @EnvironmentObject private var model: MacModel
    /// Moves the Auto sky along a little every two minutes.
    @State private var skyClock = Date()
    /// The local weather, as a light tint on the Auto sky.
    @State private var skyWeather = WeatherWatch.current
    @State private var weatherWatch = WeatherWatch()
    @AppStorage(WeatherWatch.enabledKey) private var weatherSkyOn = true

    var body: some View {
        VStack(spacing: 0) {
            if model.booting {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.user == nil {
                LoginPane()
            } else {
                MacBoard()
            }
        }
        .background { MacSky(palette: screenColors) }
        .environment(\.macColors, screenColors)
        .preferredColorScheme(screenColors.isDark ? .dark : .light)
        .animation(.easeInOut(duration: 2), value: skyClock)
        .task { await model.restore() }
        .task {
            weatherWatch.onChange = { kind in skyWeather = kind }
            refreshWeather()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                skyClock = Date()
                refreshWeather()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            skyClock = Date()
            refreshWeather()
        }
        .onChange(of: weatherSkyOn) { _, on in
            skyWeather = WeatherWatch.current
            if on { weatherWatch.refresh(force: true) }
        }
        .onChange(of: model.look) { _, _ in refreshWeather() }
        .task(id: model.user?.id) {
            guard model.user != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { return }
                await model.reload()
            }
        }
    }

    /// Only the Auto sky follows the weather, so only it asks for location.
    private func refreshWeather() {
        skyWeather = WeatherWatch.current
        guard LookCode.skyStyle(model.look) != nil, weatherSkyOn else { return }
        weatherWatch.refresh()
    }

    private var screenColors: MacColors {
        let systemDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let base = MacColors.resolve(model.look, systemDark: systemDark, now: skyClock, weather: skyWeather)
        guard model.bucketSpot != "__archive",
              let hex = model.buckets.first(where: { $0.id == model.bucketSpot })?.color,
              !hex.isEmpty else { return base }
        return base.tinted(with: hex)
    }
}

/// The sky behind the window: a soft gradient, with a few quiet stars when it is dark.
struct MacSky: View {
    let palette: MacColors

    var body: some View {
        ZStack {
            LinearGradient(colors: [palette.bgTop ?? palette.bg, palette.bg], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.6))
            RadialGradient(colors: [palette.accent.opacity(0.12), .clear], center: .top, startRadius: 0, endRadius: 360)
            if palette.isDark && palette.stars > 0 {
                Canvas { context, size in
                    // Few, varied stars in the upper sky. The bright ones get a faint halo
                    // so they read as stars, not specks of dust.
                    let stars: [(x: CGFloat, y: CGFloat, r: CGFloat, a: Double)] = [
                        (0.12, 0.07, 1.2, 0.75), (0.81, 0.05, 0.9, 0.55), (0.64, 0.13, 1.5, 0.85),
                        (0.34, 0.035, 0.8, 0.45), (0.92, 0.19, 0.7, 0.4), (0.05, 0.22, 0.8, 0.45),
                        (0.47, 0.27, 0.6, 0.35), (0.24, 0.16, 0.6, 0.35), (0.73, 0.31, 0.7, 0.3),
                    ]
                    for star in stars {
                        let c = CGPoint(x: star.x * size.width, y: star.y * size.height)
                        if star.r >= 1.2 {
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
        .ignoresSafeArea()
    }
}

private struct LoginPane: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @State private var mode = "login"
    @State private var email = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Taskr")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(palette.ink)
                Text("Same account as the phone.")
                    .foregroundStyle(palette.muted)
                if mode == "register" {
                    TextField("Name", text: $displayName)
                        .textFieldStyle(.roundedBorder)
                }
                TextField("Email", text: $email)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.username)
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)
                    .onSubmit { Task { await submit() } }
                if let error {
                    Text(error).font(.caption).foregroundStyle(palette.danger)
                }
                Button(busy ? "Signing in…" : (mode == "login" ? "Log in" : "Create account")) {
                    Task { await submit() }
                }
                .buttonStyle(MacAccentButtonStyle())
                .disabled(busy || email.isEmpty || password.isEmpty)
                GoogleSignInButton(busy: busy) {
                    Task { await google() }
                }
                Text("No account yet? Google creates one.")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
                Button(mode == "login" ? "Need an account? Register" : "Have an account? Log in") {
                    mode = mode == "login" ? "register" : "login"
                    error = nil
                }
                .buttonStyle(.plain)
                .disabled(busy)
                Button("Try as guest") {
                    Task { await guest() }
                }
                .disabled(busy)
                Text("Guest is sample data. It does not touch your account.")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
                Spacer()
            }
            .padding(20)
        }
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            if mode == "login" {
                try await model.login(email: email, password: password)
            } else {
                try await model.register(email: email, password: password, displayName: displayName.isEmpty ? email : displayName)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func google() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            guard let token = try await GoogleAuth.signIn() else { return }
            try await model.loginWithGoogle(idToken: token)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func guest() async {
        busy = true
        error = nil
        defer { busy = false }
        do { try await model.guest() } catch { self.error = error.localizedDescription }
    }
}
