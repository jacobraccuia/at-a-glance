import SwiftUI
import UIKit
import UserNotifications

struct AccountView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @State private var buckets: [Bucket] = []
    @State private var newName = ""
    @State private var newColor = Color(red: 0.30, green: 0.62, blue: 0.44)
    @State private var error: String?
    @State private var nudgeDenied = false
    @State private var nudgeTime = MorningNudge.timeDate
    @State private var dueLead = DueAlerts.leadMinutes
    @State private var defaultOn = DueAlerts.defaultMinutes != nil
    @State private var defaultTime = DueAlerts.defaultTimeDate
    @State private var calendarOn = TaskrCalendar.enabled
    @State private var calendarDenied = false
    @State private var assistantChoices = AssistantChoice.builtin
    @State private var personalityId = "puck"
    @State private var focus = "both"
    @State private var savedFocus = "task"
    @State private var focusReady = false
    @State private var memories: [MemoryRow] = []
    @State private var voiceUsage: UsageRow?
    @State private var personalityError: String?
    @State private var recentOpen = false

    var body: some View {
        List {
            Section {
                Button {
                    recentOpen = true
                } label: {
                    Label("Recent", systemImage: "clock.arrow.circlepath")
                }
            } footer: {
                Text("Swipe moves, archives, and deletes. Put back sends the task where it was.")
            }

            Section {
                Text(model.user?.isGuest == true ? "Guest" : (model.user?.displayName ?? ""))
                    .foregroundStyle(palette.muted)
                Picker("Look", selection: $model.paletteChoice) {
                    ForEach(PaletteChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                Picker("Home", selection: $model.homeView) {
                    Text("Today").tag(BoardView.today)
                    Text("Everything").tag(BoardView.all)
                }
            } header: {
                Text("Account")
            }

            Section("Integrations") {
                NavigationLink("Meetings") {
                    MeetingsView()
                        .environmentObject(model)
                }
            }

            Section("Buckets") {
                ForEach(buckets) { bucket in
                    BucketRenameRow(bucket: bucket, onRename: { name in
                        await rename(bucket, name: name)
                    }) {
                        if bucket.isDefault {
                            EmptyView()
                        } else if bucket.archivedAt == nil {
                            Button("Archive") { Task { await setArchived(bucket, archived: true) } }
                                .font(.caption)
                        } else {
                            Button("Unarchive") { Task { await setArchived(bucket, archived: false) } }
                                .font(.caption)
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

            Section("Assistant") {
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
                Text("A clock on a task gets an alert and a calendar event. A date with no clock stays quiet unless a default time is on. The task still shows the day only. Calendar changes stay in Calendar.")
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

            if let error {
                Text(error).foregroundStyle(palette.danger).font(.footnote)
            }

            Section {
                Button(model.user?.isGuest == true ? "End guest" : "Log out", role: .destructive) {
                    Task { await model.logout() }
                }
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: 200)
        }
        .sheet(isPresented: $recentOpen) {
            RecentMovesSheet { }
                .environmentObject(model)
                .environment(\.palette, palette)
        }
        .task { await load() }
        .onChange(of: focus) { _, value in
            guard focusReady, value != savedFocus else { return }
            Task { await saveFocus(value) }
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
                DueAlerts.defaultMinutes = DueAlerts.defaultMinutes ?? 15 * 60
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

    private func load() async {
        buckets = (try? await model.api.get("buckets?includeArchived=true")) ?? []
        if let remote: [AssistantChoice] = try? await model.api.get("assistant/personalities"), !remote.isEmpty {
            assistantChoices = remote
        }
        memories = (try? await model.api.get("assistant/memory")) ?? []
        voiceUsage = try? await model.api.get("assistant/live/usage")
        let me: MePersonality? = try? await model.api.get("auth/me")
        if let id = me?.personalityId { personalityId = id }
        if let saved = me?.assistantFocus, saved == "chat" || saved == "both" || saved == "task" {
            savedFocus = saved
            focus = saved
        }
        focusReady = true
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        nudgeDenied = settings.authorizationStatus == .denied
        calendarDenied = TaskrCalendar.isDenied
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
        await load()
    }
}

private struct BucketRenameRow<Trailing: View>: View {
    let bucket: Bucket
    var onRename: (String) async -> Void
    @ViewBuilder var trailing: () -> Trailing
    @State private var name: String

    init(bucket: Bucket, onRename: @escaping (String) async -> Void, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.bucket = bucket
        self.onRename = onRename
        self.trailing = trailing
        _name = State(initialValue: bucket.name)
    }

    var body: some View {
        HStack {
            Circle()
                .fill(Color(hex: bucket.color) ?? .gray)
                .frame(width: 10, height: 10)
            TextField("Name", text: $name)
                .onSubmit { Task { await onRename(name) } }
            trailing()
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
