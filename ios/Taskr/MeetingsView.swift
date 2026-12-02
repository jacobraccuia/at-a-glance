import SwiftUI

struct IntegrationConnection: Decodable, Identifiable {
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

struct MeetingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @State private var connection: IntegrationConnection?
    @State private var candidates: [ReviewCandidate] = []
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
        List {
            Section {
                Text("Turn meeting follow-ups into tasks you review first.")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
                if let connection {
                    Text(statusLine(for: connection))
                        .foregroundStyle(palette.muted)
                    if let secretOnce {
                        Text("In Krisp → Integrations → Webhook, paste this URL and the secret below.")
                            .font(.caption)
                            .foregroundStyle(palette.muted)
                        if let webhookUrl {
                            Text(webhookUrl)
                                .font(.caption)
                                .textSelection(.enabled)
                        }
                        Text("Header: Authorization · Bearer <secret>")
                            .font(.caption)
                            .foregroundStyle(palette.muted)
                        Text("Secret (copy now — shown once): \(secretOnce)")
                            .font(.caption)
                            .textSelection(.enabled)
                    } else if !connection.hasApiKey, let webhookUrl {
                        Text(webhookUrl)
                            .font(.caption)
                            .textSelection(.enabled)
                        Text("Header: Authorization · Bearer <secret>")
                            .font(.caption)
                            .foregroundStyle(palette.muted)
                    }
                    if let note {
                        Text(note).foregroundStyle(palette.success)
                    }
                    if !connection.hasApiKey {
                        SecureField("Krisp read-only API key", text: $apiKey)
                        Button(savingKey ? "Saving…" : "Save API key") { Task { await saveKey() } }
                            .disabled(savingKey || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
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
                    Button("Scan past meetings") { Task { await discover() } }
                    Button("Disconnect Krisp", role: .destructive) { Task { await disconnect() } }
                } else {
                    Button("Connect Krisp") { Task { await connect() } }
                }
            } header: {
                Text("Krisp")
            }

            Section("Follow-ups to review") {
                if candidates.isEmpty {
                    Text("None yet. After a Krisp meeting, drafts show up here.")
                        .foregroundStyle(palette.muted)
                }
                ForEach(candidates) { candidate in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(candidate.publishedPreview.title)
                            .font(.headline)
                        if let next = candidate.publishedPreview.nextStep, !next.isEmpty {
                            Text(next)
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        if let quote = candidate.evidence?.quote {
                            Text(quote)
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        HStack {
                            Button("Add to tasks") { Task { await decide(candidate.id, "publish") } }
                            Button("Keep private") { Task { await decide(candidate.id, "keep_restricted") } }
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

    private func statusLine(for connection: IntegrationConnection) -> String {
        if connection.paused { return "Paused. Nothing new will draft until you resume." }
        if connection.health == "credential_failed" { return "Krisp rejected the key. Paste a new read-only key." }
        if !connection.hasApiKey { return "Connected. Add your Krisp API key next." }
        if !connection.processingEnabled || connection.mode == "off" {
            return "Ready. Start drafting when you want Taskr to read meetings."
        }
        guard let raw = connection.lastEventAt, let date = ISO8601.date(raw) else {
            return "Key saved. No meeting from Krisp yet."
        }
        let when = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
        if connection.mode == "live" { return "Last Krisp meeting, \(when)." }
        return "Last Krisp meeting, \(when). Nothing becomes a task until you approve it."
    }

    private func load() async {
        error = nil
        do {
            let rows: [IntegrationConnection] = try await model.api.get("integrations")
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
        savingKey = true
        note = nil
        error = nil
        defer { savingKey = false }
        do {
            try await model.api.postVoid(
                "integrations/\(connection.id)/api-key",
                body: ApiKeyBody(apiKey: apiKey)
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
            let _: IntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: StartDraftBody()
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
            note = "Scanning past meetings…"
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func disconnect() async {
        guard let connection else { return }
        do {
            try await model.api.postVoid("integrations/\(connection.id)/disconnect", body: EmptyJSON())
            self.connection = nil
            secretOnce = nil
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
private struct ApiKeyBody: Encodable { let apiKey: String }
private struct StartDraftBody: Encodable {
    let processingEnabled = true
    let mode = "shadow"
}
private struct PauseBody: Encodable { let paused: Bool }
private struct DecideBody: Encodable { let action: String }
