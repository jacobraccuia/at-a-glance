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
    /// Bucket for tasks this integration creates. Nil means Work.
    let defaultBucketId: String?
    /// Days from the day a task is added to its deadline. Nil means no deadline.
    let defaultDueDays: Int?
}

struct CreatedConnection: Decodable {
    let id: String
    let webhookUrl: String
    let webhookHeader: String
    let webhookSecret: String
}

struct IntegrationNotice: Decodable, Identifiable {
    let id: String
    let title: String
    let kind: String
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
        let speaker: String?
        let people: [String]

        init(quote: String?, reason: String?, speaker: String? = nil, people: [String] = []) {
            self.quote = quote
            self.reason = reason
            self.speaker = speaker
            self.people = people
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            quote = try c.decodeIfPresent(String.self, forKey: .quote)
            reason = try c.decodeIfPresent(String.self, forKey: .reason)
            speaker = try c.decodeIfPresent(String.self, forKey: .speaker)
            people = try c.decodeIfPresent([String].self, forKey: .people) ?? []
        }

        private enum CodingKeys: String, CodingKey { case quote, reason, speaker, people }
    }

    let id: String
    let group: String
    let publicationOutcome: String
    let publishedPreview: Preview
    let evidence: Evidence?
    let provider: String?
    let startedAt: String?
    let reviewState: String?
    let ownerName: String?
    let ownershipNote: String?
    let sourceId: String?
    let meetingTitle: String?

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
        startedAt = try c.decodeIfPresent(String.self, forKey: .startedAt)
        reviewState = try c.decodeIfPresent(String.self, forKey: .reviewState)
        ownerName = try c.decodeIfPresent(String.self, forKey: .ownerName)
        ownershipNote = try c.decodeIfPresent(String.self, forKey: .ownershipNote)
        sourceId = try c.decodeIfPresent(String.self, forKey: .sourceId)
        meetingTitle = try c.decodeIfPresent(String.self, forKey: .meetingTitle)
    }

    private enum CodingKeys: String, CodingKey {
        case id, group, publicationOutcome, publishedPreview, evidence, provider, startedAt, reviewState, ownerName, ownershipNote, sourceId, meetingTitle
    }
}

/// A recent meeting's lines still to scan: maybes (might be your task) and notes.
struct MeetingReview: Decodable {
    let sourceId: String
    let provider: String?
    let title: String?
    let startedAt: String?
    var maybes: [String]
    var notes: [String]
}

/// One meeting in Pending: its likely follow-ups first, then maybes, then notes.
struct PendingMeeting: Identifiable {
    let id: String
    let sourceId: String?
    let title: String?
    let provider: String?
    let startedAt: String?
    var candidates: [ReviewCandidate]
    var maybes: [String]
    var notes: [String]

    var isEmpty: Bool { candidates.isEmpty && maybes.isEmpty && notes.isEmpty }

    var date: Date? { startedAt.flatMap(ISO8601.date) }

    /// "2:30 PM", or nil when the meeting has no start time.
    var timeLabel: String? { date?.formatted(date: .omitted, time: .shortened) }

    /// Meetings under one day header each: Today, Yesterday, or "Wed, Dec 17". Keeps the order given.
    static func byDay(_ meetings: [PendingMeeting]) -> [(id: String, label: String, meetings: [PendingMeeting])] {
        var days: [(id: String, label: String, meetings: [PendingMeeting])] = []
        let calendar = Calendar.current
        for meeting in meetings {
            let id: String
            let label: String
            if let date = meeting.date {
                let day = calendar.startOfDay(for: date)
                id = ISO8601DateFormatter().string(from: day)
                if calendar.isDateInToday(day) { label = "Today" }
                else if calendar.isDateInYesterday(day) { label = "Yesterday" }
                else { label = day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
            } else {
                id = "undated"
                label = "Earlier"
            }
            if let i = days.firstIndex(where: { $0.id == id }) {
                days[i].meetings.append(meeting)
            } else {
                days.append((id: id, label: label, meetings: [meeting]))
            }
        }
        return days
    }

    /// Puts each follow-up under its meeting, newest meeting first.
    static func group(candidates: [ReviewCandidate], reviews: [MeetingReview]) -> [PendingMeeting] {
        var order: [String] = []
        var byId: [String: PendingMeeting] = [:]
        for review in reviews {
            order.append(review.sourceId)
            byId[review.sourceId] = PendingMeeting(
                id: review.sourceId, sourceId: review.sourceId, title: review.title, provider: review.provider,
                startedAt: review.startedAt, candidates: [], maybes: review.maybes, notes: review.notes
            )
        }
        for candidate in candidates {
            let key = candidate.sourceId ?? "candidate-\(candidate.id)"
            if byId[key] == nil {
                order.append(key)
                byId[key] = PendingMeeting(
                    id: key, sourceId: candidate.sourceId, title: candidate.meetingTitle, provider: candidate.provider,
                    startedAt: candidate.startedAt, candidates: [], maybes: [], notes: []
                )
            }
            byId[key]?.candidates.append(candidate)
        }
        let groups = order.compactMap { byId[$0] }
        return groups.enumerated().sorted { a, b in
            let left = a.element.startedAt.flatMap(ISO8601.date)
            let right = b.element.startedAt.flatMap(ISO8601.date)
            switch (left, right) {
            case let (l?, r?) where l != r: return l > r
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.offset < b.offset
            }
        }.map(\.element)
    }
}

/// "3 pending tasks · 5 maybes" for the bar that opens Pending. Meetings with only notes left read "2 meetings to scan".
enum PendingLabel {
    static func text(pending: Int, maybes: Int, meetings: Int) -> String {
        var parts: [String] = []
        if pending > 0 { parts.append(pending == 1 ? "1 pending task" : "\(pending) pending tasks") }
        if maybes > 0 { parts.append(maybes == 1 ? "1 maybe" : "\(maybes) maybes") }
        if parts.isEmpty && meetings > 0 { parts.append(meetings == 1 ? "1 meeting to scan" : "\(meetings) meetings to scan") }
        return parts.isEmpty ? "Pending" : parts.joined(separator: " · ")
    }
}

struct MeetingLineBody: Encodable {
    let kind: String
    let text: String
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
                            IntegrationDefaults(connection: connection) { await load() }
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
                                followUpContext(candidate)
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
                                CandidateActions { action in Task { await decide(candidate.id, action) } }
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
            .buttonStyle(AccentButtonStyle())
    }

    private func statusLine(for connection: IntegrationConnection) -> String {
        if connection.paused { return "Paused. Nothing new will draft until you resume." }
        if connection.health == "credential_failed" { return "Krisp rejected the key. Paste a new read-only key." }
        if connection.health == "read_failed" { return "Krisp meetings could not be read. Taskr stopped retrying." }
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
        // Every choice takes the card off the list, so drop it now and put just that card back if the server says no.
        guard let index = candidates.firstIndex(where: { $0.id == id }) else { return }
        let removed = candidates.remove(at: index)
        do {
            try await model.api.postVoid(
                "integrations/candidates/\(id)/decide",
                body: DecideBody(action: action)
            )
            model.boardRevision += 1
        } catch {
            if !candidates.contains(where: { $0.id == id }) { candidates.insert(removed, at: min(index, candidates.count)) }
            self.error = error.localizedDescription
        }
    }

    @ViewBuilder
    private func followUpContext(_ candidate: ReviewCandidate) -> some View {
        FollowUpContext(candidate: candidate, me: model.user?.displayName)
    }
}

struct PendingFollowUpsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    var onChange: () async -> Void
    @State private var meetings: [PendingMeeting] = []
    /// Notes show under every meeting unless turned off here; remembered between opens.
    @AppStorage("pendingNotesOpen") private var notesOpen = true
    /// Meetings flipped away from notesOpen one at a time.
    @State private var flippedNotes: Set<String> = []
    /// Meetings being read again; they refresh on their own a little later.
    @State private var rescanning: Set<String> = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(palette.danger)
                    }
                    if loaded && meetings.isEmpty {
                        Text("Nothing waiting.")
                            .foregroundStyle(palette.muted)
                    }
                    ForEach(PendingMeeting.byDay(meetings), id: \.id) { day in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(day.label)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(palette.muted)
                            ForEach(day.meetings) { meeting in
                                meetingSection(meeting)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(palette.bg)
            .navigationTitle("Pending")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(notesOpen ? "Collapse notes" : "Expand notes") {
                        withAnimation(.easeOut(duration: 0.15)) {
                            notesOpen.toggle()
                            flippedNotes = []
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await load() }
            .refreshable { await load() }
        }
        .presentationBackground(palette.bg)
    }

    @ViewBuilder private func meetingSection(_ meeting: PendingMeeting) -> some View {
        // One card per meeting: a header strip, then its follow-ups, maybes and notes inside.
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                if let time = meeting.timeLabel {
                    Text(time)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(palette.muted)
                }
                Text(meeting.title?.isEmpty == false ? meeting.title! : "Meeting")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                if let source = PendingSource.label(meeting.provider), source != "Krisp" {
                    Text(source)
                        .font(.caption)
                        .foregroundStyle(palette.muted)
                }
                Spacer(minLength: 4)
                if let sourceId = meeting.sourceId {
                    if rescanning.contains(sourceId) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button { Task { await rescan(sourceId) } } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.medium))
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .foregroundStyle(palette.muted)
                        .accessibilityLabel("Re-scan meeting")
                    }
                    if !meeting.maybes.isEmpty || !meeting.notes.isEmpty {
                        Button("Hide") { Task { await finish(sourceId) } }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.muted)
                            .accessibilityLabel("Hide meeting")
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.ink.opacity(0.04))

            if let sourceId = meeting.sourceId, rescanning.contains(sourceId) {
                Text("Reading this meeting again. New items show here in about a minute.")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(meeting.candidates.enumerated()), id: \.element.id) { index, candidate in
                    if index > 0 { Divider().padding(.vertical, 10) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(candidate.publishedPreview.title)
                            .font(.body.weight(.medium))
                        FollowUpContext(candidate: candidate, me: model.user?.displayName, showSource: false)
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
                        CandidateActions { action in Task { await decide(candidate.id, action) } }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let sourceId = meeting.sourceId, !meeting.maybes.isEmpty {
                    if !meeting.candidates.isEmpty { Divider().padding(.vertical, 10) }
                    Text("MAYBE")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.muted)
                        .padding(.bottom, 2)
                    ForEach(meeting.maybes, id: \.self) { line in
                        MeetingLineRow(text: line, add: {
                            Task { await addLine(sourceId, kind: "maybe", line) }
                        }, dismiss: {
                            Task { await dismissLine(sourceId, line) }
                        })
                    }
                }

                if let sourceId = meeting.sourceId, !meeting.notes.isEmpty {
                    if !meeting.candidates.isEmpty || !meeting.maybes.isEmpty { Divider().padding(.vertical, 10) }
                    // The whole row opens or closes the notes.
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            if flippedNotes.contains(sourceId) { flippedNotes.remove(sourceId) } else { flippedNotes.insert(sourceId) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .rotationEffect(.degrees(showsNotes(sourceId) ? 90 : 0))
                            Text(meeting.notes.count == 1 ? "1 note" : "\(meeting.notes.count) notes")
                                .font(.subheadline)
                            Spacer()
                        }
                        .foregroundStyle(palette.muted)
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if showsNotes(sourceId) {
                        ForEach(meeting.notes, id: \.self) { line in
                            MeetingLineRow(text: line, add: {
                                Task { await addLine(sourceId, kind: "note", line) }
                            }, dismiss: nil)
                        }
                        .padding(.leading, 18)
                    }
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(palette.border))
    }

    private func showsNotes(_ sourceId: String) -> Bool {
        notesOpen != flippedNotes.contains(sourceId)
    }

    private func load() async {
        do {
            async let pending: [ReviewCandidate] = model.api.get("integrations/candidates?pending=1")
            async let reviews: [MeetingReview] = model.api.get("integrations/meeting-review")
            let rows = try await pending.filter { ($0.reviewState ?? "pending") == "pending" }
            let lines = (try? await reviews) ?? []
            meetings = PendingMeeting.group(candidates: rows, reviews: lines)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    /// Runs a change with the meeting list updated right away, and puts it back if the server says no.
    private func optimistic(_ change: (inout [PendingMeeting]) -> Void, _ call: () async throws -> Void) async {
        let before = meetings
        var next = meetings
        change(&next)
        meetings = next.filter { !$0.isEmpty }
        do {
            try await call()
            error = nil
            await onChange()
        } catch {
            meetings = before
            self.error = error.localizedDescription
        }
    }

    private func decide(_ id: String, _ action: String) async {
        // Every choice takes the card off the list.
        await optimistic({ groups in
            for i in groups.indices { groups[i].candidates.removeAll { $0.id == id } }
        }, {
            try await model.api.postVoid("integrations/candidates/\(id)/decide", body: DecideBody(action: action))
        })
    }

    private func addLine(_ sourceId: String, kind: String, _ line: String) async {
        await optimistic({ groups in removeLine(&groups, sourceId, kind: kind, line) }, {
            try await model.api.postVoid(
                "integrations/meeting-review/\(sourceId)/add",
                body: MeetingLineBody(kind: kind, text: line)
            )
        })
    }

    private func dismissLine(_ sourceId: String, _ line: String) async {
        await optimistic({ groups in removeLine(&groups, sourceId, kind: "maybe", line) }, {
            try await model.api.postVoid(
                "integrations/meeting-review/\(sourceId)/dismiss",
                body: MeetingLineBody(kind: "maybe", text: line)
            )
        })
    }

    private func rescan(_ sourceId: String) async {
        rescanning.insert(sourceId)
        do {
            try await model.api.postVoid("integrations/meeting-review/\(sourceId)/rescan", body: EmptyJSON())
            error = nil
            // Reading a meeting takes a little while. Check back, then once more for long ones.
            for wait in [25, 35] {
                try? await Task.sleep(for: .seconds(wait))
                await load()
            }
        } catch {
            self.error = error.localizedDescription
        }
        rescanning.remove(sourceId)
        await onChange()
    }

    private func finish(_ sourceId: String) async {
        await optimistic({ groups in
            for i in groups.indices where groups[i].sourceId == sourceId {
                groups[i].maybes = []
                groups[i].notes = []
            }
        }, {
            try await model.api.postVoid("integrations/meeting-review/\(sourceId)/done", body: EmptyJSON())
        })
    }

    private func removeLine(_ groups: inout [PendingMeeting], _ sourceId: String, kind: String, _ line: String) {
        for i in groups.indices where groups[i].sourceId == sourceId {
            if kind == "maybe" { groups[i].maybes.removeAll { $0 == line } } else { groups[i].notes.removeAll { $0 == line } }
        }
    }
}

/// One maybe or note: the line, a quick Add, and for maybes a dismiss.
private struct MeetingLineRow: View {
    @Environment(\.palette) private var palette
    let text: String
    let add: () -> Void
    let dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Add", action: add)
                .buttonStyle(ReviewActionStyle(fill: ReviewActionColor.add))
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.muted)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(.vertical, 6)
    }
}

private struct FollowUpContext: View {
    @Environment(\.palette) private var palette
    let candidate: ReviewCandidate
    let me: String?
    /// Off inside Pending, where the meeting header already says where and when.
    var showSource = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let line = followUpFor(owner: candidate.ownerName, speaker: candidate.evidence?.speaker, me: me) {
                Text(line)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
            }
            if showSource, let source = PendingSource.label(candidate.provider) {
                Text(pendingWhen(source, candidate.startedAt))
                    .font(.caption)
                    .foregroundStyle(palette.muted)
            }
            let people = namedPeople(candidate.evidence?.people ?? []).filter { person in !(me.map { namesMatch(person, $0) } ?? false) }
            if !people.isEmpty {
                Text("With \(people.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
            }
            if let note = candidate.ownershipNote, !note.isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(palette.muted)
            }
        }
    }
}

private func namedPeople(_ names: [String]) -> [String] {
    var seen = Set<String>()
    return names.compactMap { raw in
        guard let name = namedPerson(raw) else { return nil }
        let key = name.lowercased()
        guard seen.insert(key).inserted else { return nil }
        return name
    }
}

private func namedPerson(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let trimmed = raw
        .replacingOccurrences(of: "{{", with: "")
        .replacingOccurrences(of: "}}", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    if trimmed.range(of: #"^speaker\s*\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }
    return trimmed
}

/// Nothing for your own items. A line only when it's someone else's, or someone else said it.
private func followUpFor(owner: String?, speaker: String?, me: String?) -> String? {
    let isMe: (String) -> Bool = { name in me.map { namesMatch(name, $0) } ?? false }
    let who = namedPerson(owner)
    let said = namedPerson(speaker).flatMap { isMe($0) ? nil : $0 }
    guard let who, !isMe(who) else {
        return said.map { "Said by \($0)" }
    }
    let lead = "For \(who)"
    if let said, !namesMatch(said, who) {
        return "\(lead) · said by \(said)"
    }
    return lead
}

private func namesMatch(_ a: String, _ b: String) -> Bool {
    let left = a.lowercased()
    let right = b.lowercased()
    return left == right || left.contains(right) || right.contains(left)
}

private func pendingWhen(_ source: String, _ startedAt: String?) -> String {
    guard let startedAt, let date = ISO8601.date(startedAt) else { return source }
    return "\(source) · \(DayStamp.shortDay(date, time: nil))"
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

/// Days out for a new task's deadline. Nil is no deadline.
enum IntegrationDue {
    struct Choice: Identifiable {
        let days: Int?
        let label: String
        var id: String { label }
    }

    static let choices: [Choice] = [
        Choice(days: nil, label: "None"),
        Choice(days: 0, label: "Same day"),
        Choice(days: 1, label: "Next day"),
        Choice(days: 3, label: "In 3 days"),
        Choice(days: 7, label: "In a week"),
        Choice(days: 14, label: "In 2 weeks"),
    ]

    static func label(_ days: Int?) -> String {
        if let match = choices.first(where: { $0.days == days }) { return match.label }
        guard let days else { return "None" }
        return "In \(days) days"
    }
}

/// Where tasks from one integration land, and their deadline. Saved on the account.
struct IntegrationDefaults: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    let connection: IntegrationConnection
    let saved: () async -> Void
    @State private var buckets: [Bucket] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Bucket")
                Spacer()
                Picker("Bucket", selection: Binding(
                    get: { connection.defaultBucketId ?? "" },
                    set: { id in Task { await save(bucketId: id.isEmpty ? nil : id, dueDays: connection.defaultDueDays) } }
                )) {
                    Text("Work").tag("")
                    ForEach(buckets.filter { $0.name.lowercased() != "work" }) { bucket in
                        Text(bucket.name).tag(bucket.id)
                    }
                    if let id = connection.defaultBucketId, !buckets.contains(where: { $0.id == id }) {
                        // Archived or not loaded yet. The server falls back to Work.
                        Text(buckets.isEmpty ? "…" : "Work").tag(id)
                    }
                }
                .labelsHidden()
            }
            HStack {
                Text("Deadline")
                Spacer()
                Picker("Deadline", selection: Binding(
                    get: { connection.defaultDueDays ?? -1 },
                    set: { days in Task { await save(bucketId: connection.defaultBucketId, dueDays: days < 0 ? nil : days) } }
                )) {
                    ForEach(IntegrationDue.choices) { choice in
                        Text(choice.label).tag(choice.days ?? -1)
                    }
                    if let days = connection.defaultDueDays, !IntegrationDue.choices.contains(where: { $0.days == days }) {
                        Text(IntegrationDue.label(days)).tag(days)
                    }
                }
                .labelsHidden()
            }
            Text("New tasks from here go to this bucket. The deadline counts from the day the task is added.")
                .font(.caption)
                .foregroundStyle(palette.muted)
            if let error {
                Text(error).font(.caption).foregroundStyle(palette.danger)
            }
        }
        .task {
            let all: [Bucket] = (try? await model.api.get("buckets")) ?? []
            buckets = all.filter { $0.archivedAt == nil }.sorted { $0.sortOrder < $1.sortOrder }
        }
    }

    private func save(bucketId: String?, dueDays: Int?) async {
        do {
            let _: IntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: IntegrationDefaultsBody(defaultBucketId: bucketId, defaultDueDays: dueDays)
            )
            error = nil
            await saved()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Sends both keys, with null to clear.
private struct IntegrationDefaultsBody: Encodable {
    let defaultBucketId: String?
    let defaultDueDays: Int?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(defaultBucketId, forKey: .defaultBucketId)
        try c.encode(defaultDueDays, forKey: .defaultDueDays)
    }

    private enum CodingKeys: String, CodingKey { case defaultBucketId, defaultDueDays }
}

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
                    IntegrationDefaults(connection: connection) { await load() }
                    Button(busy ? "Scanning…" : "Scan recent") { Task { await scan() } }
                        .buttonStyle(AccentButtonStyle())
                        .disabled(busy)
                    if let note {
                        Text(note).font(.subheadline).foregroundStyle(palette.success)
                    }
                    Button("Disconnect \(title)", role: .destructive) { Task { await disconnect() } }
                        .frame(maxWidth: .infinity)
                } else {
                    Button(busy ? "Opening…" : "Connect \(title)") { Task { await connect() } }
                        .buttonStyle(AccentButtonStyle())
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

/// Add / Completed / Keep private / Dismiss. Falls back to two rows when one row won't fit.
private struct CandidateActions: View {
    let decide: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                primary
                secondary
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) { primary }
                HStack(spacing: 6) { secondary }
            }
        }
    }

    @ViewBuilder private var primary: some View {
        Button("Add") { decide("publish") }
            .buttonStyle(ReviewActionStyle(fill: ReviewActionColor.add))
        Button("Completed") { decide("complete") }
            .buttonStyle(ReviewActionStyle(fill: ReviewActionColor.completed))
    }

    @ViewBuilder private var secondary: some View {
        Button("Keep private") { decide("keep_restricted") }
            .buttonStyle(ReviewActionStyle(fill: ReviewActionColor.keepPrivate))
        Button("Dismiss", role: .destructive) { decide("dismiss") }
            .buttonStyle(ReviewActionStyle(fill: ReviewActionColor.dismiss))
    }
}

/// One fixed color per review action, dark enough that white text stays readable on every theme.
private enum ReviewActionColor {
    static let add = Color(red: 0.145, green: 0.388, blue: 0.922)          // #2563EB blue
    static let completed = Color(red: 0.082, green: 0.502, blue: 0.239)    // #15803D green
    static let keepPrivate = Color(red: 0.486, green: 0.227, blue: 0.929)  // #7C3AED purple
    static let dismiss = Color(red: 0.725, green: 0.110, blue: 0.110)      // #B91C1C red
}

/// Small filled pill with white text, so the label never inherits a dark ink color.
private struct ReviewActionStyle: ButtonStyle {
    let fill: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background(fill.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
    }
}
