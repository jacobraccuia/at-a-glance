import SwiftUI

struct FeedbackItem: Codable, Identifiable {
    var id: String
    var text: String
    var status: String
    var prUrl: String?
    var detail: String?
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
                TextField("Something Taskr should do", text: $draft, axis: .vertical)
                    .lineLimit(2...4)
                    .onSubmit { Task { await save() } }
                Button(sending ? "Adding…" : "Add") { Task { await save() } }
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let error {
                    Text(error).font(.footnote).foregroundStyle(palette.danger)
                }
            }
            Section {
                if items.isEmpty {
                    Text("Nothing yet.").foregroundStyle(palette.muted)
                }
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.text)
                            if item.status == "failed" || item.status == "stored", let detail = item.detail, !detail.isEmpty {
                                Text(detail).font(.footnote).foregroundStyle(palette.danger)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        rowAction(item)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle("Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .task { await watch() }
    }

    @ViewBuilder
    private func rowAction(_ item: FeedbackItem) -> some View {
        switch item.status {
        case "ready":
            if let raw = item.prUrl, let url = URL(string: raw) {
                Link("Open", destination: url)
            } else {
                Text("Done").foregroundStyle(palette.muted)
            }
        case "queued", "running":
            Text("Working").foregroundStyle(palette.muted)
        case "failed":
            Button("Again") { Task { await start(item) } }
                .buttonStyle(.borderless)
        default:
            Button("Build") { Task { await start(item) } }
                .buttonStyle(.borderless)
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
            self.error = "Couldn't add that. \(error.localizedDescription)"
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
