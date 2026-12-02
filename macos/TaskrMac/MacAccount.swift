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
    @State private var usage: MacUsage?
    @State private var error: String?

    var body: some View {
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
                Text("Account").font(.headline)
                Spacer()
                Color.clear.frame(width: 52, height: 1)
            }
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(model.user?.isGuest == true ? "Guest" : (model.user?.displayName ?? ""))
                        .foregroundStyle(palette.muted)
                    section("Look") {
                        Picker("Colors", selection: $model.look) {
                            Text("Auto").tag("auto")
                            Text("Clear").tag("clear")
                            Text("Warm").tag("warm")
                            Text("Dusk").tag("dusk")
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: model.look) { _, _ in model.noteLookChange() }
                        Picker("Home", selection: $model.home) {
                            Text("Today").tag("today")
                            Text("Everything").tag("all")
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: model.home) { _, _ in model.noteHomeChange() }
                    }
                    section("Buckets") {
                        ForEach(buckets) { bucket in
                            HStack {
                                Circle()
                                    .fill(Color(hex: bucket.color) ?? palette.muted)
                                    .frame(width: 10, height: 10)
                                TextField("Name", text: nameBinding(bucket))
                                    .textFieldStyle(.plain)
                                    .onSubmit {
                                        let current = buckets.first { $0.id == bucket.id }?.name ?? bucket.name
                                        Task { await rename(bucket, name: current) }
                                    }
                                if !bucket.isDefault {
                                    Button(bucket.archivedAt == nil ? "Archive" : "Unarchive") {
                                        Task { await setArchived(bucket, archived: bucket.archivedAt == nil) }
                                    }
                                    .buttonStyle(.plain)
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
                    section("Integrations") {
                        MacMeetings()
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
        .background(palette.bg)
        .task { await load() }
    }

    private func load() async {
        buckets = (try? await model.api.get("buckets?includeArchived=true")) ?? []
        if let remote: [MacAssistant] = try? await model.api.get("assistant/personalities"), !remote.isEmpty {
            choices = remote
        }
        memories = (try? await model.api.get("assistant/memory")) ?? []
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
            Text(title).font(.headline)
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

struct MacRecentSheet: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var rows = MacRecent.all()
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent").font(.headline)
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
                            .font(.caption.weight(.semibold))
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
        struct Body: Encodable { let horizon: String }
        do {
            if row.reopen {
                try await model.api.postVoid("tasks/\(row.taskId)/reopen")
            } else if let horizon = row.horizon {
                try await model.api.postVoid("tasks/\(row.taskId)/horizon", body: Body(horizon: horizon))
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
