import AuthenticationServices
import SwiftUI
import UIKit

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
    /// "create" adds the task. Anything else waits in Pending.
    let delivery: String?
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
    let provider: String?
    let reviewState: String?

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
        provider = try c.decodeIfPresent(String.self, forKey: .provider)
        reviewState = try c.decodeIfPresent(String.self, forKey: .reviewState)
    }

    private enum CodingKeys: String, CodingKey {
        case id, group, publicationOutcome, publishedPreview, evidence, provider, reviewState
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
    @State private var scanning = false
    @State private var changingKey = false

    /// Processing allowed + mode not off (may still be paused).
    private var draftingArmed: Bool {
        guard let connection else { return false }
        return connection.hasApiKey && connection.processingEnabled && connection.mode != "off"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                card {
                    Text("Krisp")
                        .font(.headline)
                    Text("Meeting follow-ups become drafts. Nothing is a task until you add it.")
                        .font(.subheadline)
                        .foregroundStyle(palette.muted)
                    if let connection {
                        Text(statusLine(for: connection))
                            .font(.subheadline)
                            .foregroundStyle(palette.ink)
                        webhookBlock(connection)
                        if let note {
                            Text(note)
                                .font(.subheadline)
                                .foregroundStyle(palette.success)
                        }
                        if connection.hasApiKey {
                            Picker("New follow-ups", selection: Binding(
                                get: { connection.delivery == "create" ? "create" : "pending" },
                                set: { value in Task { await setDelivery(value) } }
                            )) {
                                Text("Send to pending").tag("pending")
                                Text("Always create").tag("create")
                            }
                            .pickerStyle(.segmented)
                            Text(connection.delivery == "create"
                                 ? "New follow-ups go straight onto your list."
                                 : "New follow-ups wait in Pending at the top of your list.")
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        if draftingArmed {
                            Toggle("Draft new meetings", isOn: Binding(
                                get: { !connection.paused },
                                set: { on in Task { await setPaused(!on) } }
                            ))
                        } else {
                            actionButton(starting ? "Starting…" : "Start drafting") { await startDrafting() }
                                .disabled(starting || !connection.hasApiKey)
                        }
                        if connection.hasApiKey {
                            actionButton(scanning ? "Scanning…" : "Scan past meetings") { await discover() }
                                .disabled(scanning)
                        }
                    } else {
                        actionButton("Connect Krisp") { await connect() }
                    }
                }

                if let connection {
                    card {
                        Text("Follow-ups")
                            .font(.headline)
                        if candidates.isEmpty {
                            Text("None yet. After a meeting, drafts show up here.")
                                .font(.subheadline)
                                .foregroundStyle(palette.muted)
                        }
                        ForEach(candidates) { candidate in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(candidate.publishedPreview.title)
                                    .font(.headline)
                                if let next = candidate.publishedPreview.nextStep, !next.isEmpty {
                                    Text(next)
                                        .font(.subheadline)
                                        .foregroundStyle(palette.muted)
                                }
                                if let quote = candidate.evidence?.quote, !quote.isEmpty {
                                    Text(quote)
                                        .font(.caption)
                                        .foregroundStyle(palette.muted)
                                }
                                HStack(spacing: 8) {
                                    Button("Add") { Task { await decide(candidate.id, "publish") } }
                                    Button("Keep private") { Task { await decide(candidate.id, "keep_restricted") } }
                                    Button("Dismiss", role: .destructive) { Task { await decide(candidate.id, "dismiss") } }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.top, 8)
                        }
                    }

                    if !connection.hasApiKey || changingKey {
                        SecureField("Krisp read-only API key", text: $apiKey)
                            .textFieldStyle(.roundedBorder)
                        actionButton(savingKey ? "Saving…" : "Save key") { await saveKey() }
                            .disabled(savingKey || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    } else {
                        Button("Change key") { changingKey = true }
                            .frame(maxWidth: .infinity)
                    }

                    Button("Disconnect Krisp", role: .destructive) {
                        Task { await disconnect() }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                }
            }
            .padding(16)
            .padding(.bottom, 32)
        }
        .background(palette.bg)
        .navigationTitle("Meetings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("Meetings", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    @ViewBuilder
    private func webhookBlock(_ connection: IntegrationConnection) -> some View {
        if let secretOnce {
            Text("In Krisp → Integrations → Webhook, paste this URL and the secret. Shown once.")
                .font(.caption)
                .foregroundStyle(palette.muted)
            if let webhookUrl {
                Text(webhookUrl)
                    .font(.caption)
                    .textSelection(.enabled)
            }
            Text("Header: Authorization · Bearer \(secretOnce)")
                .font(.caption)
                .textSelection(.enabled)
        } else if !connection.hasApiKey, let webhookUrl {
            Text(webhookUrl)
                .font(.caption)
                .textSelection(.enabled)
            Text("Header: Authorization · Bearer, then the secret Krisp already has.")
                .font(.caption)
                .foregroundStyle(palette.muted)
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(palette.border))
    }

    private func actionButton(_ title: String, run: @escaping () async -> Void) -> some View {
        Button(title) { Task { await run() } }
            .buttonStyle(.borderedProminent)
            .tint(palette.accent)
    }

    private func statusLine(for connection: IntegrationConnection) -> String {
        if connection.paused { return "Paused. Nothing new will draft until you resume." }
        if connection.health == "credential_failed" { return "Krisp rejected the key. Paste a new read-only key." }
        if !connection.hasApiKey { return "Connected. Add your Krisp API key next." }
        if !connection.processingEnabled || connection.mode == "off" {
            return "Ready. Start drafting when you want Taskr to read meetings."
        }
        guard let raw = connection.lastEventAt, let date = ISO8601.date(raw) else {
            return "No meeting from Krisp yet."
        }
        let when = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
        return "Last Krisp meeting, \(when)."
    }

    private func load() async {
        error = nil
        do {
            let rows: [IntegrationConnection] = try await model.api.get("integrations")
            connection = rows.first { $0.provider == "krisp" }
            webhookUrl = connection?.webhookUrl
            if connection?.health == "credential_failed" { changingKey = true }
        } catch {
            self.error = error.localizedDescription
            return
        }
        do {
            let rows: [ReviewCandidate] = try await model.api.get("integrations/candidates?pending=1")
            candidates = rows.filter { ($0.reviewState ?? "pending") == "pending" }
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
            changingKey = false
            await load()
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
            let create = connection.delivery == "create"
            let _: IntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: DeliveryBody(
                    publicationMode: create ? "automatic" : "review",
                    automaticPublish: create,
                    mode: create ? "live" : "shadow",
                    legacyWriterRetired: create || connection.legacyWriterRetired,
                    processingEnabled: true
                )
            )
            await load()
            note = create
                ? "Drafting on. New follow-ups go on your list."
                : "Drafting on. New follow-ups show in Pending."
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func setDelivery(_ value: String) async {
        guard let connection else { return }
        let create = value == "create"
        let drafting = connection.processingEnabled && connection.mode != "off"
        do {
            let _: IntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: DeliveryBody(
                    publicationMode: create ? "automatic" : "review",
                    automaticPublish: create,
                    mode: create && drafting ? "live" : (!create && drafting ? "shadow" : connection.mode),
                    legacyWriterRetired: (create && drafting) || connection.legacyWriterRetired,
                    processingEnabled: nil
                )
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func setPaused(_ paused: Bool) async {
        guard let connection else { return }
        do {
            let _: IntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: PauseBody(paused: paused)
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func discover() async {
        guard let connection, !scanning else { return }
        scanning = true
        note = "Looking through past meetings."
        error = nil
        defer { scanning = false }
        do {
            let result: DiscoverResult = try await model.api.post(
                "integrations/\(connection.id)/discover",
                body: EmptyJSON()
            )
            if result.already == true {
                note = "Already looking through past meetings. Drafts show up below."
            } else {
                note = "Looking through past meetings. Drafts show up below when they’re ready."
            }
            await load()
        } catch {
            note = nil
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
            model.boardRevision += 1
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct PendingFollowUpsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    var onChange: () async -> Void
    @State private var items: [ReviewCandidate] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(palette.danger)
                    }
                    if items.isEmpty {
                        Text("Nothing waiting.")
                            .foregroundStyle(palette.muted)
                    }
                    ForEach(items) { candidate in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(candidate.publishedPreview.title)
                                .font(.headline)
                            if let source = PendingSource.label(candidate.provider) {
                                Text(source)
                                    .font(.caption)
                                    .foregroundStyle(palette.muted)
                            }
                            if let next = candidate.publishedPreview.nextStep, !next.isEmpty {
                                Text(next)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.muted)
                            }
                            if let quote = candidate.evidence?.quote, !quote.isEmpty {
                                Text(quote)
                                    .font(.caption)
                                    .foregroundStyle(palette.muted)
                            }
                            HStack(spacing: 8) {
                                Button("Add") { Task { await decide(candidate.id, "publish") } }
                                Button("Keep private") { Task { await decide(candidate.id, "keep_restricted") } }
                                Button("Dismiss", role: .destructive) { Task { await decide(candidate.id, "dismiss") } }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(palette.border))
                    }
                }
                .padding(16)
            }
            .background(palette.bg)
            .navigationTitle("Pending")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        do {
            let rows: [ReviewCandidate] = try await model.api.get("integrations/candidates?pending=1")
            items = rows.filter { ($0.reviewState ?? "pending") == "pending" }
            error = nil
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
            await onChange()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private enum PendingSource {
    static func label(_ provider: String?) -> String? {
        switch provider {
        case "krisp": return "Krisp"
        case "gmail": return "Gmail"
        case "slack": return "Slack"
        case nil, "": return nil
        default: return provider
        }
    }
}

private struct DiscoverResult: Decodable {
    let already: Bool?
}
private struct EmptyJSON: Encodable {}
private struct ApiKeyBody: Encodable { let apiKey: String }
private struct DeliveryBody: Encodable {
    let publicationMode: String
    let automaticPublish: Bool
    let mode: String
    let legacyWriterRetired: Bool
    let processingEnabled: Bool?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(publicationMode, forKey: .publicationMode)
        try c.encode(automaticPublish, forKey: .automaticPublish)
        try c.encode(mode, forKey: .mode)
        try c.encode(legacyWriterRetired, forKey: .legacyWriterRetired)
        try c.encodeIfPresent(processingEnabled, forKey: .processingEnabled)
    }

    private enum CodingKeys: String, CodingKey {
        case publicationMode, automaticPublish, mode, legacyWriterRetired, processingEnabled
    }
}
private struct PauseBody: Encodable { let paused: Bool }

struct InboxConnect: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    let provider: String
    let title: String
    let blurb: String
    @State private var connection: IntegrationConnection?
    @State private var error: String?
    @State private var note: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(blurb)
                    .font(.subheadline)
                    .foregroundStyle(palette.muted)
                if let connection {
                    Text(connection.paused ? "Paused." : "Connected.")
                        .font(.subheadline)
                    Picker("New follow-ups", selection: Binding(
                        get: { connection.delivery == "create" ? "create" : "pending" },
                        set: { value in Task { await setDelivery(value) } }
                    )) {
                        Text("Send to pending").tag("pending")
                        Text("Always create").tag("create")
                    }
                    .pickerStyle(.segmented)
                    Button(busy ? "Scanning…" : "Scan recent") { Task { await scan() } }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .disabled(busy)
                    if let note {
                        Text(note).font(.subheadline).foregroundStyle(palette.success)
                    }
                    Button("Disconnect \(title)", role: .destructive) { Task { await disconnect() } }
                        .frame(maxWidth: .infinity)
                } else {
                    Button(busy ? "Opening…" : "Connect \(title)") { Task { await connect() } }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .disabled(busy)
                }
            }
            .padding(16)
        }
        .background(palette.bg)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert(title, isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private func load() async {
        do {
            let rows: [IntegrationConnection] = try await model.api.get("integrations")
            connection = rows.first { $0.provider == provider && $0.health != "disconnected" }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func connect() async {
        busy = true
        defer { busy = false }
        do {
            try await InboxOAuth.start(provider: provider, api: model.api)
            await load()
            note = "Connected. Scan when you want drafts from recent \(title) messages."
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func setDelivery(_ value: String) async {
        guard let connection else { return }
        let create = value == "create"
        do {
            let _: IntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: DeliveryBody(
                    publicationMode: create ? "automatic" : "review",
                    automaticPublish: create,
                    mode: create ? "live" : "shadow",
                    legacyWriterRetired: true,
                    processingEnabled: true
                )
            )
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func scan() async {
        guard let connection else { return }
        busy = true
        note = "Scanning…"
        defer { busy = false }
        do {
            let _: DiscoverResult = try await model.api.post("integrations/\(connection.id)/discover", body: EmptyJSON())
            note = "Looking through recent messages. Drafts show in Pending."
        } catch {
            note = nil
            self.error = error.localizedDescription
        }
    }

    private func disconnect() async {
        guard let connection else { return }
        do {
            try await model.api.postVoid("integrations/\(connection.id)/disconnect", body: EmptyJSON())
            self.connection = nil
            note = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private enum InboxOAuth {
    private static var session: ASWebAuthenticationSession?
    private static let anchor = InboxAnchor()

    static func start(provider: String, api: APIClient) async throws {
        struct Start: Decodable { let url: String }
        let start: Start = try await api.get("integrations/oauth/\(provider)/start")
        guard let url = URL(string: start.url) else { throw APIError.message("Could not open \(provider).") }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "taskr") { callback, error in
                if let error = error as NSError?, error.domain == ASWebAuthenticationSessionErrorDomain, error.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                    cont.resume()
                    return
                }
                if let error {
                    cont.resume(throwing: error)
                    return
                }
                let ok = URLComponents(url: callback ?? URL(string: "taskr://oauth")!, resolvingAgainstBaseURL: false)?
                    .queryItems?.first { $0.name == "ok" }?.value == "1"
                let message = URLComponents(url: callback ?? URL(string: "taskr://oauth")!, resolvingAgainstBaseURL: false)?
                    .queryItems?.first { $0.name == "error" }?.value?
                    .replacingOccurrences(of: "+", with: " ")
                if ok { cont.resume() }
                else { cont.resume(throwing: APIError.message(message ?? "The sign-in did not finish.")) }
            }
            session.presentationContextProvider = anchor
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() {
                cont.resume(throwing: APIError.message("Could not open the sign-in."))
            }
        }
    }
}

private final class InboxAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.keyWindow ?? ASPresentationAnchor()
    }
}
private struct DecideBody: Encodable { let action: String }
