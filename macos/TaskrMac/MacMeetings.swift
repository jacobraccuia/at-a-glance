import SwiftUI

struct MacIntegrationConnection: Decodable, Identifiable {
    let id: String
    let provider: String
    let mode: String
    let paused: Bool
    let health: String
    let lastEventAt: String?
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

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? "(untitled)"
            nextStep = try c.decodeIfPresent(String.self, forKey: .nextStep)
            contact = try c.decodeIfPresent(String.self, forKey: .contact)
        }

        private enum CodingKeys: String, CodingKey { case title, nextStep, contact }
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

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        group = try c.decode(String.self, forKey: .group)
        publicationOutcome = try c.decode(String.self, forKey: .publicationOutcome)
        publishedPreview = try c.decode(Preview.self, forKey: .publishedPreview)
        if let e = try? c.decode(Evidence.self, forKey: .evidence) {
            evidence = e
        } else if let quote = try? c.decode(String.self, forKey: .evidence) {
            evidence = Evidence(quote: quote, reason: nil)
        } else {
            evidence = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, group, publicationOutcome, publishedPreview, evidence
    }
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
    @State private var note: String?
    @State private var savingKey = false
    @State private var starting = false

    /// Processing allowed + mode not off (may still be paused).
    private var draftingArmed: Bool {
        guard let connection else { return false }
        return connection.hasApiKey && connection.processingEnabled && connection.mode != "off"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Krisp").font(.headline)
            Text("Turn meeting follow-ups into tasks you review first.")
                .font(.caption)
                .foregroundStyle(palette.muted)

            if let connection {
                Text(statusLine(for: connection))
                    .foregroundStyle(palette.muted)

                if let secretOnce {
                    setupBlock(url: webhookUrl ?? connection.webhookUrl, secret: secretOnce)
                } else if !connection.hasApiKey, let webhookUrl {
                    setupBlock(url: webhookUrl, secret: nil)
                }

                if !connection.hasApiKey {
                    SecureField("Krisp read-only API key", text: $apiKey)
                    Button(savingKey ? "Saving…" : "Save API key") { Task { await saveKey() } }
                        .disabled(savingKey || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                HStack {
                    if !draftingArmed {
                        Button(starting ? "Starting…" : "Start drafting from Krisp") {
                            Task { await startDrafting() }
                        }
                        .disabled(starting || !connection.hasApiKey)
                    } else {
                        Button(connection.paused ? "Resume drafting" : "Pause drafting") {
                            Task { await togglePause() }
                        }
                    }
                }

                if let note {
                    Text(note).font(.caption).foregroundStyle(palette.success)
                }
            } else {
                Button("Connect Krisp") { Task { await connect() } }
            }

            Text("Follow-ups to review").font(.headline)
            if candidates.isEmpty {
                Text("None yet. After a Krisp meeting, drafts show up here.")
                    .foregroundStyle(palette.muted)
            }
            ForEach(candidates) { candidate in
                VStack(alignment: .leading, spacing: 6) {
                    Text(candidate.publishedPreview.title).font(.headline)
                    if let next = candidate.publishedPreview.nextStep, !next.isEmpty {
                        Text(next).font(.caption).foregroundStyle(palette.muted)
                    }
                    if let quote = candidate.evidence?.quote {
                        Text(quote).font(.caption).foregroundStyle(palette.muted)
                    }
                    HStack {
                        Button("Add to tasks") { Task { await decide(candidate.id, "publish") } }
                        Button("Keep private") { Task { await decide(candidate.id, "keep_restricted") } }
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

    @ViewBuilder
    private func setupBlock(url: String?, secret: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("In Krisp → Integrations → Webhook:")
                .font(.caption)
                .foregroundStyle(palette.muted)
            if let url {
                Text(url)
                    .font(.caption)
                    .textSelection(.enabled)
            }
            Text("Header: Authorization · value: Bearer <secret>")
                .font(.caption)
                .foregroundStyle(palette.muted)
            if let secret {
                Text("Secret (copy now — shown once): \(secret)")
                    .font(.caption)
                    .textSelection(.enabled)
            }
        }
    }

    private func statusLine(for connection: MacIntegrationConnection) -> String {
        if connection.paused { return "Paused. Nothing new will draft until you resume." }
        if connection.health == "credential_failed" { return "Krisp rejected the key. Paste a new read-only key." }
        if !connection.hasApiKey { return "Connected. Add your Krisp API key next." }
        if !connection.processingEnabled || connection.mode == "off" {
            return "Ready. Start drafting when you want Taskr to read meetings."
        }
        guard let raw = connection.lastEventAt, let date = ISO.date(raw) else {
            return "Key saved. No meeting from Krisp yet."
        }
        let when = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
        if connection.mode == "live" { return "Last Krisp meeting, \(when)." }
        return "Last Krisp meeting, \(when). Nothing becomes a task until you approve it."
    }

    private func load() async {
        error = nil
        do {
            let rows: [MacIntegrationConnection] = try await model.api.get("integrations")
            connection = rows.first { $0.provider == "krisp" }
            webhookUrl = connection?.webhookUrl
        } catch {
            self.error = error.localizedDescription
            return
        }
        do {
            candidates = try await model.api.get("integrations/candidates")
        } catch {
            candidates = []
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
        savingKey = true
        note = nil
        error = nil
        defer { savingKey = false }
        do {
            try await model.api.postVoid(
                "integrations/\(connection.id)/api-key",
                body: ApiKeyMacBody(apiKey: apiKey)
            )
            apiKey = ""
            await load()
            note = "Key saved."
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func startDrafting() async {
        guard let connection else { return }
        starting = true
        note = nil
        error = nil
        defer { starting = false }
        do {
            let _: MacIntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: StartDraftMacBody()
            )
            await load()
            note = "Drafting on. New meetings show up under Follow-ups."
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
private struct ApiKeyMacBody: Encodable { let apiKey: String }
private struct StartDraftMacBody: Encodable {
    let processingEnabled = true
    let mode = "shadow"
}
private struct PauseMacBody: Encodable { let paused: Bool }
private struct DecideMacBody: Encodable { let action: String }
