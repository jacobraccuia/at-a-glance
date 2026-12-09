import SwiftUI

struct MacFeedbackItem: Codable, Identifiable {
    var id: String
    var text: String
    var status: String
    var prUrl: String?
}

struct MacFeedback: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @State private var items: [MacFeedbackItem] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("What should Taskr do?", text: $draft, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button(sending ? "Saving…" : "Save") { Task { await save() } }
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
            }
            Text("These stay here. Nothing is added to your list. Start is what asks for the work.")
                .font(.caption)
                .foregroundStyle(palette.muted)
            if let error {
                Text(error).font(.caption).foregroundStyle(palette.danger)
            }
            if items.isEmpty {
                Text("None yet.").foregroundStyle(palette.muted)
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.text).foregroundStyle(palette.ink)
                    action(item)
                }
                .padding(.vertical, 4)
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func action(_ item: MacFeedbackItem) -> some View {
        switch item.status {
        case "ready":
            if let raw = item.prUrl, let url = URL(string: raw) {
                Link("Ready", destination: url)
            } else {
                Text("Ready").font(.caption).foregroundStyle(palette.muted)
            }
        case "queued", "running":
            Text("Building").font(.caption).foregroundStyle(palette.muted)
        case "failed":
            Button("Try again") { Task { await start(item) } }
                .buttonStyle(.plain)
                .foregroundStyle(palette.accent)
        default:
            Button("Start") { Task { await start(item) } }
                .buttonStyle(.plain)
                .foregroundStyle(palette.accent)
        }
    }

    private func load() async {
        items = (try? await model.api.get("feedback")) ?? items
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
            self.error = "Couldn't save that."
        }
    }

    private func start(_ item: MacFeedbackItem) async {
        guard let updated: MacFeedbackItem = try? await model.api.post("feedback/\(item.id)/start") else {
            error = "Couldn't start that."
            return
        }
        error = nil
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = updated
        }
    }
}
