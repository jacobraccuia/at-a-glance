import SwiftUI

struct FeedbackItem: Codable, Identifiable {
    var id: String
    var text: String
    var status: String
    var prUrl: String?
    var detail: String?
    /// The server's line for where this stands, such as "PR #21 needs you" or "Merged Dec 12 (PR #21)".
    var statusText: String?
    /// accent, attention, success, danger, or muted.
    var tone: String?
}

private struct FeedbackSettings: Codable {
    var autoBuild: Bool
}

struct FeedbackView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @State private var items: [FeedbackItem] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var loaded = false
    @State private var error: String?
    @State private var autoBuild = false

    var body: some View {
        List {
            Section {
                Toggle("Build automatically", isOn: Binding(
                    get: { autoBuild },
                    set: { newValue in Task { await setAutoBuild(newValue) } }
                ))
            } footer: {
                Text("When on, new feedback starts building as soon as you add it.")
            }
            Section {
                TextField("Something Taskr should do", text: $draft, axis: .vertical)
                    .lineLimit(2...4)
                Button { Task { await save() } } label: {
                    Text(sending ? "Adding…" : "Add").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let error {
                    Text(error).font(.footnote).foregroundStyle(palette.danger)
                }
            }
            if items.isEmpty {
                Section {
                    Text(loaded ? "Nothing yet." : "Loading…").foregroundStyle(palette.muted)
                }
            }
            if !openItems.isEmpty {
                Section("Open") { ForEach(openItems) { row($0) } }
            }
            if !doneItems.isEmpty {
                Section("Closed") { ForEach(doneItems) { row($0) } }
            }
        }
        .navigationTitle("Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await watch() }
    }

    private func isDone(_ item: FeedbackItem) -> Bool {
        item.status == "merged" || item.status == "closed"
    }

    private var openItems: [FeedbackItem] { items.filter { !isDone($0) } }
    private var doneItems: [FeedbackItem] { items.filter { isDone($0) } }

    private func row(_ item: FeedbackItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.text)
                Text(item.statusText ?? stateLabel(item.status))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(stateColor(item))
                if item.status == "failed" || item.status == "stored", let detail = item.detail, !detail.isEmpty {
                    Text(detail).font(.footnote)
                        .foregroundStyle(item.status == "failed" ? palette.danger : palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            rowAction(item)
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing) {
            if !isBuilding(item) {
                Button(role: .destructive) { Task { await remove(item) } } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func rowAction(_ item: FeedbackItem) -> some View {
        switch item.status {
        case "ready", "merged", "closed":
            if let raw = item.prUrl, let url = URL(string: raw) {
                Link(destination: url) { Text("Open") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        case "queued", "running":
            ProgressView()
        case "failed":
            Button("Again") { Task { await start(item) } }
                .buttonStyle(.bordered)
                .controlSize(.small)
        default:
            Button("Build") { Task { await start(item) } }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
    }

    private func isBuilding(_ item: FeedbackItem) -> Bool {
        item.status == "queued" || item.status == "running"
    }

    private func stateLabel(_ status: String) -> String {
        switch status {
        case "queued": return "Starting"
        case "running": return "Building"
        case "ready": return "Pull request ready to review"
        case "merged": return "Merged"
        case "closed": return "Closed without merging"
        case "failed": return "Failed"
        default: return "Not built yet"
        }
    }

    private func stateColor(_ item: FeedbackItem) -> Color {
        switch item.tone ?? "" {
        case "accent": return palette.accent
        case "attention": return .orange
        case "success": return palette.success
        case "danger": return palette.danger
        case "muted": return palette.muted
        default: break
        }
        switch item.status {
        case "queued", "running", "ready": return palette.accent
        case "merged": return palette.success
        case "failed": return palette.danger
        default: return palette.muted
        }
    }

    private func setAutoBuild(_ on: Bool) async {
        let before = autoBuild
        autoBuild = on
        do {
            let saved: FeedbackSettings = try await model.api.patch("feedback/settings", body: FeedbackSettings(autoBuild: on))
            autoBuild = saved.autoBuild
            error = nil
        } catch {
            autoBuild = before
            self.error = "Couldn't change that. \(error.localizedDescription)"
        }
    }

    private func watch() async {
        if let settings: FeedbackSettings = try? await model.api.get("feedback/settings") {
            autoBuild = settings.autoBuild
        }
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard items.contains(where: { isBuilding($0) || $0.status == "ready" }) else { continue }
            await load()
        }
    }

    private func load() async {
        do {
            items = try await model.api.get("feedback")
            if error?.hasPrefix("Couldn't load") == true { error = nil }
        } catch {
            if !(error is CancellationError) { self.error = "Couldn't load feedback. \(error.localizedDescription)" }
        }
        loaded = true
    }

    private func save() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sending = true
        defer { sending = false }
        do {
            let saved: FeedbackItem = try await model.api.post("feedback", body: ["text": text])
            draft = ""
            error = nil
            items.insert(saved, at: 0)
        } catch {
            self.error = "Couldn't add that. \(error.localizedDescription)"
        }
    }

    private func remove(_ item: FeedbackItem) async {
        let before = items
        items.removeAll { $0.id == item.id }
        do {
            try await model.api.delete("feedback/\(item.id)")
            error = nil
        } catch {
            items = before
            self.error = "Couldn't delete that. \(error.localizedDescription)"
        }
    }

    private func start(_ item: FeedbackItem) async {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].status = "queued"
        }
        let updated: FeedbackItem
        do {
            updated = try await model.api.post("feedback/\(item.id)/start")
        } catch {
            self.error = "Couldn't build that. \(error.localizedDescription)"
            await load()
            return
        }
        error = nil
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = updated
        }
    }
}
