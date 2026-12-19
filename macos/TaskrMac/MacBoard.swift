import SwiftUI

struct MacBoard: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.macColors) private var palette
    @State private var doneOpen = false
    @State private var doneLimit = 10
    @State private var followUpsOpen = false
    @State private var draft = ""
    @State private var searchOpen = false
    @State private var filtersOpen = false
    @State private var detail: MacTask?
    @State private var wide = false
    @State private var accountOpen = false
    @State private var recentOpen = false

    var body: some View {
        Group {
            if accountOpen {
                MacAccount(onClose: { accountOpen = false })
                    .environmentObject(model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let sideBySide = geo.size.width >= 820
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            header
                            list
                            if model.picking { pickBar } else { capture }
                        }
                        .frame(maxWidth: sideBySide && detail != nil ? 480 : .infinity, maxHeight: .infinity)
                        if sideBySide, let task = detail {
                            Divider()
                            MacDetail(task: task) { detail = nil }
                                .environmentObject(model)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .onAppear { wide = sideBySide }
                    .onChange(of: sideBySide) { _, on in wide = on }
                }
            }
        }
        .sheet(item: Binding(
            get: { accountOpen || wide ? nil : detail },
            set: { detail = $0 }
        )) { task in
            MacDetail(task: task) { detail = nil }
                .environmentObject(model)
                .frame(width: 480, height: 640)
        }
        .sheet(isPresented: $recentOpen) {
            MacRecentSheet()
                .environmentObject(model)
        }
        .sheet(isPresented: $followUpsOpen) {
            MacPendingSheet { await model.reload() }
                .environmentObject(model)
                .frame(width: 560, height: 640)
        }
        .sheet(isPresented: $model.talkOpen) {
            MacTalk()
                .environmentObject(model)
        }
        .onChange(of: model.incoming?.id) { _, _ in
            guard let task = model.incoming else { return }
            accountOpen = false
            detail = task
            model.incoming = nil
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Taskr")
                    .font(.system(size: 26, weight: .bold))
                    .kerning(-0.5)
                    .foregroundStyle(palette.ink)
                Spacer()
                icon("checklist", model.picking ? "Cancel select" : "Select", on: model.picking) {
                    model.picked = []
                    model.picking.toggle()
                }
                icon("clock.arrow.circlepath", "Recent") { recentOpen = true }
                icon("magnifyingglass", "Search", on: searchOpen || !model.search.isEmpty) { searchOpen.toggle() }
                icon("slider.horizontal.3", "Filters", on: filtersOpen || filtersOn) { filtersOpen.toggle() }
                icon("person.circle", "Account") { accountOpen = true }
            }
            HStack {
                Menu {
                    ForEach(SideList.allCases) { item in
                        Button(item.label) { model.list = item }
                    }
                } label: {
                    menuLabel(model.list.label)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                Spacer()
                Menu {
                    Button("All buckets") { model.bucketSpot = "" }
                    ForEach(openBuckets) { bucket in
                        Button { model.bucketSpot = bucket.id } label: {
                            if let dot = Color(hex: bucket.color) {
                                Label(bucket.name, systemImage: "circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(dot, palette.ink)
                            } else {
                                Text(bucket.name)
                            }
                        }
                    }
                    Divider()
                    Button("Archive") { model.bucketSpot = "__archive" }
                } label: {
                    menuLabel(bucketLabel, dot: selectedBucketColor)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .onChange(of: model.list) { _, _ in Task { await model.reload() } }
            .onChange(of: model.bucketSpot) { _, _ in Task { await model.reload() } }
            if searchOpen || !model.search.isEmpty {
                TextField("Search...", text: $model.search)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await model.reload() } }
                    .onChange(of: model.search) { _, _ in Task { await model.reload() } }
            }
            if filtersOpen {
                filters
            }
            if model.bucketSpot != "__archive", let warning = model.readWarning {
                Button { Task { await model.dismissReadWarning() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(warning.title)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(red: 0.73, green: 0.38, blue: 0.36).opacity(0.18))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if model.bucketSpot != "__archive", !model.followUps.isEmpty || model.meetingsToScan > 0 {
                Button { followUpsOpen = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.full")
                        Text(MacPendingLabel.text(pending: model.followUps.count, maybes: model.maybeCount, meetings: model.meetingsToScan))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let error = model.error {
                Text(error).font(.caption).foregroundStyle(palette.danger)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.list == .all {
                Picker("Status", selection: $model.statusFilter) {
                    Text("Open").tag("")
                    Text("Captured").tag("captured")
                    Text("Active").tag("active")
                    Text("Completed").tag("completed")
                    Text("Dropped").tag("dropped")
                }
                .pickerStyle(.segmented)
                .onChange(of: model.statusFilter) { _, _ in Task { await model.reload() } }
            }
            HStack {
                chip(model.hideWork ? "Work hidden" : "Hide work", on: model.hideWork) {
                    model.setHideWork(!model.hideWork)
                }
                chip(model.hideFinished ? "Finished hidden" : "Hide finished", on: model.hideFinished) {
                    model.setHideFinished(!model.hideFinished)
                }
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if model.bucketSpot == "__archive" {
                    archiveRows
                } else if model.list == .today {
                    todayRows
                } else if model.list == .all {
                    everythingRows
                } else {
                    horizonRows
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.35), value: model.landedLine)
        }
    }

    @ViewBuilder
    private var landedCaption: some View {
        if let line = model.landedLine {
            Text(line)
                .font(.subheadline)
                .foregroundStyle(palette.muted)
                .padding(.top, 2)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var todayRows: some View {
        if let pulse = model.pulse, pulse.available {
            MacPulseCard(pulse: pulse)
        }
        landedCaption
        if pending.isEmpty && pendingOccurrences.isEmpty && tomorrowPending.isEmpty && doneHere.isEmpty {
            Text("Nothing for today.")
                .foregroundStyle(palette.muted)
                .padding(.top, 8)
        }
        ForEach(pending) { task in
            taskRow(task, place: .today)
        }
        ForEach(pendingOccurrences) { item in
            occurrenceRow(item)
        }
        if !tomorrowPending.isEmpty || !tomorrowOccurrences.isEmpty {
            Text("Tomorrow")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.ink)
                .padding(.top, 8)
            ForEach(tomorrowPending) { task in
                taskRow(task, place: .tomorrow)
            }
            ForEach(tomorrowOccurrences) { item in
                occurrenceRow(item)
            }
        }
        doneBucket
    }

    @ViewBuilder
    private var everythingRows: some View {
        let stacks = horizonStacks
        if model.landedPlace == nil {
            landedCaption
        }
        if stacks.allSatisfy({ $0.1.isEmpty }) && pastOccurrences.isEmpty && pendingOccurrences.isEmpty {
            Text("Nothing here.")
                .foregroundStyle(palette.muted)
                .padding(.top, 8)
        }
        ForEach(Array(stacks.enumerated()), id: \.element.0.id) { index, stack in
            if stack.1.isEmpty, stack.0 == .tomorrow {
                Text("Nothing for tomorrow.")
                    .font(.subheadline)
                    .foregroundStyle(palette.muted)
                    .padding(.top, index == 0 ? 4 : 8)
            } else if stack.0 == .past, stack.1.isEmpty, pastOccurrences.isEmpty {
                EmptyView()
            } else if !stack.1.isEmpty || (stack.0 == .past && !pastOccurrences.isEmpty) {
                Text(stack.0.label)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .padding(.top, index == 0 ? 4 : 12)
                if model.landedPlace == stack.0.rawValue {
                    landedCaption
                }
                ForEach(stack.1) { task in
                    taskRow(task, place: stack.0)
                }
                if stack.0 == .past {
                    ForEach(pastOccurrences) { item in
                        occurrenceRow(item)
                    }
                }
            }
        }
        doneBucket
    }

    @ViewBuilder
    private var horizonRows: some View {
        landedCaption
        if pending.isEmpty && pendingOccurrences.isEmpty && doneHere.isEmpty {
            Text("Nothing here.")
                .foregroundStyle(palette.muted)
                .padding(.top, 8)
        }
        ForEach(pending) { task in
            taskRow(task, place: Horizon(rawValue: model.list.rawValue) ?? .later)
        }
        ForEach(pendingOccurrences) { item in
            occurrenceRow(item)
        }
        doneBucket
    }

    @ViewBuilder
    private var archiveRows: some View {
        if model.archived.isEmpty {
            Text("Nothing archived.")
                .foregroundStyle(palette.muted)
                .padding(.top, 8)
        }
        ForEach(model.archived) { task in
            HStack {
                Text(task.title)
                    .foregroundStyle(palette.ink)
                    .lineLimit(2)
                Spacer()
                Button("Put back") { Task { await model.reopen(task.id) } }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accent)
            }
            .padding(10)
            .background(palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
        }
    }

    private var doneTaskSlice: [MacTask] { Array(doneHere.prefix(doneLimit)) }
    private var doneOccurrenceSlice: [MacOccurrence] {
        Array(doneOccurrences.prefix(max(0, doneLimit - doneHere.count)))
    }
    private var doneHasMore: Bool {
        doneTaskSlice.count + doneOccurrenceSlice.count < doneHere.count + doneOccurrences.count
    }

    @ViewBuilder
    private var doneBucket: some View {
        if !doneHere.isEmpty || !doneOccurrences.isEmpty {
            Button {
                if doneOpen {
                    doneOpen = false
                } else {
                    doneLimit = 10
                    doneOpen = true
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.success)
                    Text("Done").font(.body.weight(.semibold)).foregroundStyle(palette.ink)
                    Text("\(doneHere.count + doneOccurrences.count)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.muted)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(doneOpen ? 0 : -90))
                        .foregroundStyle(palette.muted)
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            if doneOpen {
                ForEach(doneTaskSlice) { task in
                    taskRow(task, place: model.list == .today ? .today : place(of: task))
                }
                ForEach(doneOccurrenceSlice) { item in
                    occurrenceRow(item)
                }
                if doneHasMore {
                    Color.clear.frame(height: 1).onAppear { doneLimit += 10 }
                }
            }
        }
    }

    private var pickBar: some View {
        HStack {
            Button("Cancel") {
                model.picked = []
                model.picking = false
            }
            Spacer()
            Button(role: .destructive) {
                Task { await model.dropPicked() }
            } label: {
                Text(model.picked.isEmpty ? "Delete" : "Delete \(model.picked.count)")
            }
            .disabled(model.picked.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func taskRow(_ task: MacTask, place: Horizon) -> some View {
        if model.picking {
            let on = model.picked.contains(task.id)
            let canPick = !task.id.hasPrefix("local-")
            HStack(spacing: 8) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(on ? palette.accent : palette.muted)
                MacTaskLine(task: task, zone: model.user?.timezone, done: task.status == "completed", overdue: MacDue.task(task, zone: model.user?.timezone)) {
                } open: {}
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard canPick else { return }
                if on { model.picked.remove(task.id) } else { model.picked.insert(task.id) }
            }
            .id(task.id + place.rawValue)
        } else {
            swipeableRow(task, place: place)
        }
    }

    private func swipeableRow(_ task: MacTask, place: Horizon) -> some View {
        MacTaskLine(task: task, zone: model.user?.timezone, done: task.status == "completed", overdue: MacDue.task(task, zone: model.user?.timezone)) {
            await model.toggle(task)
        } open: {
            guard !task.id.hasPrefix("local-") else { return }
            detail = task
        }
        .modifier(MacRowSwipe(
            place: place,
            enabled: task.status != "completed" && !task.id.hasPrefix("local-"),
            onMove: { horizon, label in Task { await model.move(task, horizon: horizon, label: label) } },
            onArchive: { Task { await model.archive(task) } },
            onDelete: { Task { await model.drop(task) } }
        ))
        .contextMenu {
            if task.status != "completed" {
                Button("Today") { Task { await model.move(task, horizon: "today", label: "Today") } }
                Button("Tomorrow") { Task { await model.move(task, horizon: "tomorrow", label: "Tomorrow") } }
                Button("Upcoming") { Task { await model.move(task, horizon: "nextWeek", label: "Upcoming") } }
                Button("Later") { Task { await model.move(task, horizon: "later", label: "Later") } }
                Button("Waiting") { Task { await model.move(task, horizon: "waiting", label: "Waiting") } }
                Divider()
                Button("Archive") { Task { await model.archive(task) } }
                Button("Delete", role: .destructive) { Task { await model.drop(task) } }
            }
        }
        .id(task.id + place.rawValue)
    }

    private func occurrenceRow(_ item: MacOccurrence) -> some View {
        MacTaskLine(
            task: item.task ?? MacTask(id: item.taskId, title: "Task", status: item.status),
            zone: model.user?.timezone,
            done: item.status == "completed",
            overdue: MacDue.occurrence(item, zone: model.user?.timezone),
            overdueNote: MacDue.note(item),
            repeatLine: item.task?.recurrenceRule.map(MacRepeatPhrase.line)
        ) {
            await model.toggle(item)
        } open: {
            if let task = item.task { detail = task }
        }
    }

    private var capture: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    model.talkOpen = true
                } label: {
                    Label("Talk", systemImage: "waveform")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(model.talkOpen ? palette.danger : palette.accent)
                        .foregroundStyle(palette.onAccent)
                        .clipShape(Capsule())
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .help("Talk")
                .accessibilityLabel("Talk")

                HStack(spacing: 8) {
                    TextField("Add a task...", text: $draft)
                        .textFieldStyle(.plain)
                        .onSubmit { Task { await send() } }
                    Button {
                        Task { await send() }
                    } label: {
                        Image(systemName: "arrow.right")
                            .font(.body.weight(.medium))
                            .frame(width: 28, height: 28)
                            .background(draft.isEmpty ? palette.chip : palette.accent)
                            .foregroundStyle(draft.isEmpty ? palette.muted : palette.onAccent)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.leading, 8)
                .padding(5)
                .background(palette.surface)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(palette.border))
            }
        }
        .padding(12)
        .background {
            LinearGradient(colors: [palette.bg.opacity(0), palette.bg], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35))
        }
    }

    private func send() async {
        let text = draft
        draft = ""
        await model.capture(text)
        if model.error != nil { draft = text }
    }

    private var openBuckets: [MacBucket] {
        model.buckets.filter { $0.archivedAt == nil }.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var bucketLabel: String {
        if model.bucketSpot == "__archive" { return "Archive" }
        if model.bucketSpot.isEmpty { return "All buckets" }
        return openBuckets.first { $0.id == model.bucketSpot }?.name ?? "All buckets"
    }

    private var selectedBucketColor: Color? {
        guard model.bucketSpot != "__archive" else { return nil }
        return Color(hex: openBuckets.first { $0.id == model.bucketSpot }?.color)
    }

    private var filtersOn: Bool {
        model.hideWork || model.hideFinished || !model.statusFilter.isEmpty
    }

    private var pending: [MacTask] {
        let loaded = model.tasks
        let ids = Set(loaded.map(\.id) + model.tomorrowTasks.map(\.id))
        let locals = model.localAdds.compactMap { add -> MacTask? in
            if let sid = add.serverId, ids.contains(sid) { return nil }
            if !model.search.isEmpty, !add.task.title.localizedCaseInsensitiveContains(model.search) { return nil }
            if model.list == .today, add.serverId != nil, place(of: add.task) != .today { return nil }
            return add.task
        }
        let open = model.statusFilter == "completed" ? loaded : (locals + loaded).filter { $0.status != "completed" }
        let listed = model.list == .today ? open.filter { $0.status == "active" } : open
        return listed.filter { inSpot($0.bucketId) }
    }

    private var pendingOccurrences: [MacOccurrence] {
        model.occurrences.filter { item in
            inSpot(item.task?.bucketId) && item.status != "completed"
        }
    }

    private var tomorrowPending: [MacTask] {
        let ids = Set(model.tomorrowTasks.map(\.id))
        let locals = model.localAdds.compactMap { add -> MacTask? in
            guard add.serverId != nil, place(of: add.task) == .tomorrow else { return nil }
            if let sid = add.serverId, ids.contains(sid) { return nil }
            guard inSpot(add.task.bucketId) else { return nil }
            return add.task
        }
        return locals + model.tomorrowTasks.filter { $0.status == "active" && inSpot($0.bucketId) }
    }

    private var tomorrowOccurrences: [MacOccurrence] {
        model.tomorrowOccurrences.filter { $0.status == "pending" && inSpot($0.task?.bucketId) }
    }

    private var doneHere: [MacTask] {
        guard model.statusFilter != "completed" else { return [] }
        return model.finished.filter { task in
            guard inSpot(task.bucketId), task.status == "completed" else { return false }
            if !model.search.isEmpty, !task.title.localizedCaseInsensitiveContains(model.search) { return false }
            if model.list == .all { return true }
            return place(of: task).rawValue == model.list.rawValue
        }
        .sorted { ($0.completedAt ?? "") > ($1.completedAt ?? "") }
    }

    private var doneOccurrences: [MacOccurrence] {
        guard model.statusFilter != "completed" else { return [] }
        return model.occurrences.filter { $0.status == "completed" && inSpot($0.task?.bucketId) }
    }

    private var horizonStacks: [(Horizon, [MacTask])] {
        Horizon.allCases.map { horizon in
            (horizon, pending.filter { place(of: $0) == horizon })
        }
    }

    private func inSpot(_ bucketId: String?) -> Bool {
        if model.hideWork, let bucketId, let bucket = model.buckets.first(where: { $0.id == bucketId }),
           bucket.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "work" {
            return false
        }
        if model.bucketSpot.isEmpty || model.bucketSpot == "__archive" { return true }
        return bucketId == model.bucketSpot
    }

    private var pastOccurrences: [MacOccurrence] {
        guard model.list == .all else { return [] }
        return model.occurrences.filter { $0.status != "completed" && inSpot($0.task?.bucketId) }
    }

    private func place(of task: MacTask) -> Horizon {
        if let wait = task.waitingOn, !wait.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .waiting }
        let raw = task.attentionDate ?? task.hardDeadline
        guard let raw, let instant = ISO.date(raw) else { return .later }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let day = cal.startOfDay(for: instant)
        let today = cal.startOfDay(for: Date())
        if day < today, let rule = task.recurrenceRule, let next = MacRepeatPhrase.nextDate(rule, from: today) {
            return bucket(next, today: today, cal: cal)
        }
        return bucket(day, today: today, cal: cal)
    }

    private func bucket(_ day: Date, today: Date, cal: Calendar) -> Horizon {
        if day < today { return .past }
        if day == today { return .today }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: today), day == tomorrow { return .tomorrow }
        guard let upcomingStart = cal.date(byAdding: .day, value: 2, to: today) else { return .later }
        let weekday = cal.component(.weekday, from: today)
        let thisWeekStart = cal.date(byAdding: .day, value: -(weekday - 1), to: today) ?? today
        let upcomingEnd = cal.date(byAdding: .day, value: 13, to: thisWeekStart) ?? upcomingStart
        if day >= cal.startOfDay(for: upcomingStart) && day <= cal.startOfDay(for: upcomingEnd) { return .nextWeek }
        return .later
    }

    private func menuLabel(_ title: String, dot: Color? = nil) -> some View {
        HStack(spacing: 4) {
            if let dot {
                Circle().fill(dot).frame(width: 8, height: 8)
            }
            // Plain text and a small caret, like the phone, instead of a big menu button.
            Text(title).font(.system(size: 15, weight: .medium)).lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.accent)
        }
        .foregroundStyle(palette.ink)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func icon(_ symbol: String, _ help: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(on ? palette.accent : palette.ink)
                .background(on ? palette.accent.opacity(0.16) : palette.chip, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(on ? palette.accent : palette.chip)
                .foregroundStyle(on ? palette.onAccent : palette.ink)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct MacTaskLine: View {
    @Environment(\.macColors) private var palette
    let task: MacTask
    let zone: String?
    let done: Bool
    var overdue = false
    var overdueNote: String? = nil
    var repeatLine: String? = nil
    let toggle: () async -> Void
    let open: () -> Void
    @State private var poof = false
    @State private var fading = false
    @State private var stamp: String?
    @State private var fullHeight: CGFloat = 0

    var body: some View {
        row
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { remember(proxy.size.height) }
                        .onChange(of: proxy.size.height) { _, height in remember(height) }
                }
            }
            .frame(height: fading ? 0 : (fullHeight > 0 ? fullHeight : nil), alignment: .top)
            .clipped()
            .padding(.bottom, fading ? -12 : 0)
            .opacity(fading ? 0 : 1)
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                Task { await mark() }
            } label: {
                Image(systemName: done || poof ? "checkmark.circle.fill" : "circle")
                    .font(.title2.weight(.light))
                    .foregroundStyle(done || poof ? palette.success : palette.muted)
                    .frame(width: 28, height: 28)
                    .scaleEffect(poof ? 1.15 : 1)
            }
            .buttonStyle(.plain)
            .disabled(stamp != nil)
            Button(action: open) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(done || stamp != nil ? palette.ink.opacity(0.82) : palette.ink)
                        .strikethrough(done || stamp != nil, color: palette.muted.opacity(0.45))
                        .multilineTextAlignment(.leading)
                    if let stamp {
                        Text(stamp)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(stamp == "Done" ? palette.success : palette.muted)
                    }
                    if hasMeta { meta }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(stamp != nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture {
            if stamp == nil { open() }
        }
        .background {
            ZStack {
                palette.surface
                if poof { palette.success.opacity(0.12) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        // Late lines get a soft rose edge that follows the rounded corners.
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(
            poof ? palette.success.opacity(0.28) : overdue && !done ? palette.danger.opacity(0.5) : palette.border
        ))
        .offset(y: poof ? -8 : 0)
        .animation(.easeOut(duration: 0.55), value: poof)
        .overlay { if poof { MacSparkleBurst(moving: !fading).allowsHitTesting(false) } }
    }

    private var schedule: String? { repeatLine ?? task.recurrenceRule.map(MacRepeatPhrase.line) }

    private var hasMeta: Bool {
        overdue || schedule != nil || task.bucket != nil || task.importance == "high" || task.effort != nil || task.estimateMinutes != nil
            || whenLabel != nil
            || !(task.waitingOn ?? "").isEmpty || !(task.notes ?? "").isEmpty
            || task.featureRequest != nil
            || PrepMark.label(task.preps) != nil
            || (done && ISO.doneIn(from: task.createdAt, to: task.completedAt) != nil)
    }

    private var madeStamp: Bool {
        guard let attention = task.attentionDate.flatMap(ISO.date),
              let created = task.createdAt.flatMap(ISO.date) else { return false }
        return abs(attention.timeIntervalSince(created)) < 15
    }

    private var meta: some View {
        HStack(spacing: 6) {
            if task.importance == "high" { pill("Important", tint: palette.lilac) }
            if let effort = task.effort { pill("\(effort.capitalized) effort") }
            if overdue && !done { latePill("Overdue") }
            if let label = overdueNote ?? whenLabel { pill(label, tint: palette.amber) }
            if let schedule { pill(schedule) }
            if let wait = task.waitingOn, !wait.isEmpty { pill("Waiting: \(wait)") }
            if let minutes = task.estimateMinutes { pill("~\(minutes)m") }
            if done, let span = ISO.doneIn(from: task.createdAt, to: task.completedAt) { pill(span) }
            if let bucket = task.bucket, !bucket.name.isEmpty { bucketPill(bucket) }
            if let notes = task.notes, !notes.isEmpty { pill("Has notes") }
            if let mark = task.featureRequest { featurePill(mark) }
            if let prep = PrepMark.label(task.preps) { pill(prep) }
        }
        .font(.caption2)
    }

    private var whenLabel: String? {
        if let scheduled = task.attentionDate.flatMap(ISO.date), !madeStamp {
            return dayText(scheduled, due: false)
        }
        guard let deadline = task.hardDeadline.flatMap(ISO.date) else { return nil }
        return dayText(deadline, due: true)
    }

    private func latePill(_ text: String) -> some View {
        pill(text, tint: palette.danger)
    }

    private func dayText(_ date: Date, due: Bool) -> String {
        let time = MacDay.isDateOnly(date, zone: zone) ? nil : date
        let day = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let text = time == nil ? day : "\(day) \(date.formatted(date: .omitted, time: .shortened))"
        return due ? "Due \(text)" : text
    }

    /// Filled, no outline. Plain pills are quiet; tinted ones take their color.
    private func pill(_ text: String, tint: Color? = nil) -> some View {
        Text(text)
            .fontWeight(.medium)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.map { $0.opacity(0.14) } ?? palette.chip)
            .clipShape(Capsule())
            .foregroundStyle(tint ?? palette.muted)
    }

    @ViewBuilder
    private func featurePill(_ mark: MacFeature) -> some View {
        let label = mark.status == "ready" ? "Ready" : (mark.status == "queued" || mark.status == "running" ? "Building" : "Saved")
        if mark.status == "ready", let raw = mark.prUrl, let url = URL(string: raw) {
            Link(destination: url) { pill(label) }
        } else {
            pill(label)
        }
    }

    private func bucketPill(_ bucket: MacBucket) -> some View {
        let rgb = bucket.color.flatMap(MacColors.components)
        let fill = rgb.map { palette.isDark ? Color(rgb: $0).opacity(0.18) : MacColors.mix($0, (1, 1, 1), towardB: 0.72) }
        let ink = rgb.map { palette.isDark ? MacColors.mix($0, (1, 1, 1), towardB: 0.35) : MacColors.readable($0) }
        return Text(bucket.name)
            .fontWeight(.medium)
            .foregroundStyle(ink ?? palette.muted)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(fill ?? palette.chip)
            .clipShape(Capsule())
    }

    private func mark() async {
        guard stamp == nil else { return }
        if done {
            await toggle()
            return
        }
        // Animate first — reload removes this row, so wait until fade finishes.
        stamp = "Done"
        poof = true
        try? await Task.sleep(nanoseconds: 420_000_000)
        withAnimation(.easeOut(duration: 0.32)) { fading = true }
        try? await Task.sleep(nanoseconds: 360_000_000)
        await toggle()
    }

    private func remember(_ height: CGFloat) {
        guard !fading, height > 1 else { return }
        fullHeight = height
    }
}

private struct MacSparkleBurst: View {
    var moving: Bool
    @Environment(\.macColors) private var palette
    @State private var fly = false
    @State private var twinkle = false
    private let spots: [(CGFloat, CGFloat)] = [(-28, -24), (22, -30), (36, -8), (-8, -36), (30, 8), (-34, 4), (8, -16), (18, -40)]

    var body: some View {
        ZStack {
            ForEach(Array(spots.enumerated()), id: \.offset) { index, spot in
                Image(systemName: "sparkle")
                    .font(.caption)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(palette.success.opacity(spot.0 > 0 ? 1 : 0.72))
                    .scaleEffect(fly ? (twinkle && index.isMultiple(of: 2) ? 0.65 : 1) : 0.15)
                    .opacity(fly ? (twinkle && !index.isMultiple(of: 2) ? 0.3 : 1) : 0)
                    .offset(x: fly ? spot.0 : spot.0 * 0.12, y: fly ? spot.1 : spot.1 * 0.12)
                    .animation(moving ? .easeInOut(duration: 0.42).repeatForever(autoreverses: true) : nil, value: twinkle)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.leading, 18)
        .onAppear {
            withAnimation(.easeOut(duration: 0.4)) { fly = true }
            twinkle = true
        }
        .onChange(of: moving) { _, moving in
            guard !moving else { return }
            var stop = Transaction()
            stop.disablesAnimations = true
            withTransaction(stop) { twinkle = false }
        }
    }
}

private struct MacPulseCard: View {
    @Environment(\.macColors) private var palette
    let pulse: MacPulse

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Stats").font(.body.weight(.semibold)).foregroundStyle(palette.ink)
            HStack(alignment: .top) {
                cell("Made", "\(pulse.made)", "\(pulse.madeThisWeek) this week")
                cell("Solved", "\(pulse.solved)", "\(pulse.solvedThisWeek) this week")
            }
            HStack(alignment: .top) {
                cell("Typical", typical.value, typical.note)
                cell("Versus due", due.value, due.note)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
    }

    private func cell(_ label: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(palette.muted)
            Text(value).font(.title3.weight(.medium)).foregroundStyle(palette.ink)
            Text(note).font(.caption).foregroundStyle(palette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var typical: (value: String, note: String) {
        guard let minutes = pulse.typicalSolveMinutes else { return ("—", "Finish one") }
        if minutes < 1 { return ("Under 1 min", "to finish") }
        return (span(minutes), "to finish")
    }

    private var due: (value: String, note: String) {
        guard pulse.dueCompared > 0, let median = pulse.dueMedianMinutes else { return ("—", "No due date yet") }
        let note = pulse.dueEarly == 0 && pulse.dueLate == 0 ? "On the day" : "\(pulse.dueEarly) early · \(pulse.dueLate) late"
        if abs(median) < 1 { return ("On time", note) }
        if median < 0 { return ("\(span(-median)) early", note) }
        return ("\(span(median)) late", note)
    }

    private func span(_ minutes: Int) -> String {
        if minutes < 60 { return minutes == 1 ? "1 min" : "\(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return hours == 1 ? "1 hour" : "\(hours) hours" }
        let days = hours / 24
        return days == 1 ? "1 day" : "\(days) days"
    }
}

enum MacDay {
    static func isDateOnly(_ date: Date, zone: String?) -> Bool {
        var calendars = [Calendar.current]
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        calendars.append(utc)
        if let zone, let timeZone = TimeZone(identifier: zone) {
            var account = Calendar(identifier: .gregorian)
            account.timeZone = timeZone
            calendars.append(account)
        }
        return calendars.contains { calendar in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return parts.hour == 0 && parts.minute == 0
        }
    }

    /// The calendar day a date-only stamp means, as noon on that day in the Mac zone.
    /// A day saved as midnight in the account zone or UTC can fall on the evening before here.
    static func intendedDay(_ date: Date, zone: String?) -> Date {
        var calendars = [Calendar.current]
        if let zone, let timeZone = TimeZone(identifier: zone) {
            var account = Calendar(identifier: .gregorian)
            account.timeZone = timeZone
            calendars.append(account)
        }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        calendars.append(utc)
        guard let calendar = calendars.first(where: { calendar in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return parts.hour == 0 && parts.minute == 0
        }) else { return date }
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        parts.hour = 12
        parts.minute = 0
        return Calendar.current.date(from: parts) ?? date
    }

    static func phrase(_ date: Date, time: Date?) -> String {
        let day = date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        guard let time else { return day }
        return "\(day) · \(time.formatted(date: .omitted, time: .shortened))"
    }

    static func combine(day: Date, time: Date?) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        if let time {
            let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
            parts.hour = clock.hour
            parts.minute = clock.minute
        } else {
            parts.hour = 0
            parts.minute = 0
        }
        return Calendar.current.date(from: parts) ?? day
    }
}
