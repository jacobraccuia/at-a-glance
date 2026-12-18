import SwiftUI
import UIKit
import UserNotifications

struct AccountView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var recentOpen = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(model.user?.isGuest == true ? "Guest" : (model.user?.displayName ?? ""))
                        .foregroundStyle(palette.muted)
                    Picker("Look", selection: $model.paletteChoice) {
                        ForEach(PaletteChoice.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    if model.paletteChoice == .auto {
                        Picker("Sky", selection: $model.skyStyle) {
                            ForEach(SkyStyle.allCases) { style in
                                Text(style.label).tag(style)
                            }
                        }
                        Toggle("Follow the weather", isOn: $model.weatherSkyOn)
                    }
                    Picker("Home", selection: $model.homeView) {
                        Text("Today").tag(BoardView.today)
                        Text("Everything").tag(BoardView.all)
                    }
                }

                Section {
                    NavigationLink("Feedback") { FeedbackView() }
                    NavigationLink("Integrations") { IntegrationsSettings() }
                    NavigationLink("Notifications") { NotificationsSettings() }
                    NavigationLink("Buckets") { BucketsSettings() }
                    NavigationLink("Assistant") { AssistantSettings() }
                    Button {
                        recentOpen = true
                    } label: {
                        Label("Recent", systemImage: "clock.arrow.circlepath")
                    }
                } footer: {
                    Text("Swipe moves, archives, and deletes. Put back sends the task where it was.")
                }

                Section {
                    Button(model.user?.isGuest == true ? "End guest" : "Log out", role: .destructive) {
                        Task { await model.logout() }
                    }
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $recentOpen) {
            RecentMovesSheet { }
                .environmentObject(model)
                .environment(\.palette, palette)
        }
    }
}

private struct IntegrationsSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            NavigationLink("Meetings") {
                MeetingsView()
                    .environmentObject(model)
            }
            NavigationLink("Gmail") {
                InboxConnect(provider: "gmail", title: "Gmail", blurb: "Mail you receive can become a draft. Nothing is a task until you add it.")
                    .environmentObject(model)
            }
            NavigationLink("Slack") {
                InboxConnect(provider: "slack", title: "Slack", blurb: "Messages sent to you can become a draft. Nothing is a task until you add it.")
                    .environmentObject(model)
            }
        }
        .navigationTitle("Integrations")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct NotificationsSettings: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @State private var nudgeDenied = false
    @State private var nudgeTime = MorningNudge.timeDate
    @State private var dueLead = DueAlerts.leadMinutes
    @State private var defaultOn = DueAlerts.defaultMinutes != nil
    @State private var defaultTime = DueAlerts.defaultTimeDate
    @State private var calendarOn = TaskrCalendar.enabled
    @State private var calendarDenied = false

    var body: some View {
        List {
            Section("Morning") {
                Toggle("One nudge", isOn: Binding(
                    get: { MorningNudge.enabled },
                    set: { on in
                        MorningNudge.enabled = on
                        Task { await applyNudge(on) }
                    }
                ))
                DatePicker("Time", selection: $nudgeTime, displayedComponents: .hourAndMinute)
                Text("One note if Today has something. Quiet if the day is empty, or if you already opened the app. The widget stays either way.")
                    .font(.footnote)
                    .foregroundStyle(palette.muted)
                if nudgeDenied {
                    Text("Notifications are off in Settings.")
                        .font(.footnote)
                        .foregroundStyle(palette.danger)
                }
            }

            Section("Alerts") {
                Toggle("Timed alerts", isOn: Binding(
                    get: { DueAlerts.enabled },
                    set: { on in
                        DueAlerts.enabled = on
                        Task { await applyDue(on) }
                    }
                ))
                Picker("Notify", selection: $dueLead) {
                    ForEach(DueAlerts.leadChoices) { choice in
                        Text(choice.label).tag(choice.minutes)
                    }
                }
                Toggle("Default time for a date", isOn: $defaultOn)
                if defaultOn {
                    DatePicker("At", selection: $defaultTime, displayedComponents: .hourAndMinute)
                }
                Toggle("Taskr calendar", isOn: $calendarOn)
                Text("A time of day on a task gets an alert at that time and a calendar event. A date with no time gets an alert at the default time, 9:00 until you change it. Hold the alert to snooze it or mark it done. The task still shows the day only. Calendar changes stay in Calendar.")
                    .font(.footnote)
                    .foregroundStyle(palette.muted)
                if nudgeDenied {
                    Text("Notifications are off in Settings.")
                        .font(.footnote)
                        .foregroundStyle(palette.danger)
                }
                if calendarDenied {
                    Text("Calendar access is off in Settings.")
                        .font(.footnote)
                        .foregroundStyle(palette.danger)
                }
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            nudgeDenied = settings.authorizationStatus == .denied
            calendarDenied = TaskrCalendar.isDenied
        }
        .onChange(of: nudgeTime) { _, date in
            MorningNudge.minutesFromMidnight = MorningNudge.minutes(from: date)
            Task { await TodayGlance.refresh(api: model.api, accentHex: model.accentHex) }
        }
        .onChange(of: dueLead) { _, minutes in
            DueAlerts.leadMinutes = minutes
            Task { await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone) }
        }
        .onChange(of: defaultOn) { _, on in
            if on {
                DueAlerts.defaultMinutes = DueAlerts.defaultMinutes ?? DueAlerts.dayDefaultMinutes
                defaultTime = DueAlerts.defaultTimeDate
            } else {
                DueAlerts.defaultMinutes = nil
            }
            Task { await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone) }
        }
        .onChange(of: defaultTime) { _, date in
            guard defaultOn else { return }
            DueAlerts.defaultMinutes = DueAlerts.minutes(from: date)
            Task { await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone) }
        }
        .onChange(of: calendarOn) { _, on in
            TaskrCalendar.enabled = on
            Task { await applyCalendar() }
        }
    }

    private func applyNudge(_ on: Bool) async {
        if on {
            let ok = await MorningNudge.requestPermission()
            nudgeDenied = !ok
        }
        await TodayGlance.refresh(api: model.api, accentHex: model.accentHex)
    }

    private func applyDue(_ on: Bool) async {
        if on {
            let ok = await MorningNudge.requestPermission()
            nudgeDenied = !ok
        }
        await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone)
    }

    private func applyCalendar() async {
        await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone)
        calendarDenied = TaskrCalendar.isDenied
    }
}

private struct BucketsSettings: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @State private var buckets: [Bucket] = []
    @State private var newName = ""
    @State private var newColor = Color(red: 0.30, green: 0.62, blue: 0.44)
    @State private var error: String?
    @State private var deleteTarget: Bucket?

    var body: some View {
        List {
            Section {
                ForEach(buckets) { bucket in
                    BucketRenameRow(bucket: bucket, onRename: { name in
                        await rename(bucket, name: name)
                    }, onColor: { color in
                        await recolor(bucket, color: color)
                    })
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !bucket.isDefault {
                            Button("Delete", role: .destructive) { deleteTarget = bucket }
                            Button(bucket.archivedAt == nil ? "Archive" : "Unarchive") {
                                Task { await setArchived(bucket, archived: bucket.archivedAt == nil) }
                            }
                            .tint(bucket.archivedAt == nil ? .orange : palette.accent)
                        }
                    }
                }
                HStack {
                    TextField("New bucket", text: $newName)
                    ColorPicker("Color", selection: $newColor, supportsOpacity: false)
                        .labelsHidden()
                    Button("Add") { Task { await createBucket() } }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let error {
                Text(error).foregroundStyle(palette.danger).font(.footnote)
            }
        }
        .navigationTitle("Buckets")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("Delete this bucket?", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let bucket = deleteTarget { Task { await remove(bucket) } }
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("Tasks stay. They just won’t be in \(deleteTarget?.name ?? "this bucket").")
        }
    }

    private func load() async {
        buckets = (try? await model.api.get("buckets?includeArchived=true")) ?? []
    }

    private func createBucket() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        struct Body: Encodable { let name: String; let color: String }
        do {
            let _: Bucket = try await model.api.post("buckets", body: Body(name: name, color: newColor.hexRGB))
            newName = ""
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func rename(_ bucket: Bucket, name: String) async {
        let next = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty, next != bucket.name else { return }
        struct Body: Encodable { let name: String }
        do {
            let _: Bucket = try await model.api.patch("buckets/\(bucket.id)", body: Body(name: next))
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func setArchived(_ bucket: Bucket, archived: Bool) async {
        let path = archived ? "buckets/\(bucket.id)/archive" : "buckets/\(bucket.id)/unarchive"
        try? await model.api.postVoid(path)
        model.boardRevision += 1
        await load()
    }

    private func recolor(_ bucket: Bucket, color: Color) async {
        let hex = color.hexRGB
        guard hex.caseInsensitiveCompare(bucket.color ?? "") != .orderedSame else { return }
        struct Body: Encodable { let color: String }
        do {
            let _: Bucket = try await model.api.patch("buckets/\(bucket.id)", body: Body(color: hex))
            model.boardRevision += 1
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove(_ bucket: Bucket) async {
        deleteTarget = nil
        do {
            try await model.api.delete("buckets/\(bucket.id)")
            model.boardRevision += 1
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct AssistantSettings: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @State private var assistantChoices = AssistantChoice.builtin
    @State private var personalityId = "puck"
    @State private var focus = "both"
    @State private var savedFocus = "task"
    @State private var focusReady = false
    @State private var memories: [MemoryRow] = []
    @State private var voiceUsage: UsageRow?
    @State private var personalityError: String?
    @State private var chatsCleared = false
    @State private var confirmChats = false
    @State private var learned: [LearnedRow] = []

    var body: some View {
        List {
            Section {
                ForEach(assistantChoices) { choice in
                    Button {
                        Task { await choosePersonality(choice.id) }
                    } label: {
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: PersonalityMark.symbol(for: choice.name))
                                .font(.body)
                                .frame(width: 24, height: 24)
                                .foregroundStyle(palette.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(choice.name).foregroundStyle(palette.ink)
                                Text(choice.description)
                                    .font(.caption)
                                    .foregroundStyle(palette.muted)
                            }
                            Spacer(minLength: 8)
                            if personalityId == choice.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(palette.accent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                Picker("Focus", selection: $focus) {
                    Text("Tasks").tag("task")
                    Text("Both").tag("both")
                    Text("Chat").tag("chat")
                }
                .pickerStyle(.segmented)
                Text("Both is the default: capture tasks and answer questions. Tasks stays list-only. Chat leans conversational. She stays an assistant, not a therapist.")
                    .font(.footnote)
                    .foregroundStyle(palette.muted)
                if let personalityError {
                    Text(personalityError).font(.footnote).foregroundStyle(palette.danger)
                }
                if let voiceUsage {
                    Text("Voice this month: $\(String(format: "%.2f", voiceUsage.estimatedUsd)) of $\(Int(voiceUsage.budgetUsd))\(voiceUsage.warning ? " — over the soft budget." : ".")")
                        .font(.footnote)
                        .foregroundStyle(palette.muted)
                }
                ForEach(memories) { memory in
                    HStack {
                        Text("\(memory.text) (\(memory.source))")
                        Spacer()
                        Button("Delete") {
                            Task { await removeMemory(memory.id) }
                        }
                        .font(.caption)
                    }
                }
                if !memories.isEmpty {
                    Button("Delete all memory", role: .destructive) {
                        Task { await clearMemory() }
                    }
                }
            }
            Section {
                if learned.isEmpty {
                    Text("Nothing yet.").foregroundStyle(palette.muted)
                }
                ForEach(learned) { row in
                    HStack {
                        Text(row.text)
                        Spacer()
                        Button("Forget") { Task { await forget(row) } }
                            .font(.caption)
                    }
                }
            } header: {
                Text("What I've learned")
            } footer: {
                Text("From your own corrections. Anything you say outright wins.")
            }
            Section {
                Button(chatsCleared ? "Chats deleted" : "Delete all chats", role: .destructive) {
                    confirmChats = true
                }
                .disabled(chatsCleared)
            } footer: {
                Text("What you and the assistant said, typed or spoken. Audio is never kept. Memory stays unless you delete it.")
            }
        }
        .confirmationDialog("Delete every chat?", isPresented: $confirmChats, titleVisibility: .visible) {
            Button("Delete all chats", role: .destructive) { Task { await clearChats() } }
        }
        .navigationTitle("Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: focus) { _, value in
            guard focusReady, value != savedFocus else { return }
            Task { await saveFocus(value) }
        }
    }

    private func load() async {
        if let remote: [AssistantChoice] = try? await model.api.get("assistant/personalities"), !remote.isEmpty {
            assistantChoices = remote
        }
        memories = (try? await model.api.get("assistant/memory")) ?? []
        learned = (try? await model.api.get("assistant/learned")) ?? []
        voiceUsage = try? await model.api.get("assistant/live/usage")
        let me: MePersonality? = try? await model.api.get("auth/me")
        if let id = me?.personalityId { personalityId = id }
        if let saved = me?.assistantFocus, saved == "chat" || saved == "both" || saved == "task" {
            savedFocus = saved
            focus = saved
        }
        focusReady = true
    }

    private func saveFocus(_ value: String) async {
        personalityError = nil
        do {
            let _: FocusBody = try await model.api.patch("assistant/focus", body: FocusBody(focus: value))
            savedFocus = value
        } catch {
            personalityError = "That focus needs a server update before Puck uses it."
        }
    }

    private func choosePersonality(_ id: String) async {
        let previous = personalityId
        personalityId = id
        personalityError = nil
        do {
            let _: MePersonality = try await model.api.patch("assistant/personality", body: PersonalityBody(id: id))
        } catch {
            personalityId = previous
            personalityError = error.localizedDescription
        }
    }

    private func removeMemory(_ id: String) async {
        try? await model.api.delete("assistant/memory/\(id)")
        memories.removeAll { $0.id == id }
    }

    private func clearMemory() async {
        try? await model.api.delete("assistant/memory")
        memories = []
    }

    private func clearChats() async {
        do {
            try await model.api.delete("assistant/live/conversations")
            chatsCleared = true
        } catch {
            personalityError = error.localizedDescription
        }
    }

    private func forget(_ row: LearnedRow) async {
        try? await model.api.delete("assistant/learned/\(row.kind)/\(row.id)")
        learned.removeAll { $0.id == row.id }
    }
}

private struct LearnedRow: Decodable, Identifiable {
    let id: String
    let kind: String
    let text: String
}

private struct BucketRenameRow: View {
    let bucket: Bucket
    var onRename: (String) async -> Void
    var onColor: (Color) async -> Void
    @State private var name: String
    @State private var color: Color
    @State private var colorSave: Task<Void, Never>?

    init(bucket: Bucket, onRename: @escaping (String) async -> Void, onColor: @escaping (Color) async -> Void) {
        self.bucket = bucket
        self.onRename = onRename
        self.onColor = onColor
        _name = State(initialValue: bucket.name)
        _color = State(initialValue: Color(hex: bucket.color) ?? .gray)
    }

    var body: some View {
        HStack(spacing: 12) {
            ColorPicker("Color", selection: $color, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 36, height: 36)
            TextField("Name", text: $name)
                .onSubmit { Task { await onRename(name) } }
        }
        .onChange(of: color) { _, next in
            colorSave?.cancel()
            colorSave = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                await onColor(next)
            }
        }
    }
}

private extension Color {
    init?(hex: String?) {
        guard var raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasPrefix("#") { raw.removeFirst() }
        guard raw.count == 6, let value = Int(raw, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    var hexRGB: String {
        let ui = UIColor(self)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: nil)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

private struct AssistantChoice: Decodable, Identifiable {
    let id: String
    let name: String
    let description: String

    static let builtin: [AssistantChoice] = [
        AssistantChoice(id: "puck", name: "Puck", description: "A mischievous companion for everyday chaos."),
        AssistantChoice(id: "atlas", name: "Atlas", description: "Calm, grounded, and direct."),
        AssistantChoice(id: "sage", name: "Sage", description: "Patient and reflective."),
        AssistantChoice(id: "mercury", name: "Mercury", description: "Energetic and practical about next steps."),
        AssistantChoice(id: "logos", name: "Logos", description: "A precise command interface."),
    ]
}

private struct MemoryRow: Decodable, Identifiable {
    let id: String
    let text: String
    let source: String
}

private struct UsageRow: Decodable {
    let estimatedUsd: Double
    let budgetUsd: Double
    let warning: Bool
}

private struct PersonalityBody: Encodable {
    let id: String
}

private struct FocusBody: Codable {
    let focus: String
}

private struct MePersonality: Decodable {
    let personalityId: String?
    let assistantFocus: String?
}
