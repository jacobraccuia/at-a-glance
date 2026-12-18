import AppKit
import SwiftUI

struct MacAccount: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    var onClose: () -> Void = {}
    @State private var buckets: [MacBucket] = []
    @State private var newName = ""
    @State private var newColor = Color(red: 0.30, green: 0.62, blue: 0.44)
    @State private var choices = MacAssistant.builtin
    @State private var personalityId = "puck"
    @State private var focus = "task"
    @State private var savedFocus = "task"
    @State private var focusReady = false
    @State private var memories: [MacMemory] = []
    @State private var chatsCleared = false
    @State private var confirmChats = false
    @State private var learned: [MacLearned] = []
    @State private var usage: MacUsage?
    @State private var error: String?
    @State private var deleteTarget: MacBucket?
    @State private var feedbackOpen = false
    @AppStorage(WeatherWatch.enabledKey) private var weatherSkyOn = true
    @State private var colorSave: Task<Void, Never>?

    var body: some View {
        if feedbackOpen {
            MacFeedback(onClose: { feedbackOpen = false })
                .environmentObject(model)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background { MacSky(palette: palette) }
        } else {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    onClose()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                Spacer()
                Text("Account").font(.body.weight(.semibold))
                Spacer()
                Color.clear.frame(width: 52, height: 1)
            }
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(model.user?.isGuest == true ? "Guest" : (model.user?.displayName ?? ""))
                        .foregroundStyle(palette.muted)
                    section("Look") {
                        Picker("Colors", selection: lookBase) {
                            Text("Auto").tag("auto")
                            Text("Night").tag("night")
                            Text("Clear").tag("clear")
                            Text("Warm").tag("warm")
                            Text("Dusk").tag("dusk")
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: model.look) { _, _ in model.noteLookChange() }
                        if LookCode.skyStyle(model.look) != nil {
                            Picker("Sky", selection: skyStyle) {
                                ForEach(SkyStyle.allCases) { style in
                                    Text(style.label).tag(style)
                                }
                            }
                            .pickerStyle(.segmented)
                            Toggle("Follow the weather", isOn: $weatherSkyOn)
                            Text("Auto is a sky that moves a little every few minutes, all day and all night. Following the weather adds a light tint for clouds, rain or snow, using your location.")
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        Picker("Home", selection: $model.home) {
                            Text("Today").tag("today")
                            Text("Everything").tag("all")
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: model.home) { _, _ in model.noteHomeChange() }
                    }
                    MacNotifications()
                    section("Buckets") {
                        ForEach(buckets) { bucket in
                            HStack {
                                ColorPicker("Color", selection: colorBinding(bucket), supportsOpacity: false)
                                    .labelsHidden()
                                    .frame(width: 28, height: 28)
                                TextField("Name", text: nameBinding(bucket))
                                    .textFieldStyle(.plain)
                                    .onSubmit {
                                        let current = buckets.first { $0.id == bucket.id }?.name ?? bucket.name
                                        Task { await rename(bucket, name: current) }
                                    }
                                if !bucket.isDefault {
                                    Menu {
                                        Button(bucket.archivedAt == nil ? "Archive" : "Unarchive") {
                                            Task { await setArchived(bucket, archived: bucket.archivedAt == nil) }
                                        }
                                        Button("Delete", role: .destructive) { deleteTarget = bucket }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .frame(width: 28, height: 28)
                                    }
                                    .menuStyle(.borderlessButton)
                                    .frame(width: 28)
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
                    Button {
                        feedbackOpen = true
                    } label: {
                        HStack {
                            Text("Feedback").font(.body.weight(.semibold)).foregroundStyle(palette.ink)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(palette.muted)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
                    }
                    .buttonStyle(.plain)
                    section("Integrations") {
                        MacMeetings()
                            .environmentObject(model)
                        MailboxConnect(provider: "gmail", title: "Gmail", blurb: "Mail you receive can become a draft.")
                            .environmentObject(model)
                        MailboxConnect(provider: "slack", title: "Slack", blurb: "Messages sent to you can become a draft.")
                            .environmentObject(model)
                    }
                    section("Assistant") {
                        ForEach(choices) { choice in
                            Button {
                                Task { await choose(choice.id) }
                            } label: {
                                HStack {
                                    Image(systemName: symbol(choice.name))
                                        .foregroundStyle(palette.accent)
                                        .frame(width: 22)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(choice.name).foregroundStyle(palette.ink)
                                        Text(choice.description).font(.caption).foregroundStyle(palette.muted)
                                    }
                                    Spacer()
                                    if personalityId == choice.id {
                                        Image(systemName: "checkmark").foregroundStyle(palette.accent)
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
                        .onChange(of: focus) { _, value in
                            guard focusReady, value != savedFocus else { return }
                            Task { await saveFocus(value) }
                        }
                        Text("Tasks keeps her on the list. Chat lets her talk more.")
                            .font(.caption)
                            .foregroundStyle(palette.muted)
                        if let usage {
                            Text("Voice this month: $\(String(format: "%.2f", usage.estimatedUsd)) of $\(Int(usage.budgetUsd))\(usage.warning ? " — over the soft budget." : ".")")
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        ForEach(memories) { memory in
                            HStack {
                                Text("\(memory.text) (\(memory.source))")
                                    .font(.caption)
                                Spacer()
                                Button("Delete") { Task { await removeMemory(memory.id) } }
                                    .font(.caption)
                            }
                        }
                        if !memories.isEmpty {
                            Button("Delete all memory", role: .destructive) {
                                Task { await clearMemory() }
                            }
                        }
                        Text("What I've learned").font(.caption.weight(.semibold))
                        if learned.isEmpty {
                            Text("Nothing yet. It learns from your corrections.")
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        ForEach(learned) { row in
                            HStack {
                                Text(row.text).font(.caption)
                                Spacer()
                                Button("Forget") { Task { await forget(row) } }
                                    .font(.caption)
                            }
                        }
                        Button(chatsCleared ? "Chats deleted" : "Delete all chats", role: .destructive) {
                            confirmChats = true
                        }
                        .disabled(chatsCleared)
                        .confirmationDialog("Delete every chat?", isPresented: $confirmChats) {
                            Button("Delete all chats", role: .destructive) { Task { await clearChats() } }
                        } message: {
                            Text("What you and the assistant said, typed or spoken. Memory stays unless you delete it.")
                        }
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(palette.danger)
                    }
                    Button(model.user?.isGuest == true ? "End guest" : "Log out", role: .destructive) {
                        Task {
                            await model.logout()
                            onClose()
                        }
                    }
                }
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { MacSky(palette: palette) }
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
    }

    private func load() async {
        buckets = (try? await model.api.get("buckets?includeArchived=true")) ?? []
        if let remote: [MacAssistant] = try? await model.api.get("assistant/personalities"), !remote.isEmpty {
            choices = remote
        }
        memories = (try? await model.api.get("assistant/memory")) ?? []
        learned = (try? await model.api.get("assistant/learned")) ?? []
        usage = try? await model.api.get("assistant/live/usage")
        if let me: MacUser = try? await model.api.get("auth/me") {
            if let id = me.personalityId { personalityId = id }
            if let saved = me.assistantFocus, saved == "chat" || saved == "both" || saved == "task" {
                savedFocus = saved
                focus = saved
            }
        }
        focusReady = true
    }

    private func createBucket() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        struct Body: Encodable { let name: String; let color: String }
        do {
            let _: MacBucket = try await model.api.post("buckets", body: Body(name: name, color: newColor.hexRGB))
            newName = ""
            await load()
            await model.reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func rename(_ bucket: MacBucket, name: String) async {
        let next = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty, next != bucket.name else { return }
        struct Body: Encodable { let name: String }
        do {
            let _: MacBucket = try await model.api.patch("buckets/\(bucket.id)", body: Body(name: next))
            await load()
            await model.reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func recolor(_ bucket: MacBucket, color: Color) async {
        let hex = color.hexRGB
        guard hex.caseInsensitiveCompare(bucket.color ?? "") != .orderedSame else { return }
        struct Body: Encodable { let color: String }
        do {
            let _: MacBucket = try await model.api.patch("buckets/\(bucket.id)", body: Body(color: hex))
            if let index = buckets.firstIndex(where: { $0.id == bucket.id }) {
                buckets[index].color = hex
            }
            await model.reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove(_ bucket: MacBucket) async {
        deleteTarget = nil
        do {
            try await model.api.delete("buckets/\(bucket.id)")
            await load()
            await model.reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Auto stands for every moving-sky code; the rest are themselves.
    private var lookBase: Binding<String> {
        Binding(
            get: { LookCode.skyStyle(model.look) != nil ? "auto" : model.look },
            set: { next in
                guard next != (LookCode.skyStyle(model.look) != nil ? "auto" : model.look) else { return }
                model.look = next
            }
        )
    }

    private var skyStyle: Binding<SkyStyle> {
        Binding(
            get: { LookCode.skyStyle(model.look) ?? .dark },
            set: { model.look = LookCode.code(for: $0) }
        )
    }

    private func colorBinding(_ bucket: MacBucket) -> Binding<Color> {
        Binding(
            get: { Color(hex: buckets.first { $0.id == bucket.id }?.color ?? bucket.color) ?? palette.muted },
            set: { next in
                colorSave?.cancel()
                colorSave = Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    await recolor(bucket, color: next)
                }
            }
        )
    }

    private func setArchived(_ bucket: MacBucket, archived: Bool) async {
        let path = archived ? "buckets/\(bucket.id)/archive" : "buckets/\(bucket.id)/unarchive"
        try? await model.api.postVoid(path)
        await load()
        await model.reload()
    }

    private func choose(_ id: String) async {
        let previous = personalityId
        personalityId = id
        struct Body: Encodable { let id: String }
        struct Saved: Decodable { let personalityId: String? }
        do {
            let _: Saved = try await model.api.patch("assistant/personality", body: Body(id: id))
            error = nil
        } catch {
            personalityId = previous
            self.error = error.localizedDescription
        }
    }

    private func saveFocus(_ value: String) async {
        struct Body: Encodable { let focus: String }
        do {
            let _: FocusEcho = try await model.api.patch("assistant/focus", body: Body(focus: value))
            savedFocus = value
            error = nil
        } catch {
            focus = savedFocus
            self.error = error.localizedDescription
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

    private func forget(_ row: MacLearned) async {
        try? await model.api.delete("assistant/learned/\(row.kind)/\(row.id)")
        learned.removeAll { $0.id == row.id }
    }

    private func clearChats() async {
        do {
            try await model.api.delete("assistant/live/conversations")
            chatsCleared = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func nameBinding(_ bucket: MacBucket) -> Binding<String> {
        Binding(
            get: { buckets.first { $0.id == bucket.id }?.name ?? bucket.name },
            set: { value in
                if let index = buckets.firstIndex(where: { $0.id == bucket.id }) {
                    buckets[index].name = value
                }
            }
        )
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.body.weight(.semibold))
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
    }

    private func symbol(_ name: String) -> String {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "atlas": return "mountain.2"
        case "sage": return "book.closed"
        case "mercury": return "bolt"
        case "logos": return "text.alignleft"
        default: return "sparkles"
        }
    }
}

private struct MacNotifications: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @State private var nudgeOn = MacAlerts.nudgeEnabled
    @State private var nudgeTime = MacAlerts.nudgeTimeDate
    @State private var dueOn = MacAlerts.dueEnabled
    @State private var dueLead = MacAlerts.leadMinutes
    @State private var defaultOn = MacAlerts.defaultMinutes != nil
    @State private var defaultTime = MacAlerts.defaultTimeDate
    @State private var calendarOn = MacAlerts.calendarEnabled
    @State private var denied = false
    @State private var calendarDenied = MacAlerts.calendarDenied

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            card("Morning") {
                Toggle("One nudge", isOn: $nudgeOn)
                    .onChange(of: nudgeOn) { _, on in
                        MacAlerts.nudgeEnabled = on
                        Task { await reschedule() }
                    }
                DatePicker("Time", selection: $nudgeTime, displayedComponents: .hourAndMinute)
                    .onChange(of: nudgeTime) { _, date in
                        MacAlerts.nudgeMinutes = MacAlerts.minutes(from: date)
                        Task { await reschedule() }
                    }
                Text("One note if Today has something. Quiet if the day is empty, or if you already opened the app.")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
            }
            card("Alerts") {
                Toggle("Timed alerts", isOn: $dueOn)
                    .onChange(of: dueOn) { _, on in
                        MacAlerts.dueEnabled = on
                        Task { await reschedule() }
                    }
                Picker("Notify", selection: $dueLead) {
                    ForEach(MacAlerts.leadChoices) { choice in
                        Text(choice.label).tag(choice.minutes)
                    }
                }
                .onChange(of: dueLead) { _, minutes in
                    MacAlerts.leadMinutes = minutes
                    Task { await reschedule() }
                }
                Toggle("Default time for a date", isOn: $defaultOn)
                    .onChange(of: defaultOn) { _, on in
                        if on {
                            MacAlerts.defaultMinutes = MacAlerts.defaultMinutes ?? MacAlerts.dayDefaultMinutes
                            defaultTime = MacAlerts.defaultTimeDate
                        } else {
                            MacAlerts.defaultMinutes = nil
                        }
                        Task { await reschedule() }
                    }
                if defaultOn {
                    DatePicker("At", selection: $defaultTime, displayedComponents: .hourAndMinute)
                        .onChange(of: defaultTime) { _, date in
                            guard defaultOn else { return }
                            MacAlerts.defaultMinutes = MacAlerts.minutes(from: date)
                            Task { await reschedule() }
                        }
                }
                Toggle("Taskr calendar", isOn: $calendarOn)
                    .onChange(of: calendarOn) { _, on in
                        MacAlerts.calendarEnabled = on
                        Task { await reschedule() }
                    }
                Text("A time of day on a task gets an alert at that time and a calendar event. A date with no time gets an alert at the default time, 9:00 until you change it. The notification can snooze it or mark it done. Calendar changes stay in Calendar.")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
                if denied {
                    Text("Notifications are off in Settings.")
                        .font(.caption)
                        .foregroundStyle(palette.danger)
                }
                if calendarDenied {
                    Text("Calendar access is off in Settings.")
                        .font(.caption)
                        .foregroundStyle(palette.danger)
                }
            }
        }
        .task {
            denied = await MacAlerts.notificationsDenied()
            calendarDenied = MacAlerts.calendarDenied
        }
    }

    private func reschedule() async {
        await MacAlerts.reschedule(api: model.api, zone: model.user?.timezone)
        denied = await MacAlerts.notificationsDenied()
        calendarDenied = MacAlerts.calendarDenied
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.body.weight(.semibold))
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
    }
}

struct MacRecentSheet: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var rows = MacRecent.all()
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent").font(.body.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }
            }
            .padding(16)
            if rows.isEmpty {
                Text("Nothing yet. Move, archive, or delete a task and it shows up here.")
                    .foregroundStyle(palette.muted)
                    .padding(16)
                Spacer()
            } else {
                List(rows) { row in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                            Text("\(row.action) · \(row.at.formatted(date: .omitted, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        Spacer()
                        Button("Put back") { Task { await undo(row) } }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.medium))
                    }
                }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(palette.danger).padding(16)
            }
        }
        .frame(width: 420, height: 420)
    }

    private func undo(_ row: MacRecentMove) async {
        struct Body: Encodable { let horizon: String; let tz: String }
        do {
            if row.reopen {
                try await model.api.postVoid("tasks/\(row.taskId)/reopen")
            } else if let horizon = row.horizon {
                try await model.api.postVoid("tasks/\(row.taskId)/horizon", body: Body(horizon: horizon, tz: TimeZone.current.identifier))
            }
            MacRecent.remove(row.id)
            rows = MacRecent.all()
            error = nil
            await model.reload()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct MacAssistant: Decodable, Identifiable {
    let id: String
    let name: String
    let description: String

    static let builtin: [MacAssistant] = [
        MacAssistant(id: "puck", name: "Puck", description: "A mischievous companion for everyday chaos."),
        MacAssistant(id: "atlas", name: "Atlas", description: "Calm, grounded, and direct."),
        MacAssistant(id: "sage", name: "Sage", description: "Patient and reflective."),
        MacAssistant(id: "mercury", name: "Mercury", description: "Energetic and practical about next steps."),
        MacAssistant(id: "logos", name: "Logos", description: "A precise command interface."),
    ]
}

struct MacMemory: Decodable, Identifiable {
    let id: String
    let text: String
    let source: String
}

struct MacUsage: Decodable {
    let estimatedUsd: Double
    let budgetUsd: Double
    let warning: Bool
}

private struct FocusEcho: Decodable {
    let focus: String?
}

private extension Color {
    var hexRGB: String {
        let color = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int(color.redComponent * 255), Int(color.greenComponent * 255), Int(color.blueComponent * 255))
    }
}

struct MacLearned: Decodable, Identifiable {
    let id: String
    let kind: String
    let text: String
}
