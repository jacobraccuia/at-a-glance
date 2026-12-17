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
    @State private var deadlineOn = false
    @State private var deadline = Date()
    @State private var importance = "medium"
    @State private var effort = ""
    @State private var bucketId = ""
    @State private var error: String?
    @State private var repeats = false
    @State private var repeatReady = false
    @State private var frequency = "weekly"
    @State private var interval = 1
    @State private var weekdays: Set<Int> = []
    @State private var monthDay = 1
    @State private var monthByWeekday = false
    @State private var setPos = 1
    @State private var setWeekday = 1
    @State private var repeatStart = Date()
    @State private var repeatEnds = false
    @State private var repeatEnd = Date()
    @State private var showPrep = false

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
                            ForEach(Horizon.allCases.filter { $0 != .past }) { horizon in
                                Button(horizon.label) {
                                    Task { await model.move(task, horizon: horizon.rawValue, label: horizon.label) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    card {
                        TextField("Title", text: $title, axis: .vertical)
                            .font(.title3.weight(.semibold))
                            .lineLimit(1...10)
                            .textFieldStyle(.plain)
                        TextField("Notes", text: $notes, axis: .vertical)
                            .lineLimit(2...5)
                            .textFieldStyle(.plain)
                            .foregroundStyle(notes.isEmpty ? palette.muted : palette.ink)
                        Button {
                            Task { await openPrep() }
                        } label: {
                            Label("Prep this task", systemImage: "sparkle.magnifyingglass")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    card {
                        row("Due Date") {
                            Toggle("Due Date", isOn: $whenOn).labelsHidden()
                        }
                        if whenOn {
                            DatePicker("Due Date", selection: $when, displayedComponents: [.date, .hourAndMinute])
                                .labelsHidden()
                        }
                        row("Deadline") {
                            Toggle("Deadline", isOn: $deadlineOn).labelsHidden()
                        }
                        if deadlineOn {
                            DatePicker("Deadline", selection: $deadline, displayedComponents: [.date, .hourAndMinute]).labelsHidden()
                        }
                        row("Repeats") {
                            Toggle("Repeats", isOn: $repeats).labelsHidden()
                        }
                        if repeats {
                            Stepper("Every \(interval)", value: $interval, in: 1...52)
                            Picker("How often", selection: $frequency) {
                                Text("Days").tag("daily")
                                Text("Weeks").tag("weekly")
                                Text("Months").tag("monthly")
                            }
                            .pickerStyle(.segmented)
                            if frequency == "weekly" {
                                HStack(spacing: 4) {
                                    ForEach(0..<7, id: \.self) { day in
                                        let on = weekdays.contains(day)
                                        Button(MacRepeatPhrase.names[day]) {
                                            if on { weekdays.remove(day) } else { weekdays.insert(day) }
                                        }
                                        .buttonStyle(.plain)
                                        .font(.caption.weight(.semibold))
                                        .padding(.vertical, 6)
                                        .frame(maxWidth: .infinity)
                                        .background(on ? palette.accent : palette.bg)
                                        .foregroundStyle(on ? palette.onAccent : palette.ink)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                            if frequency == "monthly" {
                                Picker("Monthly on", selection: $monthByWeekday) {
                                    Text("Day of month").tag(false)
                                    Text("Day of week").tag(true)
                                }
                                .pickerStyle(.segmented)
                                if monthByWeekday {
                                    HStack {
                                        Text("On the")
                                        Picker("Week", selection: $setPos) {
                                            ForEach(MacRepeatPhrase.positions, id: \.value) { option in
                                                Text(option.label).tag(option.value)
                                            }
                                        }
                                        .labelsHidden()
                                        Picker("Day", selection: $setWeekday) {
                                            ForEach(0..<7, id: \.self) { day in
                                                Text(MacRepeatPhrase.longNames[day]).tag(day)
                                            }
                                        }
                                        .labelsHidden()
                                    }
                                } else {
                                    Stepper("On day \(monthDay)", value: $monthDay, in: 1...31)
                                }
                            }
                            DatePicker("Starts", selection: $repeatStart, displayedComponents: .date)
                            Toggle("Ends", isOn: $repeatEnds)
                            if repeatEnds {
                                DatePicker("Until", selection: $repeatEnd, displayedComponents: .date)
                            }
                            Text("The time comes from Due Date. A date with no time does not turn red.")
                                .font(.caption)
                                .foregroundStyle(palette.muted)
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
        .background { MacSky(palette: palette) }
        .task(id: task.id) { load() }
        .sheet(isPresented: $showPrep) {
            MacPrepView(taskId: task.id, title: title.isEmpty ? task.title : title) { serverNotes in
                notes = serverNotes ?? ""
            }
            .environmentObject(model)
            .environment(\.macColors, palette)
        }
    }

    private func withTime(_ date: Date) -> Date {
        guard MacDay.isDateOnly(date, zone: model.user?.timezone) else { return date }
        let morning = Calendar.current.date(from: DateComponents(hour: 9, minute: 0)) ?? date
        return MacDay.combine(day: date, time: morning)
    }

    private var repeatBody: MacRepeatWrite {
        guard repeats else { return MacRepeatWrite(recurrence: nil) }
        let nthWeekday = frequency == "monthly" && monthByWeekday
        return MacRepeatWrite(recurrence: MacRepeatPayload(
            frequency: frequency,
            interval: interval,
            byWeekday: frequency == "weekly" ? weekdays.sorted() : nthWeekday ? [setWeekday] : [],
            byMonthday: frequency == "monthly" && !nthWeekday ? monthDay : nil,
            bySetPos: nthWeekday ? setPos : nil,
            startDate: MacDue.iso(repeatStart),
            endDate: repeatEnds ? MacDue.iso(repeatEnd) : nil
        ))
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
            when = withTime(parsed)
        }
        if let raw = task.hardDeadline, let parsed = ISO.date(raw) {
            deadlineOn = true
            deadline = withTime(parsed)
        }
        importance = task.importance ?? "medium"
        effort = task.effort ?? ""
        bucketId = task.bucketId ?? task.bucket?.id ?? ""
        Task {
            buckets = ((try? await model.api.get("buckets")) ?? []).filter { $0.archivedAt == nil }
            if bucketId.isEmpty, let home = buckets.first(where: \.isDefault) ?? buckets.first {
                bucketId = home.id
            }
            struct Loaded: Decodable { var recurrenceRule: MacRepeat? }
            if let full: Loaded = try? await model.api.get("tasks/\(task.id)"), let rule = full.recurrenceRule {
                repeats = true
                frequency = rule.frequency
                interval = max(1, rule.interval)
                weekdays = Set(rule.byWeekday)
                monthDay = rule.byMonthday ?? 1
                if let pos = rule.bySetPos, let weekday = rule.byWeekday.first {
                    monthByWeekday = true
                    setPos = pos
                    setWeekday = weekday
                }
                if let start = MacRepeatPhrase.day(rule.startDate) { repeatStart = start }
                if let end = rule.endDate.flatMap(MacRepeatPhrase.day) {
                    repeatEnds = true
                    repeatEnd = end
                }
            }
            repeatReady = true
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
            attentionDate: whenOn ? ISO.string(when) : nil,
            hardDeadline: deadlineOn ? ISO.string(deadline) : nil,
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
            if repeatReady {
                let _: MacTask = try await model.api.patch("tasks/\(task.id)", body: repeatBody)
            }
            await model.reload()
            onDone()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Save typed notes first, so Prep reads them and its summary line lands after them.
    private func openPrep() async {
        if notes != (task.notes ?? "") {
            struct NotesOnly: Encodable { let notes: String }
            let _: MacTask? = try? await model.api.patch("tasks/\(task.id)", body: NotesOnly(notes: notes))
        }
        showPrep = true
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
