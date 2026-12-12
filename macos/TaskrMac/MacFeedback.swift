import SwiftUI

struct MacFeedbackItem: Codable, Identifiable {
    var id: String
    var text: String
    var status: String
    var label: String?
    var prUrl: String?
    var detail: String?
}

struct MacFeedback: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    var onClose: () -> Void = {}
    @State private var items: [MacFeedbackItem] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: onClose) {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                Spacer()
                Text("Feedback").font(.headline)
                Spacer()
                Color.clear.frame(width: 52, height: 1)
            }
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("Something Taskr should do", text: $draft, axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await save() } }
                    HStack {
                        Button(sending ? "Adding…" : "Add") { Task { await save() } }
                            .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Spacer()
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(palette.danger)
                    }
                    if items.isEmpty {
                        Text(loaded ? "Nothing yet." : "Loading…").foregroundStyle(palette.muted)
                    }
                    ForEach(items) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.text)
                                    .foregroundStyle(palette.ink)
                                Text(item.label ?? item.status)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(statusColor(item))
                                if item.status == "failed" || item.status == "stored", let detail = item.detail, !detail.isEmpty {
                                    Text(detail).font(.caption)
                                        .foregroundStyle(item.status == "failed" ? palette.danger : palette.muted)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            rowAction(item)
                            Button { Task { await remove(item) } } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.muted)
                            .help("Delete")
                        }
                        .padding(.vertical, 6)
                        .contextMenu {
                            Button("Delete", role: .destructive) { Task { await remove(item) } }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .task { await watch() }
    }

    @ViewBuilder
    private func rowAction(_ item: MacFeedbackItem) -> some View {
        switch item.status {
        case "ready", "merged", "closed":
            if let raw = item.prUrl, let url = URL(string: raw) {
                Link("Open", destination: url)
            }
        case "queued", "running":
            ProgressView().controlSize(.small)
        case "failed":
            Button("Again") { Task { await start(item) } }
                .buttonStyle(.plain)
                .foregroundStyle(palette.accent)
        default:
            Button("Build") { Task { await start(item) } }
                .buttonStyle(.plain)
                .foregroundStyle(palette.accent)
        }
    }

    private func statusColor(_ item: MacFeedbackItem) -> Color {
        switch item.status {
        case "failed": return palette.danger
        case "ready": return palette.accent
        default: return palette.muted
        }
    }

    private func remove(_ item: MacFeedbackItem) async {
        let before = items
        items.removeAll { $0.id == item.id }
        do {
            try await model.api.delete("feedback/\(item.id)")
        } catch {
            items = before
            self.error = "Couldn't delete that. \(error.localizedDescription)"
        }
    }

    private func watch() async {
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard items.contains(where: { $0.status == "queued" || $0.status == "running" }) else { continue }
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
        struct Body: Encodable { let text: String }
        do {
            let saved: MacFeedbackItem = try await model.api.post("feedback", body: Body(text: text))
            draft = ""
            error = nil
            items.insert(saved, at: 0)
        } catch {
            self.error = "Couldn't add that. \(error.localizedDescription)"
        }
    }

    private func start(_ item: MacFeedbackItem) async {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].status = "queued"
        }
        let updated: MacFeedbackItem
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
