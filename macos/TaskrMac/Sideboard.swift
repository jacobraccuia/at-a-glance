import SwiftUI
import AppKit

struct Sideboard: View {
    @EnvironmentObject private var model: MacModel
    /// Moves the Auto sky along a little every two minutes.
    @State private var skyClock = Date()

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
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                skyClock = Date()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            skyClock = Date()
        }
        .task(id: model.user?.id) {
            guard model.user != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { return }
                await model.reload()
            }
        }
    }

    private var screenColors: MacColors {
        let systemDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let base = MacColors.resolve(model.look, systemDark: systemDark, now: skyClock)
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
            if palette.isDark {
                Canvas { context, size in
                    let stars: [(CGFloat, CGFloat, CGFloat)] = [
                        (0.12, 0.08, 1.0), (0.78, 0.05, 0.8), (0.63, 0.14, 1.1), (0.33, 0.04, 0.8),
                        (0.9, 0.2, 0.7), (0.06, 0.24, 0.7), (0.48, 0.3, 0.6),
                    ]
                    for (x, y, r) in stars {
                        let rect = CGRect(x: x * size.width, y: y * size.height, width: r * 2, height: r * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.35)))
                    }
                }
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
                    .font(.title.bold())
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
