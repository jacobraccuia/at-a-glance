import SwiftUI

struct MacDetail: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    let task: MacTask
    var onDone: () -> Void = {}
    @State private var buckets: [MacBucket] = []
    @State private var title = ""
    @State private var notes = ""
    @State private var estimate = ""
    @State private var waiting = ""
    @State private var whenOn = false
    @State private var when = Date()
    @State private var timeOn = false
    @State private var whenTime = Date()
    @State private var deadlineOn = false
    @State private var deadline = Date()
    @State private var deadlineTimeOn = false
    @State private var deadlineTime = Date()
    @State private var importance = "medium"
    @State private var effort = ""
    @State private var bucketId = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Task")
                    .font(.headline)
                Spacer()
                Button("Close") { onDone() }
                Button("Save") { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    card {
                        HStack(spacing: 8) {
                            ForEach(Horizon.allCases) { horizon in
                                Button(horizon.label) {
                                    Task { await model.move(task, horizon: horizon.rawValue, label: horizon.label) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    card {
                        TextField("Title", text: $title)
                            .font(.title3.weight(.semibold))
                            .textFieldStyle(.plain)
                        TextField("Notes", text: $notes, axis: .vertical)
                            .lineLimit(2...5)
                            .textFieldStyle(.plain)
                            .foregroundStyle(notes.isEmpty ? palette.muted : palette.ink)
                    }
                    card {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("When").font(.caption.weight(.semibold)).foregroundStyle(palette.muted)
                                Text(whenOn ? MacDay.phrase(when, time: timeOn ? whenTime : nil) : "No day")
                                    .font(.headline)
                            }
                            Spacer()
                            Toggle("Day", isOn: $whenOn).labelsHidden()
                        }
                        if whenOn {
                            DatePicker("Day", selection: $when, displayedComponents: .date).labelsHidden()
                            HStack {
                                Text("Time").foregroundStyle(palette.muted)
                                Spacer()
                                if timeOn {
                                    DatePicker("Time", selection: $whenTime, displayedComponents: .hourAndMinute).labelsHidden()
                                } else {
                                    Text("None").foregroundStyle(palette.muted)
                                }
                                Toggle("Time", isOn: $timeOn).labelsHidden()
                            }
                        }
                    }
                    card {
                        row("Bucket") {
                            Menu(bucketName) {
                                ForEach(buckets) { bucket in
                                    Button(bucket.name) { bucketId = bucket.id }
                                }
                            }
                        }
                        row("Importance") {
                            Menu(importance.capitalized) {
                                Button("Low") { importance = "low" }
                                Button("Medium") { importance = "medium" }
                                Button("High") { importance = "high" }
                            }
                        }
                        row("Effort") {
                            Menu(effort.isEmpty ? "Not set" : effort.capitalized) {
                                Button("Not set") { effort = "" }
                                Button("Low") { effort = "low" }
                                Button("Medium") { effort = "medium" }
                                Button("High") { effort = "high" }
                            }
                        }
                        row("Estimate") {
                            TextField("min", text: $estimate)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 72)
                        }
                        row("Waiting on") {
                            TextField("Who or what", text: $waiting)
                                .multilineTextAlignment(.trailing)
                        }
                        row("Deadline") {
                            Toggle("Deadline", isOn: $deadlineOn).labelsHidden()
                        }
                        if deadlineOn {
                            DatePicker("Deadline day", selection: $deadline, displayedComponents: .date).labelsHidden()
                            HStack {
                                Text("Deadline time").foregroundStyle(palette.muted)
                                Spacer()
                                if deadlineTimeOn {
                                    DatePicker("Deadline time", selection: $deadlineTime, displayedComponents: .hourAndMinute).labelsHidden()
                                } else {
                                    Text("None").foregroundStyle(palette.muted)
                                }
                                Toggle("Deadline time", isOn: $deadlineTimeOn).labelsHidden()
                            }
                        }
                    }
                    if task.status == "completed", let span = ISO.doneIn(from: task.createdAt, to: task.completedAt) {
                        Text(span).font(.footnote).foregroundStyle(palette.muted)
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(palette.danger)
                    }
                    Button("Delete task", role: .destructive) {
                        Task { await remove() }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bg)
        .task(id: task.id) { load() }
    }

    private var bucketName: String {
        buckets.first { $0.id == bucketId }?.name ?? "Bucket"
    }

    private func load() {
        title = task.title
        notes = task.notes ?? ""
        estimate = task.estimateMinutes.map(String.init) ?? ""
        waiting = task.waitingOn ?? ""
        if let raw = task.attentionDate, let parsed = ISO.date(raw) {
            whenOn = true
            when = parsed
            whenTime = parsed
            timeOn = !MacDay.isDateOnly(parsed, zone: model.user?.timezone)
        }
        if let raw = task.hardDeadline, let parsed = ISO.date(raw) {
            deadlineOn = true
            deadline = parsed
            deadlineTime = parsed
            deadlineTimeOn = !MacDay.isDateOnly(parsed, zone: model.user?.timezone)
        }
        importance = task.importance ?? "medium"
        effort = task.effort ?? ""
        bucketId = task.bucketId ?? task.bucket?.id ?? ""
        Task {
            buckets = ((try? await model.api.get("buckets")) ?? []).filter { $0.archivedAt == nil }
            if bucketId.isEmpty, let home = buckets.first(where: \.isDefault) ?? buckets.first {
                bucketId = home.id
            }
        }
    }

    private func save() async {
        let body = TaskEdit(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes,
            estimateMinutes: Int(estimate),
            importance: importance,
            effort: effort.isEmpty ? nil : effort,
            bucketId: bucketId.isEmpty ? nil : bucketId,
            waitingOn: waiting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : waiting.trimmingCharacters(in: .whitespacesAndNewlines),
            attentionDate: whenOn ? ISO.string(MacDay.combine(day: when, time: timeOn ? whenTime : nil)) : nil,
            hardDeadline: deadlineOn ? ISO.string(MacDay.combine(day: deadline, time: deadlineTimeOn ? deadlineTime : nil)) : nil,
            deadlineSource: deadlineOn ? "explicit" : nil,
            clearWhen: !whenOn,
            clearDeadline: !deadlineOn,
            clearEffort: effort.isEmpty,
            clearWaiting: waiting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            clearEstimate: Int(estimate) == nil
        )
        guard !body.title.isEmpty else {
            error = "Title is required."
            return
        }
        do {
            let _: MacTask = try await model.api.patch("tasks/\(task.id)", body: body)
            await model.reload()
            onDone()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove() async {
        await model.drop(task)
        onDone()
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
    }

    private func row<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label).foregroundStyle(palette.muted)
            Spacer()
            control()
        }
        .font(.subheadline)
    }
}

private struct TaskEdit: Encodable {
    let title: String
    let notes: String
    let estimateMinutes: Int?
    let importance: String
    let effort: String?
    let bucketId: String?
    let waitingOn: String?
    let attentionDate: String?
    let hardDeadline: String?
    let deadlineSource: String?
    let clearWhen: Bool
    let clearDeadline: Bool
    let clearEffort: Bool
    let clearWaiting: Bool
    let clearEstimate: Bool

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(notes, forKey: .notes)
        try c.encode(importance, forKey: .importance)
        if let bucketId { try c.encode(bucketId, forKey: .bucketId) }
        if clearEstimate { try c.encodeNil(forKey: .estimateMinutes) } else if let estimateMinutes { try c.encode(estimateMinutes, forKey: .estimateMinutes) }
        if clearEffort { try c.encodeNil(forKey: .effort) } else if let effort { try c.encode(effort, forKey: .effort) }
        if clearWaiting { try c.encodeNil(forKey: .waitingOn) } else if let waitingOn { try c.encode(waitingOn, forKey: .waitingOn) }
        if clearWhen { try c.encodeNil(forKey: .attentionDate) } else if let attentionDate { try c.encode(attentionDate, forKey: .attentionDate) }
        if clearDeadline {
            try c.encodeNil(forKey: .hardDeadline)
            try c.encodeNil(forKey: .deadlineSource)
        } else {
            if let hardDeadline { try c.encode(hardDeadline, forKey: .hardDeadline) }
            if let deadlineSource { try c.encode(deadlineSource, forKey: .deadlineSource) }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case title, notes, estimateMinutes, importance, effort, bucketId, waitingOn, attentionDate, hardDeadline, deadlineSource
    }
}
