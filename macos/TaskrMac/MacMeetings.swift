import SwiftUI

struct MacIntegrationConnection: Decodable, Identifiable {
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

struct MacCreatedConnection: Decodable {
    let id: String
    let webhookUrl: String
    let webhookHeader: String
    let webhookSecret: String
}

struct MacReviewCandidate: Decodable, Identifiable {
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

struct MacMeetings: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @State private var connection: MacIntegrationConnection?
    @State private var candidates: [MacReviewCandidate] = []
    @State private var secretOnce: String?
    @State private var webhookUrl: String?
    @State private var apiKey = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Krisp").font(.headline)
            if let connection {
                Text("Mode \(connection.mode). Health \(connection.health).")
                    .foregroundStyle(palette.muted)
                if let webhookUrl {
                    Text(webhookUrl).font(.caption).textSelection(.enabled)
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
                HStack {
                    Button("Save API key") { Task { await saveKey() } }
                        .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Enable processing") { Task { await enableProcessing() } }
                    Button("Shadow") { Task { await shadowMode() } }
                    Button(connection.paused ? "Resume" : "Pause") { Task { await togglePause() } }
                }
            } else {
                Button("Connect Krisp") { Task { await connect() } }
            }

            Text("Review").font(.headline)
            if candidates.isEmpty {
                Text("No candidates yet.").foregroundStyle(palette.muted)
            }
            ForEach(candidates) { candidate in
                VStack(alignment: .leading, spacing: 6) {
                    Text(candidate.publishedPreview.title).font(.headline)
                    Text("\(candidate.group) · \(candidate.publicationOutcome)")
                        .font(.caption)
                        .foregroundStyle(palette.muted)
                    if let quote = candidate.evidence?.quote {
                        Text(quote).font(.caption).foregroundStyle(palette.muted)
                    }
                    HStack {
                        Button("Publish") { Task { await decide(candidate.id, "publish") } }
                        Button("Keep") { Task { await decide(candidate.id, "keep_restricted") } }
                        Button("Dismiss") { Task { await decide(candidate.id, "dismiss") } }
                    }
                }
                .padding(8)
                .background(palette.surface)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.caption)
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            let rows: [MacIntegrationConnection] = try await model.api.get("integrations")
            connection = rows.first { $0.provider == "krisp" }
            webhookUrl = connection?.webhookUrl
            candidates = try await model.api.get("integrations/candidates")
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func connect() async {
        do {
            let created: MacCreatedConnection = try await model.api.post("integrations/krisp", body: EmptyMacJSON())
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
            let _: OkMacJSON = try await model.api.post(
                "integrations/\(connection.id)/api-key",
                body: ApiKeyMacBody(apiKey: apiKey)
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
            let _: MacIntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: ProcessingMacBody(processingEnabled: true)
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func shadowMode() async {
        guard let connection else { return }
        do {
            let _: MacIntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: ModeMacBody(mode: "shadow")
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func togglePause() async {
        guard let connection else { return }
        do {
            let _: MacIntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: PauseMacBody(paused: !connection.paused)
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func decide(_ id: String, _ action: String) async {
        do {
            try await model.api.postVoid(
                "integrations/candidates/\(id)/decide",
                body: DecideMacBody(action: action)
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct EmptyMacJSON: Encodable {}
private struct OkMacJSON: Decodable { let ok: Bool? }
private struct ApiKeyMacBody: Encodable { let apiKey: String }
private struct ProcessingMacBody: Encodable { let processingEnabled: Bool }
private struct ModeMacBody: Encodable { let mode: String }
private struct PauseMacBody: Encodable { let paused: Bool }
private struct DecideMacBody: Encodable { let action: String }
