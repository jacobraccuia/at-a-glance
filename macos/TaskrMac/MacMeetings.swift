import AppKit
import AuthenticationServices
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
    let delivery: String?
    /// Bucket for tasks this integration creates. Nil means Work.
    let defaultBucketId: String?
    /// Days from the day a task is added to its deadline. Nil means no deadline.
    let defaultDueDays: Int?
}

struct MacCreatedConnection: Decodable {
    let id: String
    let webhookUrl: String
    let webhookHeader: String
    let webhookSecret: String
}

struct MacIntegrationNotice: Decodable, Identifiable {
    let id: String
    let title: String
    let kind: String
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
struct MacMeetingReview: Decodable {
    let sourceId: String
    let provider: String?
    let title: String?
    let startedAt: String?
    var maybes: [String]
    var notes: [String]
}

/// One meeting in Pending: its likely follow-ups first, then maybes, then notes.
struct MacPendingMeeting: Identifiable {
    let id: String
    let sourceId: String?
    let title: String?
    let provider: String?
    let startedAt: String?
    var candidates: [MacReviewCandidate]
    var maybes: [String]
    var notes: [String]

    var isEmpty: Bool { candidates.isEmpty && maybes.isEmpty && notes.isEmpty }

    var date: Date? { startedAt.flatMap(ISO.date) }

    /// "2:30 PM", or nil when the meeting has no start time.
    var timeLabel: String? { date?.formatted(date: .omitted, time: .shortened) }

    /// Meetings under one day header each: Today, Yesterday, or "Wed, Dec 17". Keeps the order given.
    static func byDay(_ meetings: [MacPendingMeeting]) -> [(id: String, label: String, meetings: [MacPendingMeeting])] {
        var days: [(id: String, label: String, meetings: [MacPendingMeeting])] = []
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
    static func group(candidates: [MacReviewCandidate], reviews: [MacMeetingReview]) -> [MacPendingMeeting] {
        var order: [String] = []
        var byId: [String: MacPendingMeeting] = [:]
        for review in reviews {
            order.append(review.sourceId)
            byId[review.sourceId] = MacPendingMeeting(
                id: review.sourceId, sourceId: review.sourceId, title: review.title, provider: review.provider,
                startedAt: review.startedAt, candidates: [], maybes: review.maybes, notes: review.notes
            )
        }
        for candidate in candidates {
            let key = candidate.sourceId ?? "candidate-\(candidate.id)"
            if byId[key] == nil {
                order.append(key)
                byId[key] = MacPendingMeeting(
                    id: key, sourceId: candidate.sourceId, title: candidate.meetingTitle, provider: candidate.provider,
                    startedAt: candidate.startedAt, candidates: [], maybes: [], notes: []
                )
            }
            byId[key]?.candidates.append(candidate)
        }
        let groups = order.compactMap { byId[$0] }
        return groups.enumerated().sorted { a, b in
            let left = a.element.startedAt.flatMap(ISO.date)
            let right = b.element.startedAt.flatMap(ISO.date)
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
enum MacPendingLabel {
    static func text(pending: Int, maybes: Int, meetings: Int) -> String {
        var parts: [String] = []
        if pending > 0 { parts.append(pending == 1 ? "1 pending task" : "\(pending) pending tasks") }
        if maybes > 0 { parts.append(maybes == 1 ? "1 maybe" : "\(maybes) maybes") }
        if parts.isEmpty && meetings > 0 { parts.append(meetings == 1 ? "1 meeting to scan" : "\(meetings) meetings to scan") }
        return parts.isEmpty ? "Pending" : parts.joined(separator: " · ")
    }
}

private struct MacMeetingLineBody: Encodable {
    let kind: String
    let text: String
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
    @State private var scanning = false
    @State private var changingKey = false

    /// Processing allowed + mode not off (may still be paused).
    private var draftingArmed: Bool {
        guard let connection else { return false }
        return connection.hasApiKey && connection.processingEnabled && connection.mode != "off"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Krisp").font(.body.weight(.semibold))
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
                         : "New follow-ups wait in Pending at the top of the list.")
                        .font(.caption)
                        .foregroundStyle(palette.muted)
                    MacIntegrationDefaults(connection: connection) { await load() }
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

                if connection.hasApiKey {
                    Button(scanning ? "Scanning…" : "Scan past meetings") { Task { await discover() } }
                        .disabled(scanning)
                }
                if !connection.hasApiKey || changingKey {
                    SecureField("Krisp read-only API key", text: $apiKey)
                    Button(savingKey ? "Saving…" : "Save key") { Task { await saveKey() } }
                        .disabled(savingKey || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                } else {
                    Button("Change key") { changingKey = true }
                }
                Button("Disconnect Krisp") { Task { await disconnect() } }
                    .foregroundStyle(palette.danger)
                if let note {
                    Text(note).font(.caption).foregroundStyle(palette.success)
                }
            } else {
                Button("Connect Krisp") { Task { await connect() } }
            }

            Text("Follow-ups to review").font(.body.weight(.semibold))
            if candidates.isEmpty {
                Text("None yet. After a Krisp meeting, drafts show up here.")
                    .foregroundStyle(palette.muted)
            }
            ForEach(candidates) { candidate in
                VStack(alignment: .leading, spacing: 6) {
                    Text(candidate.publishedPreview.title).font(.body.weight(.semibold))
                    MacFollowUpContext(candidate: candidate, me: model.user?.displayName)
                    if let next = candidate.publishedPreview.nextStep, !next.isEmpty {
                        Text(next).font(.caption).foregroundStyle(palette.muted)
                    }
                    if let quote = candidate.evidence?.quote {
                        Text(quote).font(.caption).foregroundStyle(palette.muted)
                    }
                    MacReviewActions(addLabel: "Add to tasks") { action in Task { await decide(candidate.id, action) } }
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
        if connection.health == "read_failed" { return "Krisp meetings could not be read. Taskr stopped retrying." }
        if !connection.hasApiKey { return "Connected. Add your Krisp API key next." }
        if !connection.processingEnabled || connection.mode == "off" {
            return "Ready. Start drafting when you want Taskr to read meetings."
        }
        guard let raw = connection.lastEventAt, let date = ISO.date(raw) else {
            return "No meeting from Krisp yet."
        }
        let when = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
        return "Last Krisp meeting, \(when)."
    }

    private func load() async {
        error = nil
        do {
            let rows: [MacIntegrationConnection] = try await model.api.get("integrations")
            connection = rows.first { $0.provider == "krisp" }
            webhookUrl = connection?.webhookUrl
            if connection?.health == "credential_failed" { changingKey = true }
        } catch {
            self.error = error.localizedDescription
            return
        }
        do {
            let rows: [MacReviewCandidate] = try await model.api.get("integrations/candidates?pending=1")
            candidates = rows.filter { ($0.reviewState ?? "pending") == "pending" }
            await model.refreshFollowUps()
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
            let _: MacIntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: DeliveryMacBody(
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
            let _: MacIntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: DeliveryMacBody(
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

    private func discover() async {
        guard let connection, !scanning else { return }
        scanning = true
        note = "Looking through past meetings."
        error = nil
        defer { scanning = false }
        do {
            let result: DiscoverMacResult = try await model.api.post(
                "integrations/\(connection.id)/discover",
                body: EmptyMacJSON()
            )
            note = result.already == true
                ? "Already looking through past meetings. Drafts show up below."
                : "Looking through past meetings. Drafts show up below when they’re ready."
            await load()
        } catch {
            note = nil
            self.error = error.localizedDescription
        }
    }

    private func disconnect() async {
        guard let connection else { return }
        do {
            try await model.api.postVoid("integrations/\(connection.id)/disconnect", body: EmptyMacJSON())
            self.connection = nil
            secretOnce = nil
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
        // Every choice takes the card off the list, so drop it now and put just that card back if the server says no.
        guard let index = candidates.firstIndex(where: { $0.id == id }) else { return }
        let removed = candidates.remove(at: index)
        do {
            try await model.api.postVoid(
                "integrations/candidates/\(id)/decide",
                body: DecideMacBody(action: action)
            )
            await model.reload()
        } catch {
            if !candidates.contains(where: { $0.id == id }) { candidates.insert(removed, at: min(index, candidates.count)) }
            self.error = error.localizedDescription
        }
    }
}

struct MacPendingSheet: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @Environment(\.dismiss) private var dismiss
    var onChange: () async -> Void
    @State private var meetings: [MacPendingMeeting] = []
    /// Notes show under every meeting unless turned off here; remembered between opens.
    @AppStorage("pendingNotesOpen") private var notesOpen = true
    /// Meetings flipped away from notesOpen one at a time.
    @State private var flippedNotes: Set<String> = []
    /// Meetings being read again; they refresh on their own a little later.
    @State private var rescanning: Set<String> = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pending").font(.body.weight(.semibold))
                Spacer()
                Button(notesOpen ? "Collapse all notes" : "Expand all notes") {
                    withAnimation(.easeOut(duration: 0.15)) {
                        notesOpen.toggle()
                        flippedNotes = []
                    }
                }
                .buttonStyle(.link)
                Button("Done") { dismiss() }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(palette.danger)
            }
            if loaded && meetings.isEmpty {
                Text("Nothing waiting.").foregroundStyle(palette.muted)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(MacPendingMeeting.byDay(meetings), id: \.id) { day in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(day.label)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(palette.muted)
                            ForEach(day.meetings) { meeting in
                                meetingSection(meeting)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .task { await load() }
    }

    @ViewBuilder private func meetingSection(_ meeting: MacPendingMeeting) -> some View {
        // One card per meeting: a header strip, then its follow-ups, maybes and notes inside.
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                if let time = meeting.timeLabel {
                    Text(time)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(palette.muted)
                }
                Text(meeting.title?.isEmpty == false ? meeting.title! : "Meeting")
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                if let source = macSource(meeting.provider), source != "Krisp" {
                    Text(source)
                        .font(.caption)
                        .foregroundStyle(palette.muted)
                }
                Spacer(minLength: 4)
                if let sourceId = meeting.sourceId {
                    if rescanning.contains(sourceId) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Re-scan") { Task { await rescan(sourceId) } }
                            .buttonStyle(.link)
                            .font(.caption)
                            .help("Read this meeting again for follow-ups, maybes and notes")
                    }
                    if !meeting.maybes.isEmpty || !meeting.notes.isEmpty {
                        Button("Hide") { Task { await finish(sourceId) } }
                            .buttonStyle(.link)
                            .font(.caption)
                            .help("Hide this meeting from Pending. Its notes stay saved.")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.ink.opacity(0.04))

            if let sourceId = meeting.sourceId, rescanning.contains(sourceId) {
                Text("Reading this meeting again. New items show here in about a minute.")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(meeting.candidates.enumerated()), id: \.element.id) { index, candidate in
                    if index > 0 { Divider().padding(.vertical, 10) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(candidate.publishedPreview.title)
                            .font(.body.weight(.medium))
                        MacFollowUpContext(candidate: candidate, me: model.user?.displayName, showSource: false)
                        if let next = candidate.publishedPreview.nextStep, !next.isEmpty {
                            Text(next)
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        MacReviewActions(addLabel: "Add") { action in Task { await decide(candidate.id, action) } }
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
                        MacMeetingLineRow(text: line, add: {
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
                                .font(.callout)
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
                            MacMeetingLineRow(text: line, add: {
                                Task { await addLine(sourceId, kind: "note", line) }
                            }, dismiss: nil)
                        }
                        .padding(.leading, 18)
                    }
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border))
    }

    private func showsNotes(_ sourceId: String) -> Bool {
        notesOpen != flippedNotes.contains(sourceId)
    }

    private func load() async {
        do {
            async let pending: [MacReviewCandidate] = model.api.get("integrations/candidates?pending=1")
            async let reviews: [MacMeetingReview] = model.api.get("integrations/meeting-review")
            let rows = try await pending.filter { ($0.reviewState ?? "pending") == "pending" }
            let lines = (try? await reviews) ?? []
            meetings = MacPendingMeeting.group(candidates: rows, reviews: lines)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    /// Runs a change with the list updated right away, and puts it back if the server says no.
    private func optimistic(_ change: (inout [MacPendingMeeting]) -> Void, _ call: () async throws -> Void) async {
        let before = meetings
        var next = meetings
        change(&next)
        meetings = next.filter { !$0.isEmpty }
        do {
            try await call()
            error = nil
            await model.refreshFollowUps()
            await onChange()
        } catch {
            meetings = before
            self.error = error.localizedDescription
        }
    }

    private func decide(_ id: String, _ action: String) async {
        await optimistic({ groups in
            for i in groups.indices { groups[i].candidates.removeAll { $0.id == id } }
        }, {
            try await model.api.postVoid("integrations/candidates/\(id)/decide", body: DecideMacBody(action: action))
        })
    }

    private func addLine(_ sourceId: String, kind: String, _ line: String) async {
        await optimistic({ groups in removeLine(&groups, sourceId, kind: kind, line) }, {
            try await model.api.postVoid(
                "integrations/meeting-review/\(sourceId)/add",
                body: MacMeetingLineBody(kind: kind, text: line)
            )
        })
    }

    private func dismissLine(_ sourceId: String, _ line: String) async {
        await optimistic({ groups in removeLine(&groups, sourceId, kind: "maybe", line) }, {
            try await model.api.postVoid(
                "integrations/meeting-review/\(sourceId)/dismiss",
                body: MacMeetingLineBody(kind: "maybe", text: line)
            )
        })
    }

    private func rescan(_ sourceId: String) async {
        rescanning.insert(sourceId)
        do {
            try await model.api.postVoid("integrations/meeting-review/\(sourceId)/rescan", body: EmptyMacJSON())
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
            try await model.api.postVoid("integrations/meeting-review/\(sourceId)/done", body: EmptyMacJSON())
        })
    }

    private func removeLine(_ groups: inout [MacPendingMeeting], _ sourceId: String, kind: String, _ line: String) {
        for i in groups.indices where groups[i].sourceId == sourceId {
            if kind == "maybe" { groups[i].maybes.removeAll { $0 == line } } else { groups[i].notes.removeAll { $0 == line } }
        }
    }
}

/// One maybe or note: the line, a quick Add, and for maybes a dismiss.
private struct MacMeetingLineRow: View {
    @Environment(\.macColors) private var palette
    let text: String
    let add: () -> Void
    let dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(text)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Add", action: add)
                .buttonStyle(MacReviewActionStyle(fill: MacReviewActions.add))
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.muted)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DiscoverMacResult: Decodable { let already: Bool? }
private struct EmptyMacJSON: Encodable {}
private struct ApiKeyMacBody: Encodable { let apiKey: String }
private struct DeliveryMacBody: Encodable {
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
private struct PauseMacBody: Encodable { let paused: Bool }

/// Days out for a new task's deadline. Nil is no deadline.
enum MacIntegrationDue {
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
struct MacIntegrationDefaults: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    let connection: MacIntegrationConnection
    let saved: () async -> Void
    @State private var buckets: [MacBucket] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
            Picker("Deadline", selection: Binding(
                get: { connection.defaultDueDays ?? -1 },
                set: { days in Task { await save(bucketId: connection.defaultBucketId, dueDays: days < 0 ? nil : days) } }
            )) {
                ForEach(MacIntegrationDue.choices) { choice in
                    Text(choice.label).tag(choice.days ?? -1)
                }
                if let days = connection.defaultDueDays, !MacIntegrationDue.choices.contains(where: { $0.days == days }) {
                    Text(MacIntegrationDue.label(days)).tag(days)
                }
            }
            Text("New tasks from here go to this bucket. The deadline counts from the day the task is added.")
                .font(.caption)
                .foregroundStyle(palette.muted)
            if let error {
                Text(error).font(.caption).foregroundStyle(palette.danger)
            }
        }
        .task {
            let all: [MacBucket] = (try? await model.api.get("buckets")) ?? []
            buckets = all.filter { $0.archivedAt == nil }.sorted { $0.sortOrder < $1.sortOrder }
        }
    }

    private func save(bucketId: String?, dueDays: Int?) async {
        do {
            let _: MacIntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: IntegrationDefaultsMacBody(defaultBucketId: bucketId, defaultDueDays: dueDays)
            )
            error = nil
            await saved()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Sends both keys, with null to clear.
private struct IntegrationDefaultsMacBody: Encodable {
    let defaultBucketId: String?
    let defaultDueDays: Int?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(defaultBucketId, forKey: .defaultBucketId)
        try c.encode(defaultDueDays, forKey: .defaultDueDays)
    }

    private enum CodingKeys: String, CodingKey { case defaultBucketId, defaultDueDays }
}

private struct MacFollowUpContext: View {
    @Environment(\.macColors) private var palette
    let candidate: MacReviewCandidate
    let me: String?
    /// Off inside Pending, where the meeting header already says where and when.
    var showSource = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let line = macFollowUpFor(owner: candidate.ownerName, speaker: candidate.evidence?.speaker, me: me) {
                Text(line)
                    .font(.subheadline.weight(.medium))
            }
            if showSource, let source = macSource(candidate.provider) {
                Text(macPendingWhen(source, candidate.startedAt))
                    .font(.caption)
                    .foregroundStyle(palette.muted)
            }
            let people = macNamedPeople(candidate.evidence?.people ?? []).filter { person in !(me.map { macNamesMatch(person, $0) } ?? false) }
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

private func macNamedPeople(_ names: [String]) -> [String] {
    var seen = Set<String>()
    return names.compactMap { raw in
        guard let name = macNamedPerson(raw) else { return nil }
        guard seen.insert(name.lowercased()).inserted else { return nil }
        return name
    }
}

private func macNamedPerson(_ raw: String?) -> String? {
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
private func macFollowUpFor(owner: String?, speaker: String?, me: String?) -> String? {
    let isMe: (String) -> Bool = { name in me.map { macNamesMatch(name, $0) } ?? false }
    let who = macNamedPerson(owner)
    let said = macNamedPerson(speaker).flatMap { isMe($0) ? nil : $0 }
    guard let who, !isMe(who) else {
        return said.map { "Said by \($0)" }
    }
    let lead = "For \(who)"
    if let said, !macNamesMatch(said, who) {
        return "\(lead) · said by \(said)"
    }
    return lead
}

private func macNamesMatch(_ a: String, _ b: String) -> Bool {
    let left = a.lowercased()
    let right = b.lowercased()
    return left == right || left.contains(right) || right.contains(left)
}

private func macPendingWhen(_ source: String, _ startedAt: String?) -> String {
    guard let startedAt, let date = ISO.date(startedAt) else { return source }
    return "\(source) · \(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))"
}

private func macSource(_ provider: String?) -> String? {
    switch provider {
    case "krisp": return "Krisp"
    case "gmail": return "Gmail"
    case "slack": return "Slack"
    case nil, "": return nil
    default: return provider
    }
}

struct MailboxConnect: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    let provider: String
    let title: String
    let blurb: String
    @State private var connection: MacIntegrationConnection?
    @State private var error: String?
    @State private var note: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.body.weight(.semibold))
            Text(blurb).font(.caption).foregroundStyle(palette.muted)
            if let connection {
                Picker("New follow-ups", selection: Binding(
                    get: { connection.delivery == "create" ? "create" : "pending" },
                    set: { value in Task { await setDelivery(value) } }
                )) {
                    Text("Send to pending").tag("pending")
                    Text("Always create").tag("create")
                }
                .pickerStyle(.segmented)
                MacIntegrationDefaults(connection: connection) { await load() }
                HStack {
                    Button(busy ? "Scanning…" : "Scan recent") { Task { await scan() } }
                        .disabled(busy)
                    Button("Disconnect") { Task { await disconnect() } }
                }
                if let note { Text(note).font(.caption).foregroundStyle(palette.muted) }
            } else {
                Button(busy ? "Opening…" : "Connect \(title)") { Task { await connect() } }
                    .disabled(busy)
            }
            if let error { Text(error).font(.caption).foregroundStyle(palette.danger) }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            let rows: [MacIntegrationConnection] = try await model.api.get("integrations")
            connection = rows.first { $0.provider == provider && $0.health != "disconnected" }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func connect() async {
        busy = true
        defer { busy = false }
        do {
            try await MacInboxOAuth.start(provider: provider, api: model.api)
            await load()
            note = "Connected. Scan when you want drafts."
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func setDelivery(_ value: String) async {
        guard let connection else { return }
        let create = value == "create"
        do {
            let _: MacIntegrationConnection = try await model.api.patch(
                "integrations/\(connection.id)",
                body: DeliveryMacBody(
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
            let _: DiscoverMacResult = try await model.api.post("integrations/\(connection.id)/discover", body: EmptyMacJSON())
            note = "Looking through recent messages. Drafts show in Pending."
        } catch {
            note = nil
            self.error = error.localizedDescription
        }
    }

    private func disconnect() async {
        guard let connection else { return }
        do {
            try await model.api.postVoid("integrations/\(connection.id)/disconnect", body: EmptyMacJSON())
            self.connection = nil
            note = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private enum MacInboxOAuth {
    private static var session: ASWebAuthenticationSession?
    private static let anchor = MacInboxAnchor()

    static func start(provider: String, api: MacAPI) async throws {
        struct Start: Decodable { let url: String }
        let start: Start = try await api.get("integrations/oauth/\(provider)/start")
        guard let url = URL(string: start.url) else { throw MacAPIError.message("Could not open \(provider).") }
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
                let items = URLComponents(url: callback ?? URL(string: "taskr://oauth")!, resolvingAgainstBaseURL: false)?.queryItems
                if items?.first(where: { $0.name == "ok" })?.value == "1" {
                    cont.resume()
                } else {
                    let message = items?.first(where: { $0.name == "error" })?.value?.replacingOccurrences(of: "+", with: " ")
                    cont.resume(throwing: MacAPIError.message(message ?? "The sign-in did not finish."))
                }
            }
            session.presentationContextProvider = anchor
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() {
                cont.resume(throwing: MacAPIError.message("Could not open the sign-in."))
            }
        }
    }
}

private final class MacInboxAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
    }
}
private struct DecideMacBody: Encodable { let action: String }

/// Add / Completed / Keep private / Dismiss, each in its own color.
private struct MacReviewActions: View {
    let addLabel: String
    let decide: (String) -> Void

    var body: some View {
        // One row when it fits; two rows in a narrow window instead of squeezing.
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
        Button(addLabel) { decide("publish") }
            .buttonStyle(MacReviewActionStyle(fill: Self.add))
        Button("Completed") { decide("complete") }
            .buttonStyle(MacReviewActionStyle(fill: Self.completed))
    }

    @ViewBuilder private var secondary: some View {
        Button("Keep private") { decide("keep_restricted") }
            .buttonStyle(MacReviewActionStyle(fill: Self.keepPrivate))
        Button("Dismiss") { decide("dismiss") }
            .buttonStyle(MacReviewActionStyle(fill: Self.dismiss))
    }

    // Fixed colors, dark enough that white text stays readable on every theme.
    static let add = Color(red: 0.145, green: 0.388, blue: 0.922)          // #2563EB blue
    static let completed = Color(red: 0.082, green: 0.502, blue: 0.239)    // #15803D green
    static let keepPrivate = Color(red: 0.486, green: 0.227, blue: 0.929)  // #7C3AED purple
    static let dismiss = Color(red: 0.725, green: 0.110, blue: 0.110)      // #B91C1C red
}

/// Filled pill with white text, so the label never inherits a dark ink color.
private struct MacReviewActionStyle: ButtonStyle {
    let fill: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline)
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.vertical, 4)
            .padding(.horizontal, 10)
            .background(fill.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
            .contentShape(Capsule())
    }
}
