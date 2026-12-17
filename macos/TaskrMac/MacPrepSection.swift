import SwiftUI

// Prep inside the task: one tap starts it, it runs on the server (it keeps going if the
// task closes), and the answer shows up here. Quick help is a few next steps; Full steps
// is the whole path. A one-line summary lands in the task's notes. Any step can become
// its own task.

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
    var added: [Int]? = nil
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
    var statusKey: String { "\(short?.status ?? "")/\(full?.status ?? "")" }
    var running: Bool { statusKey.contains("running") }
}

/// What task lists carry about Prep, for the row pill.
struct PrepMark: Codable {
    var mode: String
    var status: String
    var updatedAt: String

    /// "Prepping" while a run is going (ignoring one stuck over 6 minutes), "Prepped" once one is done.
    static func label(_ marks: [PrepMark]?) -> String? {
        guard let marks, !marks.isEmpty else { return nil }
        let fresh: (PrepMark) -> Bool = { mark in
            guard let date = ISO.date(mark.updatedAt) else { return false }
            return Date().timeIntervalSince(date) < 6 * 60
        }
        if marks.contains(where: { $0.status == "running" && fresh($0) }) { return "Prepping" }
        if marks.contains(where: { $0.status == "done" }) { return "Prepped" }
        return nil
    }
}

private struct PrepStart: Encodable {
    let mode: String
    let context: String?
}

private struct PrepStep: Encodable {
    let mode: String
    let index: Int
}

struct MacPrepSection: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    let taskId: String
    /// Save anything typed before Prep reads the task. Returns false if that failed.
    var beforeStart: () async -> Bool
    /// The task's notes as the server has them, once a run finishes, so Save does not write over the Prep line.
    var onNotes: (String?) -> Void
    /// A step became its own task.
    var onTaskAdded: () -> Void
    @State private var state: TaskPrepState?
    @State private var mode = "short"
    @State private var context = ""
    @State private var showDetails = false
    @State private var showMore = false
    @State private var error: String?
    @State private var filled = false
    @State private var lastStatus = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Prep").foregroundStyle(palette.muted)
                Spacer()
                if state?.short != nil || state?.full != nil {
                    Picker("Version", selection: $mode) {
                        Text("Quick").tag("short")
                        Text("Full steps").tag("full")
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
            .font(.subheadline)

            let current = state?.prep(mode)
            if current == nil {
                HStack(spacing: 8) {
                    startButton("Quick help", mode: "short")
                    startButton("Full steps", mode: "full")
                    Spacer(minLength: 0)
                    if !showDetails {
                        Button("+ details") { showDetails = true }
                            .buttonStyle(.plain)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                Text("Researches this on the web. It keeps going if you close the task.")
                    .font(.caption)
                    .foregroundStyle(palette.muted)
            }
            if showDetails || !(current?.result?.questions.isEmpty ?? true) {
                TextField("Optional: zip code, insurer, budget", text: $context, axis: .vertical)
                    .lineLimit(1...3)
                    .font(.subheadline)
                    .textFieldStyle(.roundedBorder)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(palette.danger)
            }
            if current?.status == "running" {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Researching\(mode == "full" ? " every step" : ""). You can close this. It shows up here and in the notes when it's done.")
                        .font(.footnote)
                        .foregroundStyle(palette.muted)
                }
            }
            if current?.status == "failed" {
                HStack {
                    Text(current?.error ?? "Prep failed.").font(.footnote).foregroundStyle(palette.danger)
                    linkButton("Try again") { Task { await start(mode) } }
                }
            }
            if let current, current.status == "done", let result = current.result {
                results(result)
            }
        }
        .task(id: taskId) { await watch() }
    }

    @ViewBuilder
    private func results(_ r: PrepResult) -> some View {
        let added = Set(r.added ?? [])
        Text(r.overview).font(.subheadline)
        ForEach(Array(r.steps.enumerated()), id: \.offset) { index, step in
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(index + 1). \(step.title)").font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    if added.contains(index) {
                        Text("Added").font(.caption).foregroundStyle(palette.muted)
                    } else {
                        linkButton("+ Task") { Task { await addStep(index) } }
                    }
                }
                if !step.detail.isEmpty { Text(step.detail).font(.subheadline) }
                link(step.url)
            }
        }
        if !r.caveats.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(r.caveats, id: \.self) { Text("• \($0)").font(.footnote) }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.accent.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        if !r.options.isEmpty || !r.tips.isEmpty || !r.links.isEmpty {
            linkButton(showMore ? "Less" : "More: options, tips, links") { showMore.toggle() }
        }
        if showMore {
            ForEach(r.options, id: \.self) { option in
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title).font(.subheadline.weight(.semibold))
                    if !option.detail.isEmpty { Text(option.detail).font(.subheadline) }
                    link(option.url)
                }
            }
            ForEach(r.tips, id: \.self) { Text("• \($0)").font(.subheadline) }
            ForEach(r.links, id: \.self) { item in
                if let url = URL(string: item.url) { Link(item.title, destination: url).font(.subheadline) }
            }
        }
        if !r.questions.isEmpty {
            Text("Would help: \(r.questions.joined(separator: " "))").font(.caption).foregroundStyle(palette.muted)
        }
        HStack(spacing: 14) {
            linkButton("Run again") { Task { await start(mode) } }
            let other = mode == "short" ? "full" : "short"
            if state?.prep(other) == nil {
                linkButton(other == "full" ? "Get full steps" : "Get quick help") { Task { await start(other) } }
            }
        }
    }

    private func startButton(_ label: String, mode which: String) -> some View {
        Button {
            Task { await start(which) }
        } label: {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.accent.opacity(0.12))
                .foregroundStyle(palette.accent)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func linkButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.plain)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(palette.accent)
    }

    @ViewBuilder
    private func link(_ raw: String?) -> some View {
        if let raw, let url = URL(string: raw) {
            Link(url.host()?.replacingOccurrences(of: "www.", with: "") ?? raw, destination: url)
                .font(.footnote)
        }
    }

    private func apply(_ next: TaskPrepState) {
        state = next
        // Pick up the new notes line only when a run just finished, so polling never wipes typing.
        if lastStatus.contains("running") && !next.running { onNotes(next.notes) }
        lastStatus = next.statusKey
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

    /// Load once, then check every few seconds while a run is going. Stops when the task closes.
    private func watch() async {
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { return }
            if state?.running == true { await load() }
        }
    }

    private func start(_ which: String) async {
        mode = which
        error = nil
        guard await beforeStart() else { return }
        let trimmed = context.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let next: TaskPrepState = try await model.api.post("tasks/\(taskId)/prep", body: PrepStart(mode: which, context: trimmed.isEmpty ? nil : trimmed))
            apply(next)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func addStep(_ index: Int) async {
        do {
            let next: TaskPrepState = try await model.api.post("tasks/\(taskId)/prep/steps", body: PrepStep(mode: mode, index: index))
            apply(next)
            onTaskAdded()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
