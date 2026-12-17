import SwiftUI

// Prep: research one task on the web. Quick help is a few options and next steps;
// Full steps is the whole path, start to finish. A one-line summary lands in the task's notes.

struct PrepItem: Decodable, Hashable {
    let title: String
    let detail: String
    let url: String?
}

struct PrepLink: Decodable, Hashable {
    let title: String
    let url: String
}

struct PrepResult: Decodable {
    let summary: String
    let overview: String
    let options: [PrepItem]
    let steps: [PrepItem]
    let tips: [String]
    let links: [PrepLink]
    let caveats: [String]
    let questions: [String]
}

struct TaskPrep: Decodable {
    let id: String
    let mode: String
    let status: String
    let context: String?
    let result: PrepResult?
    let error: String?
    let updatedAt: String
}

struct TaskPrepState: Decodable {
    let short: TaskPrep?
    let full: TaskPrep?
    let notes: String?

    func prep(_ mode: String) -> TaskPrep? { mode == "full" ? full : short }
    var running: Bool { short?.status == "running" || full?.status == "running" }
}

private struct PrepStart: Encodable {
    let mode: String
    let context: String?
}

struct MacPrepView: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @Environment(\.dismiss) private var dismiss
    let taskId: String
    let title: String
    /// The task's notes as the server has them, so the detail sheet does not save over the Prep line.
    var onNotes: (String?) -> Void
    @State private var state: TaskPrepState?
    @State private var mode = "short"
    @State private var context = ""
    @State private var error: String?
    @State private var filled = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Picker("Version", selection: $mode) {
                    Text("Quick help").tag("short")
                    Text("Full steps").tag("full")
                }
                .pickerStyle(.segmented)
                TextField("Anything that helps: city or zip, insurer, budget", text: $context, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.plain)
                    .padding(12)
                    .background(palette.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border))
                if let error {
                    Text(error).font(.footnote).foregroundStyle(palette.danger)
                }
                let current = state?.prep(mode)
                if current?.status == "running" {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(mode == "full" ? "Researching every step. This can take a couple of minutes." : "Researching. This takes about a minute.")
                            .font(.subheadline)
                            .foregroundStyle(palette.muted)
                    }
                } else {
                    Button {
                        Task { await start() }
                    } label: {
                        Label(current?.status == "done" ? "Run again" : (mode == "full" ? "Research full steps" : "Get quick help"), systemImage: "sparkle.magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(palette.accent)
                            .foregroundStyle(palette.onAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                if current?.status == "failed" {
                    Text(current?.error ?? "Prep failed. Try again.")
                        .font(.footnote)
                        .foregroundStyle(palette.danger)
                }
                if let current, current.status == "done", let result = current.result {
                    results(result, full: current.mode == "full", when: current.updatedAt)
                } else if current == nil {
                    Text(mode == "full"
                         ? "Looks it up on the web and lays out every step from start to finish. A one-line summary goes in the task's notes."
                         : "Looks it up on the web and comes back with a few options, next steps and links. A one-line summary goes in the task's notes.")
                        .font(.footnote)
                        .foregroundStyle(palette.muted)
                }
            }
            .padding(16)
            .padding(.bottom, 24)
        }
        .background { MacSky(palette: palette) }
        .safeAreaInset(edge: .top) {
            HStack {
                Text("Prep").font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            .background(palette.bg)
        }
        .frame(minWidth: 520, idealWidth: 600, minHeight: 560, idealHeight: 720)
        .task { await watch() }
    }

    @ViewBuilder
    private func results(_ r: PrepResult, full: Bool, when: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(r.overview).font(.subheadline)
            if !r.options.isEmpty {
                section("Options") { items(r.options, numbered: false) }
            }
            if !r.steps.isEmpty {
                section(full ? "Steps, start to finish" : "Next steps") { items(r.steps, numbered: true) }
            }
            if !r.tips.isEmpty {
                section("Tips") { bullets(r.tips) }
            }
            if !r.links.isEmpty {
                section("Links") {
                    ForEach(r.links, id: \.self) { link in
                        if let url = URL(string: link.url) {
                            Link(link.title, destination: url).font(.subheadline)
                        }
                    }
                }
            }
            if !r.caveats.isEmpty {
                section("Check yourself") { bullets(r.caveats) }
                    .padding(12)
                    .background(palette.accent.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if !r.questions.isEmpty {
                section("Would help to know") {
                    bullets(r.questions)
                    Text("Add the answers above and run it again.").font(.caption).foregroundStyle(palette.muted)
                }
            }
            if let date = ISO.date(when) {
                Text("Researched \(date.formatted(date: .abbreviated, time: .shortened)). Check details before you rely on them.")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
            }
        }
    }

    private func section<Content: View>(_ heading: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(heading.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.muted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func items(_ list: [PrepItem], numbered: Bool) -> some View {
        ForEach(Array(list.enumerated()), id: \.offset) { index, item in
            VStack(alignment: .leading, spacing: 3) {
                Text(numbered ? "\(index + 1). \(item.title)" : item.title)
                    .font(.subheadline.weight(.semibold))
                if !item.detail.isEmpty {
                    Text(item.detail).font(.subheadline)
                }
                if let raw = item.url, let url = URL(string: raw) {
                    Link(url.host()?.replacingOccurrences(of: "www.", with: "") ?? raw, destination: url)
                        .font(.footnote)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func bullets(_ lines: [String]) -> some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            Text("• \(line)").font(.subheadline)
        }
    }

    private func apply(_ next: TaskPrepState) {
        state = next
        onNotes(next.notes)
        if !filled {
            filled = true
            if context.isEmpty, let saved = next.short?.context ?? next.full?.context { context = saved }
            if next.short == nil, next.full != nil { mode = "full" }
        }
    }

    private func load() async {
        do {
            let next: TaskPrepState = try await model.api.get("tasks/\(taskId)/prep")
            apply(next)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Load once, then check every few seconds while a run is going. Stops when the screen closes.
    private func watch() async {
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { return }
            if state?.running == true { await load() }
        }
    }

    private func start() async {
        error = nil
        let trimmed = context.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let next: TaskPrepState = try await model.api.post("tasks/\(taskId)/prep", body: PrepStart(mode: mode, context: trimmed.isEmpty ? nil : trimmed))
            apply(next)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
