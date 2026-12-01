import SwiftUI

struct IntegrationConnection: Decodable, Identifiable {
    let id: String
    let provider: String
    let mode: String
    let paused: Bool
    let health: String
    let processingEnabled: Bool
    let hasApiKey: Bool
    let webhookUrl: String?
    let legacyWriterRetired: Bool
}

struct CreatedConnection: Decodable {
    let id: String
    let webhookUrl: String
    let webhookHeader: String
    let webhookSecret: String
}

struct ReviewCandidate: Decodable, Identifiable {
    struct Preview: Decodable {
        let title: String
        let nextStep: String?
        let contact: String?
    }

    struct Evidence: Decodable {
        let quote: String?
        let reason: String?
    }

    let id: String
    let group: String
    let publicationOutcome: String
    let publishedPreview: Preview
    let evidence: Evidence?
}

struct MeetingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @State private var connection: IntegrationConnection?
    @State private var candidates: [ReviewCandidate] = []
    @State private var secretOnce: String?
    @State private var webhookUrl: String?
    @State private var apiKey = ""
    @State private var error: String?

    var body: some View {
        List {
            Section("Krisp") {
                if let connection {
                    Text("Mode \(connection.mode). Health \(connection.health).")
                        .foregroundStyle(palette.muted)
                    if let webhookUrl {
                        Text(webhookUrl)
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                    Text("Header: Authorization Bearer <secret>")
                        .font(.caption)
                        .foregroundStyle(palette.muted)
                    if let secretOnce {
                        Text("Secret (once): \(secretOnce)")
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                    SecureField("Read-only API key", text: $apiKey)
                    Button("Save API key") { Task { await saveKey() } }
                        .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Enable processing") { Task { await enableProcessing() } }
                    Button("Shadow mode") { Task { await shadowMode() } }
                    Button(connection.paused ? "Resume" : "Pause") { Task { await togglePause() } }
                    Button("Discover meetings") { Task { await discover() } }
                    Button("Disconnect", role: .destructive) { Task { await disconnect() } }
                } else {
                    Button("Connect Krisp") { Task { await connect() } }
                }
            }

            Section("Review") {
                if candidates.isEmpty {
                    Text("No candidates yet.")
                        .foregroundStyle(palette.muted)
                }
                ForEach(candidates) { candidate in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(candidate.publishedPreview.title)
                            .font(.headline)
                        Text("\(candidate.group) · \(candidate.publicationOutcome)")
                            .font(.caption)
                            .foregroundStyle(palette.muted)
                        if let quote = candidate.evidence?.quote {
                            Text(quote)
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        HStack {
                            Button("Publish") { Task { await decide(candidate.id, "publish") } }
                            Button("Keep") { Task { await decide(candidate.id, "keep_restricted") } }
                            Button("Dismiss", role: .destructive) { Task { await decide(candidate.id, "dismiss") } }
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .navigationTitle("Meetings")
        .task { await load() }
        .alert("Integrations", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private func load() async {
        do {
            let rows: [IntegrationConnection] = try await model.api.get("integrations")
            connection = rows.first { $0.provider == "krisp" }
            webhookUrl = connection?.webhookUrl
            candidates = try await model.api.get("integrations/candidates")
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func connect() async {
        do {
            let created: CreatedConnection = try await model.api.post("integrations/krisp", body: EmptyJSON())
            secretOnce = created.webhookSecret
            webhookUrl = created.webhookUrl
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func saveKey() async {
        guard let connection else { return }
        do {
            let _: OkJSON = try await model.api.post(
                "integrations/\(connection.id)/api-key",
                body: ApiKeyBody(apiKey: apiKey)
            )
            apiKey = ""
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func enableProcessing() async {
        guard let connection else { return }
        do {
            let _: IntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: ProcessingBody(processingEnabled: true)
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func shadowMode() async {
        guard let connection else { return }
        do {
            let _: IntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: ModeBody(mode: "shadow")
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func togglePause() async {
        guard let connection else { return }
        do {
            let _: IntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: PauseBody(paused: !connection.paused)
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func discover() async {
        guard let connection else { return }
        do {
            try await model.api.postVoid("integrations/\(connection.id)/discover", body: EmptyJSON())
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func disconnect() async {
        guard let connection else { return }
        do {
            try await model.api.postVoid("integrations/\(connection.id)/disconnect", body: EmptyJSON())
            self.connection = nil
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func decide(_ id: String, _ action: String) async {
        do {
            try await model.api.postVoid(
                "integrations/candidates/\(id)/decide",
                body: DecideBody(action: action)
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct EmptyJSON: Encodable {}
private struct OkJSON: Decodable { let ok: Bool? }
private struct ApiKeyBody: Encodable { let apiKey: String }
private struct ProcessingBody: Encodable { let processingEnabled: Bool }
private struct ModeBody: Encodable { let mode: String }
private struct PauseBody: Encodable { let paused: Bool }
private struct DecideBody: Encodable { let action: String }
