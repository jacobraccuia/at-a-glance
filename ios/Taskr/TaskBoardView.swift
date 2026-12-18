import SwiftUI

struct TaskBoardView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @Binding var view: BoardView
    @Binding var accountOpen: Bool
    /// Last payload per view. A tab switch paints this, then refreshes behind it.
    private struct BoardCache {
        var tasks: [TaskItem] = []
        var occurrences: [TaskOccurrence] = []
        var tomorrowTasks: [TaskItem] = []
        var tomorrowOccurrences: [TaskOccurrence] = []
        var finished: [TaskItem] = []
    }
    @State private var store: [String: BoardCache] = [:]
    @State private var fetchGen: [String: Int] = [:]
    @State private var buckets: [Bucket] = []
    @State private var search = ""
    @State private var statusFilter = ""
    @State private var filtersOpen = false
    @State private var searchOpen = false
    @State private var error: String?
    /// Set when the saved list is older than 5 minutes and the refresh failed.
    @State private var staleNote: String?
    @State private var detail: TaskItem?
    @State private var recentOpen = false
    @State private var pulse: TaskPulse?
    @State private var followUps: [ReviewCandidate] = []
    /// Possible tasks from recent meetings, scanned in Pending under each meeting's name.
    @State private var maybeCount = 0
    @State private var meetingsToScan = 0
    @State private var followUpsOpen = false
    @State private var readWarning: IntegrationNotice?
    /// Starts shut. Opening shows a short page, then more as that page reaches the screen.
    @State private var doneOpen = false
    @State private var doneLimit = 10

    private var tasks: [TaskItem] {
        let loaded = shown.tasks
        let ids = Set(loaded.map(\.id) + shown.tomorrowTasks.map(\.id))
        let locals = model.localAdds.compactMap { add -> TaskItem? in
            if let sid = add.serverId, ids.contains(sid) { return nil }
            if !search.isEmpty, !add.task.title.localizedCaseInsensitiveContains(search) { return nil }
            if view == .today, add.serverId != nil, place(of: add.task) != .today { return nil }
            return add.task
        }
        return locals + loaded
    }
    private var occurrences: [TaskOccurrence] { shown.occurrences }
    private var tomorrowTasks: [TaskItem] { shown.tomorrowTasks }
    private var tomorrowOccurrences: [TaskOccurrence] { shown.tomorrowOccurrences }

    /// Last item in the bucket menu. Not a real bucket id.
    private static let archiveSpot = "__archive"
    private var showingArchive: Bool { model.bucketSpot == Self.archiveSpot }

    private var pending: [TaskItem] {
        let open = statusFilter == "completed" ? tasks : tasks.filter { $0.status != .completed }
        let listed = view == .today ? open.filter { $0.status == .active } : open
        return listed.filter { inSpot($0.bucketId) }
    }
    /// Finished tasks for this list. Shown in the Done bucket even when Hide finished is on.
    private var finishedHere: [TaskItem] {
        guard statusFilter != "completed" else { return [] }
        let rows = shown.finished.filter { task in
            guard inSpot(task.bucketId), task.status == .completed else { return false }
            if !search.isEmpty && !task.title.localizedCaseInsensitiveContains(search) { return false }
            if view == .all { return true }
            return place(of: task) == view
        }
        return rows.sorted { ($0.completedAt ?? "") > ($1.completedAt ?? "") }
    }
    private var pendingOccurrences: [TaskOccurrence] {
        occurrences.filter { item in
            guard inSpot(item.task?.bucketId) else { return false }
            if item.status == .completed { return false }
            return item.status == .pending || view != .today
        }
    }
    private var tomorrowPending: [TaskItem] {
        let ids = Set(tomorrowTasks.map(\.id))
        let locals = model.localAdds.compactMap { add -> TaskItem? in
            guard add.serverId != nil, place(of: add.task) == .tomorrow else { return nil }
            if let sid = add.serverId, ids.contains(sid) { return nil }
            guard inSpot(add.task.bucketId) else { return nil }
            return add.task
        }
        return locals + tomorrowTasks.filter { $0.status == .active && inSpot($0.bucketId) }
    }
    private var tomorrowPendingOccurrences: [TaskOccurrence] {
        tomorrowOccurrences.filter { $0.status == .pending && inSpot($0.task?.bucketId) }
    }
    /// Everything, stacked Past → Today → Tomorrow → Upcoming → Later. Past hides when empty. Tomorrow stays.
    private struct HorizonStack: Identifiable {
        let horizon: BoardView
        let tasks: [TaskItem]
        var id: String { horizon.rawValue }
    }

    private var horizonStacks: [HorizonStack] {
        let order: [BoardView] = [.past, .today, .tomorrow, .nextWeek, .later, .waiting]
        return order.compactMap { horizon in
            let rows = pending.filter { place(of: $0) == horizon }
            if horizon == .past, rows.isEmpty, pastOccurrences.isEmpty { return nil }
            if rows.isEmpty && horizon != .tomorrow && horizon != .past { return nil }
            return HorizonStack(horizon: horizon, tasks: rows)
        }
    }

    private var pastOccurrences: [TaskOccurrence] {
        guard view == .all else { return [] }
        return occurrences.filter { $0.status == .pending && inSpot($0.task?.bucketId) }
    }

    /// Same windows as the server. Attention date, else deadline. Before today is Past. No date, or past Upcoming, is Later.
    private func place(of task: TaskItem) -> BoardView {
        if let wait = task.waitingOn, !wait.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .waiting }
        let raw = task.attentionDate ?? task.hardDeadline
        guard let raw, let instant = ISO8601.date(raw) else { return .later }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let day = cal.startOfDay(for: instant)
        let today = cal.startOfDay(for: Date())
        if day < today, let rule = task.recurrenceRule, let next = RepeatPhrase.nextDate(rule, from: today) {
            return bucket(next, today: today, cal: cal)
        }
        return bucket(day, today: today, cal: cal)
    }

    private func bucket(_ day: Date, today: Date, cal: Calendar) -> BoardView {
        if day < today { return .past }
        if day == today { return .today }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: today), day == tomorrow { return .tomorrow }
        guard let upcomingStart = cal.date(byAdding: .day, value: 2, to: today) else { return .later }
        let weekday = cal.component(.weekday, from: today)
        let thisWeekStart = cal.date(byAdding: .day, value: -(weekday - 1), to: today) ?? today
        let upcomingEnd = cal.date(byAdding: .day, value: 13, to: thisWeekStart) ?? upcomingStart
        let start = cal.startOfDay(for: upcomingStart)
        let end = cal.startOfDay(for: upcomingEnd)
        if day >= start && day <= max(start, end) { return .nextWeek }
        return .later
    }

    private var finishedOccurrences: [TaskOccurrence] {
        guard statusFilter != "completed", view == .today || view == .all else { return [] }
        return occurrences.filter { $0.status == .completed && inSpot($0.task?.bucketId) }
    }

    private var doneTaskSlice: [TaskItem] { Array(finishedHere.prefix(doneLimit)) }
    private var doneOccurrenceSlice: [TaskOccurrence] {
        Array(finishedOccurrences.prefix(max(0, doneLimit - finishedHere.count)))
    }
    private var doneHasMore: Bool {
        doneTaskSlice.count + doneOccurrenceSlice.count < finishedHere.count + finishedOccurrences.count
    }

    /// Finished tasks sit in their own card. Hide finished does not remove it.
    @ViewBuilder
    private var doneBucket: some View {
        if !finishedHere.isEmpty || !finishedOccurrences.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    if doneOpen {
                        doneOpen = false
                    } else {
                        doneLimit = 10
                        doneOpen = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(palette.success)
                        Text("Done")
                            .font(.headline)
                            .foregroundStyle(palette.ink)
                        Text("\(finishedHere.count + finishedOccurrences.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.muted)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.muted)
                            .rotationEffect(.degrees(doneOpen ? 0 : -90))
                            .animation(.easeOut(duration: 0.2), value: doneOpen)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if doneOpen {
                    ForEach(doneTaskSlice) { task in
                        TaskRowView(task: task, place: view == .all ? place(of: task) : view, onChange: { await reload() }, onOpen: { detail = task })
                    }
                    ForEach(doneOccurrenceSlice) { item in
                        OccurrenceRowView(occurrence: item, onChange: { await reload() })
                    }
                    if doneHasMore {
                        Color.clear
                            .frame(height: 1)
                            .onAppear { doneLimit += 10 }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(palette.border))
            .padding(.top, 8)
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

    /// Bucket pages are a local filter. The list was already loaded.
    private func inSpot(_ bucketId: String?) -> Bool {
        if model.hideWork, let bucketId, let bucket = buckets.first(where: { $0.id == bucketId }), isWorkName(bucket.name) {
            return false
        }
        if model.bucketSpot.isEmpty { return true }
        return bucketId == model.bucketSpot
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                titleRow
                if let readWarning, !showingArchive {
                    Button {
                        Task { await dismissWarning(readWarning) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text(readWarning.title)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Color(red: 0.73, green: 0.38, blue: 0.36).opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
                if !showingArchive && (!followUps.isEmpty || meetingsToScan > 0) {
                    Button {
                        followUpsOpen = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "tray.full")
                            Text(PendingLabel.text(pending: followUps.count, maybes: maybeCount, meetings: meetingsToScan))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(palette.accentSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
                if showingArchive {
                    ArchiveList()
                } else {
                    if view == .today, let pulse, pulse.available {
                        PulseCard(pulse: pulse)
                    }
                    if let staleNote {
                        Text(staleNote).font(.footnote).foregroundStyle(palette.muted)
                    } else if let error {
                        Text(error).font(.footnote).foregroundStyle(palette.danger)
                    }
                    if !hasRows {
                        ProgressView()
                    }
                    if view == .all {
                        if hasRows && horizonStacks.isEmpty {
                            Text("Nothing here.").foregroundStyle(palette.muted)
                        }
                        if model.landedPlace == nil {
                            landedCaption
                        }
                        ForEach(Array(horizonStacks.enumerated()), id: \.element.id) { index, stack in
                            if stack.horizon == .tomorrow, stack.tasks.isEmpty {
                                Text("Nothing for tomorrow.")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.muted)
                                    .padding(.top, index == 0 ? 4 : 8)
                            } else if !stack.tasks.isEmpty || (stack.horizon == .past && !pastOccurrences.isEmpty) {
                                Text(stack.horizon.label)
                                    .font(.headline)
                                    .padding(.top, index == 0 ? 4 : 16)
                                if model.landedPlace == stack.horizon.rawValue {
                                    landedCaption
                                }
                                ForEach(stack.tasks) { task in
                                    TaskRowView(task: task, place: stack.horizon, onChange: { await reload() }, onOpen: { show(task) })
                                }
                                if stack.horizon == .past {
                                    ForEach(pastOccurrences) { item in
                                        OccurrenceRowView(occurrence: item, onChange: { await reload() })
                                    }
                                }
                            }
                        }
                    } else {
                    landedCaption
                    ForEach(pending) { task in
                        TaskRowView(task: task, place: view == .all ? .today : view, onChange: { await reload() }, onOpen: { show(task) })
                    }
                    ForEach(pendingOccurrences) { item in
                        OccurrenceRowView(occurrence: item, onChange: { await reload() })
                    }
                    if hasRows && pending.isEmpty && pendingOccurrences.isEmpty && tomorrowPending.isEmpty && finishedHere.isEmpty && finishedOccurrences.isEmpty {
                        Text(view == .today ? "Nothing for today." : "Nothing here.").foregroundStyle(palette.muted)
                    }
                    if view == .today && (!tomorrowPending.isEmpty || !tomorrowPendingOccurrences.isEmpty) {
                        Text("Tomorrow")
                            .font(.headline)
                            .padding(.top, 16)
                        ForEach(tomorrowPending) { task in
                            TaskRowView(task: task, place: .tomorrow, onChange: { await reload() }, onOpen: { show(task) })
                        }
                        ForEach(tomorrowPendingOccurrences) { item in
                            OccurrenceRowView(occurrence: item, onChange: { await reload() })
                        }
                    }
                    }
                    doneBucket
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 200)
            // The page only scrolls up and down. Sideways belongs to a row's swipe.
            .verticalOnlyScroll()
            .animation(.easeOut(duration: 0.35), value: model.landedLine)
            .animation(nil, value: view)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        // The Select bar lives in MainShell's bottom chrome, which sits over this board.
        // Its Delete button asks here, since the board owns the rows that need to leave.
        .onChange(of: model.deletePickedAsk) { _, _ in
            Task { await deletePicked() }
        }
        .onAppear { hydrate() }
        .task(id: loadKey) { await reload() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await refreshFollowUps() }
        }
        .sheet(isPresented: $followUpsOpen) {
            PendingFollowUpsSheet {
                await refreshFollowUps()
                await reload()
            }
            .environmentObject(model)
            .environment(\.palette, palette)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: model.pendingTaskId) { await openPending() }
        .onChange(of: model.bucketSpot) { _, _ in syncTint() }
        .onReceive(NotificationCenter.default.publisher(for: .taskrTasksChanged)) { _ in
            Task { await reload() }
        }
        .sheet(item: $detail) { task in
            TaskDetailSheet(task: task) { await reload() }
        }
        .sheet(isPresented: $recentOpen) {
            RecentMovesSheet { await reload() }
                .environmentObject(model)
                .environment(\.palette, palette)
        }
    }

    private var openBuckets: [Bucket] {
        buckets
            .filter { $0.archivedAt == nil && !(model.hideWork && isWorkName($0.name)) }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    private func isWorkName(_ name: String) -> Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "work"
    }

    private var loadKey: String {
        "\(view.rawValue)|\(search)|\(statusFilter)|\(model.boardRevision)"
    }

    private var cacheKey: String {
        cacheKey(for: view, search: search, status: statusFilter)
    }

    private func cacheKey(for target: BoardView, search: String, status: String) -> String {
        "\(target.rawValue)|\(search)|\(status)"
    }

    /// Saved list for this tab, or a cut of the other tab so the first switch is not blank.
    private var shown: BoardCache {
        if let hit = store[cacheKey] { return hit }
        return seed(for: view) ?? BoardCache()
    }

    private var hasRows: Bool {
        store[cacheKey] != nil || seed(for: view) != nil
    }

    private func seed(for target: BoardView) -> BoardCache? {
        guard search.isEmpty, statusFilter.isEmpty else { return nil }
        if target == .today, let all = store[cacheKey(for: .all, search: "", status: "")] {
            var snap = BoardCache()
            snap.tasks = all.tasks.filter { place(of: $0) == .today }
            snap.tomorrowTasks = all.tasks.filter { place(of: $0) == .tomorrow && $0.status == .active }
            snap.finished = all.finished
            return snap
        }
        if target == .all {
            var rows: [TaskItem] = []
            for name in [BoardView.today, .tomorrow, .nextWeek, .later, .waiting] {
                guard let snap = store[cacheKey(for: name, search: "", status: "")] else { continue }
                rows.append(contentsOf: snap.tasks)
                rows.append(contentsOf: snap.tomorrowTasks)
            }
            var seen = Set<String>()
            rows = rows.filter { seen.insert($0.id).inserted }
            if rows.isEmpty { return nil }
            return BoardCache(tasks: rows)
        }
        return nil
    }

    private var filtersOn: Bool {
        model.hideWork || model.hideFinished || !statusFilter.isEmpty
    }

    private var bucketLabel: String {
        if showingArchive { return "Archive" }
        if model.bucketSpot.isEmpty { return "All buckets" }
        return openBuckets.first { $0.id == model.bucketSpot }?.name ?? "All buckets"
    }

    private func syncTint() {
        if showingArchive {
            model.bucketTintHex = nil
            return
        }
        let open = openBuckets
        if !model.bucketSpot.isEmpty && !open.contains(where: { $0.id == model.bucketSpot }) {
            model.bucketSpot = ""
        }
        model.bucketTintHex = open.first { $0.id == model.bucketSpot }?.color
    }

    private var titleRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(Branding.appName)
                    .font(.system(size: 30, weight: .bold))
                    .kerning(-0.6)
                    .foregroundStyle(palette.ink)
                Spacer(minLength: 8)
                headerCircle("checklist", model.picking ? "Cancel select" : "Select", on: model.picking) {
                    model.picked = []
                    model.picking.toggle()
                }
                headerCircle("clock.arrow.circlepath", "Recent", on: recentOpen) {
                    recentOpen = true
                }
                headerCircle("magnifyingglass", "Search", on: searchOpen || !search.isEmpty) {
                    searchOpen.toggle()
                }
                headerCircle("slider.horizontal.3", "Filters", on: filtersOpen || filtersOn) {
                    filtersOpen.toggle()
                }
                .popover(isPresented: $filtersOpen, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                    filters
                        .padding(12)
                        .frame(minWidth: 260)
                        .presentationCompactAdaptation(.popover)
                }
                Button {
                    accountOpen = true
                } label: {
                    Image(systemName: "person")
                        .font(.body.weight(.medium))
                        .frame(width: 42, height: 42)
                        .foregroundStyle(palette.ink)
                        .background(palette.chip)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Account")
            }
            HStack {
                Menu {
                    ForEach(BoardView.allCases) { option in
                        Button(option.label) { view = option }
                    }
                } label: {
                    pickerLabel(view.label)
                }
                .accessibilityLabel("Timeframe, \(view.label)")
                Spacer(minLength: 12)
                Menu {
                    Button("All buckets") { model.bucketSpot = "" }
                    ForEach(openBuckets) { bucket in
                        Button(bucket.name) { model.bucketSpot = bucket.id }
                    }
                    Button("Archive") { model.bucketSpot = Self.archiveSpot }
                } label: {
                    pickerLabel(bucketLabel)
                }
                .accessibilityLabel("Bucket, \(bucketLabel)")
            }
            if searchOpen || !search.isEmpty {
                TextField("Search...", text: $search)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    private func pickerLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
        }
        .foregroundStyle(palette.ink)
        .padding(.vertical, 10)
    }

    private func headerCircle(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 42, height: 42)
                .foregroundStyle(on ? palette.accent : palette.ink)
                .background(on ? palette.accentSoft : palette.chip)
                .clipShape(Circle())
        }
        .accessibilityLabel(label)
    }

    private func switchChip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(on ? palette.accent : palette.chip)
                .foregroundStyle(on ? palette.onAccent : palette.ink)
                .clipShape(Capsule())
        }
    }

    private var filters: some View {
        VStack(spacing: 8) {
            if view == .all {
                Picker("Status", selection: $statusFilter) {
                    Text("Open").tag("")
                    Text("Captured").tag("captured")
                    Text("Active").tag("active")
                    Text("Completed").tag("completed")
                    Text("Dropped").tag("dropped")
                }
            }
            HStack(spacing: 8) {
                switchChip(model.hideWork ? "Work hidden" : "Hide work", on: model.hideWork) {
                    model.hideWork.toggle()
                    syncTint()
                }
                switchChip(model.hideFinished ? "Finished hidden" : "Hide finished", on: model.hideFinished) {
                    model.hideFinished.toggle()
                }
            }
        }
    }

    /// Deletes every picked task at once. The rows leave the list right away, so no gap is left behind.
    private func deletePicked() async {
        let ids = model.picked
        guard !ids.isEmpty, !model.deletingPicked else { return }
        model.deletingPicked = true
        defer { model.deletingPicked = false }
        let titles = Dictionary(
            (store.values.flatMap { $0.tasks + $0.tomorrowTasks + $0.finished } + tasks).map { ($0.id, $0.title) },
            uniquingKeysWith: { first, _ in first }
        )
        var failed = 0
        var gone: Set<String> = []
        for id in ids {
            do {
                try await model.api.postVoid("tasks/\(id)/drop")
                gone.insert(id)
                RecentMoves.add(taskId: id, title: titles[id] ?? "Task", action: "Deleted", horizon: nil, reopen: true)
                await TaskActivity.stop(taskId: id)
            } catch {
                failed += 1
            }
        }
        withAnimation(.easeOut(duration: 0.25)) {
            for key in Array(store.keys) {
                store[key]?.tasks.removeAll { gone.contains($0.id) }
                store[key]?.tomorrowTasks.removeAll { gone.contains($0.id) }
                store[key]?.finished.removeAll { gone.contains($0.id) }
            }
            model.picked.subtract(gone)
        }
        if failed == 0 {
            model.picking = false
            error = nil
        } else {
            error = "Couldn't delete \(failed) of them. Try again."
        }
        await reload()
    }

    private func reload() async {
        hydrate()
        async let follow: Void = refreshFollowUps()
        await load(view, search: search, status: statusFilter, sibling: true)
        _ = await follow
    }

    private func refreshFollowUps() async {
        guard let rows: [ReviewCandidate] = try? await model.api.get("integrations/candidates?pending=1") else { return }
        followUps = rows.filter { ($0.reviewState ?? "pending") == "pending" }
        if let reviews: [MeetingReview] = try? await model.api.get("integrations/meeting-review") {
            maybeCount = reviews.reduce(0) { $0 + $1.maybes.count }
            meetingsToScan = reviews.count
        }
        let notices: [IntegrationNotice]? = try? await model.api.get("integrations/notices")
        readWarning = notices?.first { $0.kind == "read_failed" }
    }

    private func dismissWarning(_ notice: IntegrationNotice) async {
        readWarning = nil
        try? await model.api.postVoid("integrations/notices/\(notice.id)/seen")
    }

    /// Paint the last saved Today and Everything lists before the network answers.
    private func hydrate() {
        for target in [BoardView.today, BoardView.all] {
            let key = cacheKey(for: target, search: "", status: "")
            guard store[key] == nil, let file = LocalBoard.loadSnap(view: target.rawValue) else { continue }
            var snap = BoardCache()
            snap.tasks = file.tasks
            snap.occurrences = file.occurrences
            snap.tomorrowTasks = file.tomorrowTasks
            snap.tomorrowOccurrences = file.tomorrowOccurrences
            snap.finished = file.finished
            store[key] = snap
            if target == view, buckets.isEmpty {
                buckets = file.buckets
            }
        }
    }

    /// The zone the phone is in. Sent on the request. Not saved on the account.
    private func zoned(_ path: String) -> String {
        let zone = TimeZone.current.identifier.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "UTC"
        return path + (path.contains("?") ? "&" : "?") + "tz=\(zone)"
    }

    /// Writes one view's cache. The screen keeps the previous list until this returns.
    private func load(_ target: BoardView, search targetSearch: String, status targetStatus: String, sibling: Bool) async {
        let key = cacheKey(for: target, search: targetSearch, status: targetStatus)
        let gen = (fetchGen[key] ?? 0) + 1
        fetchGen[key] = gen
        var query = ["view": target.rawValue, "tz": TimeZone.current.identifier]
        if !targetSearch.isEmpty { query["search"] = targetSearch }
        if target == .all && !targetStatus.isEmpty { query["status"] = targetStatus }
        let qs = query.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }.joined(separator: "&")
        do {
            var snap = BoardCache()
            if target.usesHorizonPayload {
                let payload: TodayPayload = try await model.api.get("tasks?\(qs)")
                snap.tasks = payload.tasks
                snap.occurrences = payload.occurrences
            } else {
                snap.tasks = try await model.api.get("tasks?\(qs)")
                if target == .all, let past: TodayPayload = try? await model.api.get(zoned("tasks?view=past")) {
                    snap.occurrences = past.occurrences.filter { $0.status == .pending }
                }
            }
            let nextBuckets: [Bucket] = try await model.api.get("buckets")
            if target == .today, let soon: TodayPayload = try? await model.api.get(zoned("tasks?view=tomorrow")) {
                snap.tomorrowTasks = soon.tasks
                snap.tomorrowOccurrences = soon.occurrences
            }
            if targetStatus != "completed" {
                snap.finished = (try? await model.api.get("tasks?status=completed")) ?? []
            }
            guard fetchGen[key] == gen else { return }
            if target == .today, let next: TaskPulse = try? await model.api.get(zoned("stats")) {
                pulse = next
            }
            store[key] = snap
            if targetSearch.isEmpty && targetStatus.isEmpty && (target == .today || target == .all) {
                LocalBoard.saveSnap(LocalBoard.Snap(
                    savedAt: Date(),
                    tasks: snap.tasks,
                    occurrences: snap.occurrences,
                    tomorrowTasks: snap.tomorrowTasks,
                    tomorrowOccurrences: snap.tomorrowOccurrences,
                    finished: snap.finished,
                    buckets: nextBuckets
                ), view: target.rawValue)
            }
            model.sweepAdds(Set(snap.tasks.map(\.id) + snap.tomorrowTasks.map(\.id) + snap.finished.map(\.id)))
            if model.hasQueuedAdds { Task { await model.flushOutbox() } }
            let visible = target == view && targetSearch == search && targetStatus == statusFilter
            if visible {
                buckets = nextBuckets
                syncTint()
                error = nil
                staleNote = nil
                if target == .today {
                    TodayGlance.publish(tasks: snap.tasks, occurrences: snap.occurrences, accentHex: model.accentHex)
                }
            }
            if sibling && targetSearch.isEmpty && targetStatus.isEmpty && (target == .today || target == .all) {
                let other: BoardView = target == .today ? .all : .today
                if store[cacheKey(for: other, search: "", status: "")] == nil {
                    await load(other, search: "", status: "", sibling: false)
                }
            }
            guard fetchGen[key] == gen else { return }
            if target == .all && targetSearch.isEmpty && targetStatus.isEmpty {
                await DueAlerts.schedule(snap.tasks, accountTimeZone: model.user?.timezone)
            } else if visible {
                await DueAlerts.refresh(api: model.api, accountTimeZone: model.user?.timezone)
            }
        } catch is CancellationError {
            return
        } catch {
            if let url = error as? URLError, url.code == .cancelled { return }
            guard fetchGen[key] == gen, target == view else { return }
            if store[key] != nil {
                self.error = nil
                if let file = LocalBoard.loadSnap(view: target.rawValue), LocalBoard.isStale(file.savedAt) {
                    staleNote = "Out of date"
                } else {
                    staleNote = nil
                }
            } else {
                staleNote = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func show(_ task: TaskItem) {
        guard !task.id.hasPrefix("local-") else { return }
        detail = task
    }

    private func openPending() async {
        guard let id = model.pendingTaskId else { return }
        await open(id)
        if model.pendingTaskId == id { model.pendingTaskId = nil }
    }

    private func open(_ id: String) async {
        let task: TaskItem? = try? await model.api.get("tasks/\(id)")
        detail = task
    }
}

private struct PulseCard: View {
    @Environment(\.palette) private var palette
    let pulse: TaskPulse

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Stats")
                .font(.headline)
                .foregroundStyle(palette.ink)
            HStack(alignment: .top, spacing: 12) {
                cell("Made", value: "\(pulse.made)", note: "\(pulse.madeThisWeek) this week", tint: palette.ink)
                cell("Solved", value: "\(pulse.solved)", note: "\(pulse.solvedThisWeek) this week", tint: palette.success)
            }
            HStack(alignment: .top, spacing: 12) {
                cell("Typical", value: typical.value, note: typical.note, tint: palette.ink)
                cell("Versus due", value: due.value, note: due.note, tint: due.tint)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(palette.border))
    }

    private func cell(_ label: String, value: String, note: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.muted)
            Text(value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text(note)
                .font(.caption)
                .foregroundStyle(palette.muted)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var typical: (value: String, note: String) {
        guard let minutes = pulse.typicalSolveMinutes else { return ("—", "Finish one") }
        if minutes < 1 { return ("Under 1 min", "to finish") }
        return (Self.span(minutes), "to finish")
    }

    private var due: (value: String, note: String, tint: Color) {
        guard pulse.dueCompared > 0, let median = pulse.dueMedianMinutes else {
            return ("—", "No due date yet", palette.ink)
        }
        let note = pulse.dueEarly == 0 && pulse.dueLate == 0
            ? "On the day"
            : "\(pulse.dueEarly) early · \(pulse.dueLate) late"
        if abs(median) < 1 { return ("On time", note, palette.ink) }
        if median < 0 { return ("\(Self.span(-median)) early", note, palette.success) }
        return ("\(Self.span(median)) late", note, palette.danger)
    }

    private static func span(_ minutes: Int) -> String {
        if minutes < 60 { return minutes == 1 ? "1 min" : "\(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return hours == 1 ? "1 hour" : "\(hours) hours" }
        let days = hours / 24
        return days == 1 ? "1 day" : "\(days) days"
    }
}

struct TaskDetailSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State var task: TaskItem
    var onChange: () async -> Void
    @State private var buckets: [Bucket] = []
    @State private var title: String = ""
    @State private var notes: String = ""
    @State private var estimate: String = ""
    @State private var waiting: String = ""
    @State private var whenOn = false
    @State private var when = Date()
    @State private var deadlineOn = false
    @State private var deadline = Date()
    @State private var importance: Importance = .medium
    @State private var effort = ""
    @State private var bucketId: String = ""
    @State private var liveOn = false
    @State private var liveNote: String?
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    card {
                        // Done sits beside the title, so the sheet has no empty bar on top.
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            TextField("Title", text: $title, axis: .vertical)
                                .font(.title2.weight(.semibold))
                                .lineLimit(1...10)
                            Button("Done") { save() }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.onAccent)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(palette.accent)
                                .clipShape(Capsule())
                                .buttonStyle(.plain)
                        }
                        TextField("Notes", text: $notes, axis: .vertical)
                            .font(.subheadline)
                            .foregroundStyle(notes.isEmpty ? palette.muted : palette.ink)
                            .lineLimit(2...5)
                    }
                    card {
                        PrepSection(
                            taskId: task.id,
                            beforeStart: { await saveNotesForPrep() },
                            onNotes: { serverNotes in
                                notes = serverNotes ?? ""
                                task.notes = serverNotes
                            },
                            onTaskAdded: {
                                NotificationCenter.default.post(name: .taskrTasksChanged, object: nil)
                            }
                        )
                    }
                    card {
                        detailRow("Due Date") {
                            Toggle("Due Date", isOn: $whenOn)
                                .labelsHidden()
                        }
                        if whenOn {
                            DatePicker("Due Date", selection: $when, displayedComponents: [.date, .hourAndMinute])
                                .labelsHidden()
                        }
                        divider
                        detailRow("Deadline") {
                            Toggle("Deadline", isOn: $deadlineOn)
                                .labelsHidden()
                        }
                        if deadlineOn {
                            DatePicker("Deadline", selection: $deadline, displayedComponents: [.date, .hourAndMinute])
                                .labelsHidden()
                        }
                        divider
                        detailRow("Repeats") {
                            Toggle("Repeats", isOn: $repeats).labelsHidden()
                        }
                        if repeats {
                            Stepper(value: $interval, in: 1...52) {
                                Text(interval == 1 ? "Every" : "Every \(interval)")
                            }
                            Picker("How often", selection: $frequency) {
                                Text("Days").tag("daily")
                                Text("Weeks").tag("weekly")
                                Text("Months").tag("monthly")
                            }
                            .pickerStyle(.segmented)
                            if frequency == "weekly" {
                                HStack(spacing: 6) {
                                    ForEach(0..<7, id: \.self) { day in
                                        let on = weekdays.contains(day)
                                        Button(RepeatPhrase.names[day]) {
                                            if on { weekdays.remove(day) } else { weekdays.insert(day) }
                                        }
                                        .font(.caption.weight(.semibold))
                                        .padding(.vertical, 6)
                                        .frame(maxWidth: .infinity)
                                        .background(on ? palette.accent : palette.bg)
                                        .foregroundStyle(on ? palette.onAccent : palette.ink)
                                        .clipShape(Capsule())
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
                                        Spacer()
                                        Picker("Week", selection: $setPos) {
                                            ForEach(RepeatPhrase.positions, id: \.value) { option in
                                                Text(option.label).tag(option.value)
                                            }
                                        }
                                        Picker("Day", selection: $setWeekday) {
                                            ForEach(0..<7, id: \.self) { day in
                                                Text(RepeatPhrase.longNames[day]).tag(day)
                                            }
                                        }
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
                        detailRow("Bucket") {
                            Menu(bucketName) {
                                ForEach(buckets) { bucket in
                                    Button(bucket.name) { bucketId = bucket.id }
                                }
                            }
                            .fontWeight(.semibold)
                        }
                        divider
                        detailRow("Importance") {
                            Menu(importance.rawValue.capitalized) {
                                ForEach(Importance.allCases, id: \.self) { level in
                                    Button(level.rawValue.capitalized) { importance = level }
                                }
                            }
                            .fontWeight(.semibold)
                        }
                        divider
                        detailRow("Effort") {
                            Menu(effort.isEmpty ? "Not set" : effort.capitalized) {
                                Button("Not set") { effort = "" }
                                Button("Low") { effort = "low" }
                                Button("Medium") { effort = "medium" }
                                Button("High") { effort = "high" }
                            }
                            .fontWeight(.semibold)
                            .foregroundStyle(effort.isEmpty ? palette.muted : palette.ink)
                        }
                        divider
                        detailRow("Estimate") {
                            TextField("min", text: $estimate)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 72)
                        }
                        divider
                        detailRow("Waiting on") {
                            TextField("Who or what", text: $waiting)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    card {
                        Button {
                            Task { await toggleLive() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: liveOn ? "stop.circle.fill" : "play.circle.fill")
                                Text(liveOn ? "Stop live" : "Start live")
                                Spacer()
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        }
                        if let liveNote {
                            Text(liveNote).font(.footnote).foregroundStyle(palette.danger)
                        }
                        if task.status == .completed, let span = ISO8601.doneIn(from: task.createdAt, to: task.completedAt) {
                            Text(span).font(.footnote).foregroundStyle(palette.muted)
                        }
                    }
                    Button("Delete task", role: .destructive) {
                        Task { await remove() }
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                }
                .padding(16)
                .padding(.bottom, 24)
            }
            .background(palette.bg)
            .toolbar(.hidden, for: .navigationBar)
            .task { await load() }
            .onChange(of: whenOn) { _, on in
                guard on else { return }
                when = withTime(when)
            }
            .onChange(of: deadlineOn) { _, on in
                guard on else { return }
                deadline = withTime(deadline)
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(palette.border))
    }

    private var divider: some View {
        Rectangle().fill(palette.border).frame(height: 1)
    }

    private func detailRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label).foregroundStyle(palette.muted)
            Spacer(minLength: 12)
            control()
        }
        .font(.subheadline)
    }

    /// A day with no time of day opens at 9:00, so the picker is one When and not midnight.
    private func withTime(_ date: Date) -> Date {
        DayStamp.isDateOnly(date, accountTimeZone: model.user?.timezone) ? DayStamp.at(hour: 9, on: date) : date
    }

    private var bucketName: String {
        buckets.first { $0.id == bucketId }?.name ?? "Bucket"
    }

    private func load() async {
        title = task.title
        notes = task.notes ?? ""
        estimate = task.estimateMinutes.map(String.init) ?? ""
        waiting = task.waitingOn ?? ""
        if let raw = task.attentionDate, let parsed = ISO8601.date(raw) {
            whenOn = true
            when = withTime(parsed)
        }
        if let raw = task.hardDeadline, let parsed = ISO8601.date(raw) {
            deadlineOn = true
            deadline = withTime(parsed)
        }
        importance = task.importance
        effort = task.effort?.rawValue ?? ""
        bucketId = task.bucketId ?? ""
        buckets = (try? await model.api.get("buckets")) ?? []
        if bucketId.isEmpty, let home = buckets.first(where: { $0.isDefault }) ?? buckets.first {
            bucketId = home.id
        }
        liveOn = TaskActivity.isRunning(task.id)
        struct Loaded: Decodable { var recurrenceRule: RecurrenceRule? }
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
            if let start = RepeatPhrase.day(rule.startDate) { repeatStart = start }
            if let end = rule.endDate.flatMap(RepeatPhrase.day) {
                repeatEnds = true
                repeatEnd = end
            }
        }
        repeatReady = true
    }

    /// Save typed notes first, so Prep reads them and its summary line lands after them.
    private func saveNotesForPrep() async -> Bool {
        guard notes != (task.notes ?? "") else { return true }
        struct NotesOnly: Encodable { let notes: String }
        guard let saved: TaskItem = try? await model.api.patch("tasks/\(task.id)", body: NotesOnly(notes: notes)) else { return false }
        task.notes = saved.notes
        return true
    }

    private func remove() async {
        try? await model.api.postVoid("tasks/\(task.id)/drop")
        await TaskActivity.stop(taskId: task.id)
        await onChange()
        dismiss()
    }

    /// Closes right away; the edits save and the board refreshes behind it.
    private func save() {
        struct Body: Encodable {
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
        }
        let body = Body(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes,
            estimateMinutes: Int(estimate),
            importance: importance.rawValue,
            effort: effort.isEmpty ? nil : effort,
            bucketId: bucketId.isEmpty ? nil : bucketId,
            waitingOn: waiting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : waiting.trimmingCharacters(in: .whitespacesAndNewlines),
            attentionDate: whenOn ? ISO8601.string(when) : nil,
            hardDeadline: deadlineOn ? ISO8601.string(deadline) : nil,
            deadlineSource: deadlineOn ? "explicit" : nil
        )
        let api = model.api
        let id = task.id
        let repeatWrite = repeatReady ? repeatBody : nil
        let refresh = onChange
        dismiss()
        Task {
            let _: TaskItem? = try? await api.patch("tasks/\(id)", body: body)
            if let repeatWrite {
                let _: TaskItem? = try? await api.patch("tasks/\(id)", body: repeatWrite)
            }
            await refresh()
        }
    }

    private var repeatBody: RepeatWrite {
        guard repeats else { return RepeatWrite(recurrence: nil) }
        let nthWeekday = frequency == "monthly" && monthByWeekday
        let days = frequency == "weekly" ? weekdays.sorted() : nthWeekday ? [setWeekday] : []
        return RepeatWrite(recurrence: RepeatPayload(
            frequency: frequency,
            interval: interval,
            byWeekday: days,
            byMonthday: frequency == "monthly" && !nthWeekday ? monthDay : nil,
            bySetPos: nthWeekday ? setPos : nil,
            startDate: RepeatPhrase.iso(repeatStart),
            endDate: repeatEnds ? RepeatPhrase.iso(repeatEnd) : nil
        ))
    }

    private func toggleLive() async {
        if liveOn {
            await TaskActivity.stop(taskId: task.id)
            liveOn = false
            liveNote = nil
            return
        }
        let minutes = Int(estimate) ?? task.estimateMinutes
        let ok = await TaskActivity.begin(id: task.id, title: title, minutes: minutes, accentHex: model.accentHex)
        liveOn = ok
        liveNote = ok ? nil : "Live Activities are off in Settings."
    }
}

private struct ArchiveList: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @State private var tasks: [TaskItem] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error {
                Text(error).font(.footnote).foregroundStyle(palette.danger)
            }
            if tasks.isEmpty && error == nil {
                Text("Nothing archived.").foregroundStyle(palette.muted)
            }
            ForEach(tasks) { task in
                HStack(alignment: .center, spacing: 10) {
                    Text(task.title)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Put back") { Task { await restore(task.id) } }
                        .font(.caption.weight(.semibold))
                }
                .padding(12)
                .background(palette.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            tasks = try await model.api.get("tasks?view=archived")
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func restore(_ id: String) async {
        try? await model.api.postVoid("tasks/\(id)/reopen")
        NotificationCenter.default.post(name: .taskrTasksChanged, object: nil)
        await load()
    }
}
