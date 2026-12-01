import SwiftUI

struct Sideboard: View {
    @EnvironmentObject private var model: MacModel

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
        .background(screenColors.bg)
        .environment(\.macColors, screenColors)
        .task { await model.restore() }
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
        let base = MacColors.resolve(model.look)
        guard model.bucketSpot != "__archive",
              let hex = model.buckets.first(where: { $0.id == model.bucketSpot })?.color,
              !hex.isEmpty else { return base }
        return base.tinted(with: hex)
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
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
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
