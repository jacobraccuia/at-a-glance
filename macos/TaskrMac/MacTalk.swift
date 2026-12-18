import SwiftUI

struct MacTalk: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var messages: [MacChat] = []
    @State private var conversationId: String?
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?
    @State private var name = "Puck"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(palette.accent)
                Text(name).font(.body.weight(.semibold))
                Spacer()
                Button("New") { Task { await newChat() } }
                Button("Delete") { Task { await deleteChat() } }
                    .disabled(conversationId == nil || messages.isEmpty)
                    .help("Delete this chat. Memory stays.")
                Button("Close") { dismiss() }
            }
            .padding(16)
            Text("Same assistant as the phone. Voice stays on the phone.")
                .font(.caption)
                .foregroundStyle(palette.muted)
                .padding(.horizontal, 16)
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if messages.isEmpty && !sending {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Try asking").font(.caption).foregroundStyle(palette.muted)
                            ForEach(Self.suggestions, id: \.self) { line in
                                Button(line) {
                                    draft = line
                                    Task { await send() }
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(palette.accent)
                            }
                        }
                    }
                    ForEach(messages) { message in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(message.role == "user" ? "You" : name)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.muted)
                            Text(message.content)
                                .foregroundStyle(palette.ink)
                            if let actions = message.actions {
                                ForEach(actions) { action in
                                    HStack {
                                        Text(action.summary).font(.caption).foregroundStyle(palette.muted)
                                        if let undo = action.undo {
                                            Button("Undo") { Task { await undoAction(undo) } }
                                                .font(.caption)
                                                .buttonStyle(.plain)
                                                .foregroundStyle(palette.accent)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(message.role == "user" ? palette.surface : palette.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(palette.danger)
                    }
                    if sending {
                        Text("\(name) is thinking…").font(.caption).foregroundStyle(palette.muted)
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .padding(16)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: messages.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: sending) { _, _ in scrollToBottom(proxy) }
            .onChange(of: error) { _, _ in scrollToBottom(proxy) }
            }
            HStack {
                TextField("Ask Taskr...", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await send() } }
                Button(sending ? "…" : "Send") { Task { await send() } }
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
        }
        .frame(width: 440, height: 520)
        .background { MacSky(palette: palette) }
        .task { await load() }
    }

    private static let bottom = "talk-bottom"
    private static let suggestions = [
        "What's on today?",
        "What did I get done this week?",
        "I have 20 minutes. What should I do?",
    ]

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        // Let the new row lay out first, then jump to the end.
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
        }
    }

    private func load() async {
        struct Me: Decodable { let personalityId: String? }
        struct Person: Decodable { let id: String; let name: String }
        if let conversation: MacConversation = try? await model.api.get("assistant/live/conversation") {
            conversationId = conversation.id
            messages = conversation.messages.map {
                MacChat(id: $0.id, role: $0.role, content: $0.content, actions: $0.actions)
            }
        }
        let people: [Person] = (try? await model.api.get("assistant/personalities")) ?? []
        let me: Me? = try? await model.api.get("auth/me")
        if let id = me?.personalityId, let match = people.first(where: { $0.id == id }) {
            name = match.name
        }
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        draft = ""
        error = nil
        messages.append(MacChat(id: "temp-\(UUID().uuidString)", role: "user", content: text, actions: nil))
        struct Body: Encodable { let text: String; let conversationId: String?; let mode: String }
        do {
            let reply: MacReply = try await model.api.post(
                "assistant/live/text",
                body: Body(text: text, conversationId: conversationId, mode: "talk")
            )
            conversationId = reply.conversationId
            messages.removeAll { $0.id.hasPrefix("temp-") }
            messages.append(MacChat(id: UUID().uuidString, role: "user", content: text, actions: nil))
            messages.append(MacChat(id: reply.message.id, role: "assistant", content: reply.message.content, actions: reply.executed ?? []))
            await model.reload()
        } catch {
            messages.removeAll { $0.id.hasPrefix("temp-") }
            self.error = error.localizedDescription
            draft = text
        }
        sending = false
    }

    private func newChat() async {
        struct Body: Encodable { let note: String? }
        if let created: MacConversation = try? await model.api.post("assistant/live/conversation", body: Body(note: nil)) {
            conversationId = created.id
            messages = []
        }
    }

    private func deleteChat() async {
        guard let id = conversationId else { return }
        do {
            try await model.api.delete("assistant/live/conversation/\(id)")
            messages = []
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func undoAction(_ item: MacUndo) async {
        struct Body: Encodable { let kind: String; let taskId: String }
        try? await model.api.postVoid("assistant/undo", body: Body(kind: item.kind, taskId: item.taskId))
        messages.append(MacChat(id: UUID().uuidString, role: "assistant", content: "Undone.", actions: nil))
        await model.reload()
    }
}

struct MacChat: Identifiable {
    let id: String
    let role: String
    let content: String
    var actions: [MacAction]?
}

struct MacAction: Decodable, Identifiable {
    var id: String { "\(type)-\(taskId ?? summary)" }
    let type: String
    let ok: Bool
    let summary: String
    let taskId: String?
    let undo: MacUndo?

    private enum CodingKeys: String, CodingKey { case type, ok, summary, taskId, undo }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "none"
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        taskId = try c.decodeIfPresent(String.self, forKey: .taskId)
        undo = try c.decodeIfPresent(MacUndo.self, forKey: .undo)
    }
}

struct MacUndo: Decodable {
    let kind: String
    let taskId: String
}

struct MacConversation: Decodable {
    let id: String
    let messages: [Stored]

    struct Stored: Decodable, Identifiable {
        let id: String
        let role: String
        let content: String
        let actions: [MacAction]?

        private enum CodingKeys: String, CodingKey { case id, role, content, actions }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            role = try c.decode(String.self, forKey: .role)
            content = try c.decode(String.self, forKey: .content)
            actions = try? c.decode([MacAction].self, forKey: .actions)
        }
    }
}

struct MacReply: Decodable {
    let conversationId: String
    let message: MacConversation.Stored
    let executed: [MacAction]?
}
