import SwiftUI

struct FeedbackItem: Codable, Identifiable {
    var id: String
    var text: String
    var status: String
    var prUrl: String?
}

struct FeedbackView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @State private var items: [FeedbackItem] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                TextField("What should Taskr do?", text: $draft, axis: .vertical)
                    .lineLimit(3...6)
                Button(sending ? "Saving…" : "Save") {
                    Task { await save() }
                }
                .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } footer: {
                Text("These stay here. Nothing is added to your list. Start is what asks for the work.")
            }
            Section {
                if let error {
                    Text(error).foregroundStyle(palette.danger)
                }
                if items.isEmpty {
                    Text("None yet.").foregroundStyle(palette.muted)
                }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.text)
                        feedbackAction(item)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder
    private func feedbackAction(_ item: FeedbackItem) -> some View {
        switch item.status {
        case "ready":
            if let raw = item.prUrl, let url = URL(string: raw) {
                Link("Ready", destination: url)
            } else {
                Text("Ready").foregroundStyle(palette.muted)
            }
        case "queued", "running":
            Text("Building").foregroundStyle(palette.muted)
        case "failed":
            Button("Try again") { Task { await start(item) } }
        default:
            Button("Start") { Task { await start(item) } }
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
        do {
            let saved: FeedbackItem = try await model.api.post("feedback", body: ["text": text])
            draft = ""
            error = nil
            items.insert(saved, at: 0)
        } catch {
            self.error = "Couldn't save that."
        }
    }

    private func start(_ item: FeedbackItem) async {
        guard let updated: FeedbackItem = try? await model.api.post("feedback/\(item.id)/start") else {
            error = "Couldn't start that."
            return
        }
        error = nil
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = updated
        }
    }
}
