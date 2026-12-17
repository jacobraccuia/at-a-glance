import SwiftUI
import UIKit

struct TaskRowView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    let task: TaskItem
    /// Where this row already sits, so a right swipe offers the next place.
    var place: BoardView = .today
    var onChange: () async -> Void
    var onClear: () -> Void = {}
    var onOpen: () -> Void
    /// True once the drag is far enough to move or archive, so a bucket swipe can ignore it.
    var onClaimSwipe: (Bool) -> Void = { _ in }

    @State private var poof = false
    @State private var fading = false
    @State private var stamp: String?
    @State private var dragX: CGFloat = 0
    /// Set the instant undo is tapped, so the check clears before the server answers.
    @State private var reopened = false

    private var isDone: Bool { task.status == .completed && !reopened }

    /// A short sideways pull archives. The long pull deletes. Scroll still wins.
    private let archiveAt: CGFloat = 100
    private let deleteAt: CGFloat = 200

    /// Every place further out. Today has three. Later has none.
    private var rightSteps: [(label: String, horizon: String)] {
        switch place {
        case .today: return [("Tomorrow", "tomorrow"), ("Upcoming", "nextWeek"), ("Later", "later")]
        case .tomorrow: return [("Upcoming", "nextWeek"), ("Later", "later")]
        case .nextWeek: return [("Later", "later")]
        case .past: return [("Today", "today"), ("Tomorrow", "tomorrow"), ("Later", "later")]
        case .later, .waiting, .all: return []
        }
    }

    private var rightMarks: [CGFloat] {
        switch rightSteps.count {
        case 3: return [60, 120, 180]
        case 2: return [60, 120]
        default: return rightSteps.isEmpty ? [] : [60]
        }
    }

    private var rightIndex: Int {
        var index = -1
        for (i, mark) in rightMarks.enumerated() where dragX >= mark { index = i }
        return index
    }

    private var rightLabel: String? {
        guard !rightSteps.isEmpty else { return nil }
        return rightSteps[max(0, rightIndex)].label
    }

    private var leftDeletes: Bool { dragX <= -deleteAt }

    private var swipeColor: Color {
        if leftDeletes { return Color(red: 0.72, green: 0.22, blue: 0.2) }
        if dragX < 0 { return Color(red: 0.38, green: 0.4, blue: 0.5) }
        switch max(0, rightIndex) {
        case 2: return Color(red: 0.32, green: 0.30, blue: 0.28)
        case 1: return Color(red: 0.55, green: 0.32, blue: 0.08)
        default: return Color(red: 0.85, green: 0.52, blue: 0.1)
        }
    }

    var body: some View {
        // The backdrop sits behind the row and takes the row's size, so it can't make the row taller.
        rowBody
            .offset(x: dragX)
            .background { swipeBackdrop }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contextMenu {
                if task.status != .completed, !task.id.hasPrefix("local-"), !model.picking {
                    if place == .waiting {
                        Button("Back to Today", systemImage: "arrow.uturn.backward") {
                            Task { await settle("Today") { await move("today", back: place.rawValue, name: "Today") } }
                        }
                    } else {
                        Button("Move to Waiting", systemImage: "hourglass") {
                            Task { await settle("Waiting") { await move("waiting", back: place.rawValue, name: "Waiting") } }
                        }
                    }
                }
            }
        .modifier(CollapseIfFading(fading: fading))
        .animation(dragX == 0 ? .easeOut(duration: 0.2) : nil, value: dragX)
    }

    private var swipeBackdrop: some View {
        HStack {
            if dragX > 12, let rightLabel {
                Image(systemName: "clock")
                Text(rightLabel)
                    .font(.caption.weight(.semibold))
                Spacer()
            }
            if dragX < -12 {
                Spacer()
                Image(systemName: leftDeletes ? "trash" : "archivebox")
                Text(leftDeletes ? "Delete" : "Archive").font(.caption.weight(.semibold))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(poof ? palette.success.opacity(0.28) : (abs(dragX) > 8 ? swipeColor : Color.clear))
        .animation(.easeOut(duration: 0.35), value: poof)
    }

    private func track(_ dx: CGFloat) {
        guard !model.picking, task.status != .completed, stamp == nil else { return }
        let rightCap = (rightMarks.last ?? 0) + (rightMarks.isEmpty ? 0 : 60)
        dragX = min(rightCap, max(-320, dx))
        onClaimSwipe(dragX <= -archiveAt || (rightMarks.first.map { dragX >= $0 } ?? false))
    }

    /// A sideways swipe that actually finished. A scroll never reaches this.
    private func finish(_ dx: CGFloat, committed: Bool) {
        let amount = committed ? dx : 0
        dragX = 0
        onClaimSwipe(false)
        guard committed, !model.picking, task.status != .completed, stamp == nil else { return }
        if amount <= -deleteAt {
            Task { await delete() }
        } else if amount <= -archiveAt {
            Task { await archive() }
        } else if let step = rightStep(amount) {
            let back = place.rawValue
            Task { await settle(step.label) { await move(step.horizon, back: back, name: step.label) } }
        }
    }

    private func pick() {
        guard !task.id.hasPrefix("local-") else { return }
        if model.picked.contains(task.id) {
            model.picked.remove(task.id)
        } else {
            model.picked.insert(task.id)
        }
    }

    private func rightStep(_ x: CGFloat) -> (label: String, horizon: String)? {
        var index = -1
        for (i, mark) in rightMarks.enumerated() where x >= mark { index = i }
        guard index >= 0 else { return nil }
        return rightSteps[index]
    }

    private var rowBody: some View {
        HStack(alignment: .center, spacing: 10) {
            if model.picking {
                Button { pick() } label: {
                    Image(systemName: model.picked.contains(task.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(model.picked.contains(task.id) ? palette.accent : palette.muted)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel(model.picked.contains(task.id) ? "Selected" : "Select")
            } else {
                Button {
                    Task { await toggle() }
                } label: {
                    Image(systemName: isDone || poof ? "checkmark.circle.fill" : "circle")
                        .font(.title2.weight(.light))
                        .foregroundStyle(isDone || poof ? palette.success : palette.muted.opacity(0.7))
                        .frame(width: 32, height: 32)
                        .scaleEffect(poof ? 1.15 : 1)
                }
                .accessibilityLabel(isDone ? "Mark not done" : "Mark done")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .lineLimit(4)
                    .truncationMode(.tail)
                    .strikethrough(isDone || stamp != nil, color: palette.muted.opacity(0.45))
                    .foregroundStyle(isDone || stamp != nil ? palette.ink.opacity(0.82) : palette.ink)
                if let stamp {
                    Text(stamp)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(stamp == "Done" ? palette.success : palette.muted)
                }
                if hasMeta { meta }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(
                RowSwipeCatcher(
                    onTap: { if model.picking { pick() } else { onOpen() } },
                    onMove: { track($0) },
                    onFinish: { finish($0, committed: $1) }
                )
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background { DoneWash(on: poof) }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .leading) {
            if isOverdue {
                Capsule()
                    .fill(Color(red: 0.73, green: 0.38, blue: 0.36))
                    .frame(width: 4)
                    .padding(.vertical, 10)
                    .padding(.leading, 3)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(poof ? palette.success.opacity(0.28) : palette.border))
        .offset(y: poof ? -8 : 0)
        .animation(.easeOut(duration: 0.55), value: poof)
        .overlay { if poof { SparkleBurst(moving: !fading).allowsHitTesting(false) } }
    }

    private var isOverdue: Bool {
        DueMark.task(task, zone: model.user?.timezone)
    }

    private var hasMeta: Bool {
        if isOverdue || task.recurrenceRule != nil { return true }
        if task.importance == .high || task.effort != nil || task.estimateMinutes != nil || whenLabel != nil {
            return true
        }
        if let wait = task.waitingOn, !wait.isEmpty { return true }
        if let notes = task.notes, !notes.isEmpty { return true }
        if task.featureRequest != nil { return true }
        if PrepMark.label(task.preps) != nil { return true }
        if let name = task.bucket?.name, !name.isEmpty { return true }
        if task.status == .completed, ISO8601.doneIn(from: task.createdAt, to: task.completedAt) != nil { return true }
        return false
    }

    /// The second the task was added, saved as When so it lands on Today. Not a time the person chose.
    private var madeStamp: Bool {
        guard let attention = task.attentionDate.flatMap(ISO8601.date),
              let created = task.createdAt.flatMap(ISO8601.date) else { return false }
        return abs(attention.timeIntervalSince(created)) < 15
    }

    /// The day it was placed on. A hard deadline with no day says Due.
    private var whenLabel: String? {
        let zone = model.user?.timezone
        if let scheduled = task.attentionDate.flatMap(ISO8601.date), !madeStamp {
            let time = DayStamp.isDateOnly(scheduled, accountTimeZone: zone) ? nil : scheduled
            return DayStamp.shortDay(scheduled, time: time)
        }
        guard let deadline = task.hardDeadline.flatMap(ISO8601.date) else { return nil }
        let time = DayStamp.isDateOnly(deadline, accountTimeZone: zone) ? nil : deadline
        return "Due \(DayStamp.shortDay(deadline, time: time))"
    }

    /// Pills wrap onto a second line instead of running off the side of the screen.
    private var meta: some View {
        PillWrap(spacing: 6, lineSpacing: 4) {
            if task.importance == .high { pill("Important", tint: palette.lilac) }
                if let effort = task.effort { pill("\(effort.label) effort") }
                if isOverdue { latePill("Overdue") }
                if let label = whenLabel { pill(label, tint: palette.amber) }
                if let rule = task.recurrenceRule {
                    pill(RepeatPhrase.line(rule))
                }
                if let wait = task.waitingOn, !wait.isEmpty { pill("Waiting: \(wait)") }
                if let minutes = task.estimateMinutes { pill("~\(minutes)m") }
                if task.status == .completed, let span = ISO8601.doneIn(from: task.createdAt, to: task.completedAt) {
                    pill(span)
                }
                if let bucket = task.bucket, !bucket.name.isEmpty {
                    bucketPill(bucket)
                }
                if let notes = task.notes, !notes.isEmpty { pill("Has notes") }
                if let mark = task.featureRequest { featurePill(mark) }
                if let prep = PrepMark.label(task.preps) { pill(prep) }
        }
        .font(.caption2)
    }

    private var late: Color { Color(red: 0.73, green: 0.38, blue: 0.36) }

    private func latePill(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(late)
            .clipShape(Capsule())
    }

    /// Filled, no outline. Plain pills are quiet; tinted ones take their color.
    private func pill(_ text: String, tint: Color? = nil) -> some View {
        Text(text)
            .fontWeight(.medium)
            .foregroundStyle(tint ?? palette.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.map { $0.opacity(0.14) } ?? palette.chip)
            .clipShape(Capsule())
    }

    @ViewBuilder
    private func featurePill(_ mark: FeatureMark) -> some View {
        let label = mark.status == "ready" ? "Ready" : (mark.status == "queued" || mark.status == "running" ? "Building" : "Saved")
        if mark.status == "ready", let raw = mark.prUrl, let url = URL(string: raw) {
            Link(destination: url) { pill(label) }
        } else {
            pill(label)
        }
    }

    private func bucketPill(_ bucket: Bucket) -> some View {
        let rgb = bucket.color.flatMap(BucketColor.components)
        let fill = rgb.map { palette.isDark ? Color(rgb: $0).opacity(0.18) : BucketColor.mix($0, (1, 1, 1), towardB: 0.72) } ?? palette.chip
        let ink = rgb.map { palette.isDark ? BucketColor.mix($0, (1, 1, 1), towardB: 0.35) : BucketColor.readable($0) } ?? palette.ink
        return Text(bucket.name)
            .fontWeight(.medium)
            .foregroundStyle(ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(fill)
            .clipShape(Capsule())
    }

    private func settle(_ label: String, _ work: () async -> Void) async {
        guard stamp == nil else { return }
        stamp = label
        if label == "Done" { poof = true }
        async let save: () = work()
        let hold: UInt64 = 180_000_000
        try? await Task.sleep(nanoseconds: hold)
        withAnimation(.easeOut(duration: 0.2)) { fading = true }
        try? await Task.sleep(nanoseconds: 220_000_000)
        await save
        onClear()
        await onChange()
    }

    private func toggle() async {
        guard !task.id.hasPrefix("local-") else { return }
        if isDone {
            reopened = true
            try? await model.api.postVoid("tasks/\(task.id)/undo")
            await onChange()
            return
        }
        await settle("Done") {
            try? await model.api.postVoid("tasks/\(task.id)/complete")
        }
        await TaskActivity.stop(taskId: task.id)
    }

    private func archive() async {
        guard !task.id.hasPrefix("local-") else { return }
        await settle("Archived") {
            do {
                try await model.api.postVoid("tasks/\(task.id)/archive")
                RecentMoves.add(taskId: task.id, title: task.title, action: "Archived", horizon: nil, reopen: true)
                await TaskActivity.stop(taskId: task.id)
            } catch {}
        }
    }

    private func delete() async {
        guard !task.id.hasPrefix("local-") else { return }
        await settle("Deleted") {
            do {
                try await model.api.postVoid("tasks/\(task.id)/drop")
                RecentMoves.add(taskId: task.id, title: task.title, action: "Deleted", horizon: nil, reopen: true)
                await TaskActivity.stop(taskId: task.id)
            } catch {}
        }
    }

    private func move(_ horizon: String, back: String, name: String) async {
        guard !task.id.hasPrefix("local-") else { return }
        struct Body: Encodable { let horizon: String; let tz: String }
        do {
            try await model.api.postVoid("tasks/\(task.id)/horizon", body: Body(horizon: horizon, tz: TimeZone.current.identifier))
            let previous = ["today", "tomorrow", "nextWeek", "later"].contains(back) ? back : nil
            RecentMoves.add(taskId: task.id, title: task.title, action: "Moved to \(name)", horizon: previous, reopen: false)
            await TaskActivity.stop(taskId: task.id)
        } catch {}
    }

}

/// Horizontal swipe on the title. A vertical move fails immediately so the list can scroll.
private struct RowSwipeCatcher: UIViewRepresentable {
    var onTap: () -> Void
    var onMove: (CGFloat) -> Void
    var onFinish: (CGFloat, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onMove = onMove
        context.coordinator.onFinish = onFinish
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTap: () -> Void = {}
        var onMove: (CGFloat) -> Void = { _ in }
        var onFinish: (CGFloat, Bool) -> Void = { _, _ in }
        private let pan = SidewaysPan()
        private let tap = UITapGestureRecognizer()

        func attach(to view: UIView) {
            pan.addTarget(self, action: #selector(panned(_:)))
            pan.delegate = self
            pan.cancelsTouchesInView = true
            pan.delaysTouchesBegan = false
            tap.addTarget(self, action: #selector(tapped))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            tap.require(toFail: pan)
            view.addGestureRecognizer(pan)
            view.addGestureRecognizer(tap)
        }

        func detach() {
            releaseList()
            pan.view?.removeGestureRecognizer(pan)
            tap.view?.removeGestureRecognizer(tap)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === pan else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.75 && abs(velocity.x) > 30
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }

        /// The list this row sits in. Held still while the row swipes, so the page can't slide sideways with it.
        private weak var heldList: UIScrollView?
        private var heldOffset: CGPoint = .zero

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            let dx = pan.translation(in: pan.view?.window).x
            switch pan.state {
            case .began:
                holdList()
                onMove(dx)
            case .changed:
                pinList()
                onMove(dx)
            case .ended:
                releaseList()
                onFinish(dx, true)
            case .cancelled, .failed:
                releaseList()
                onFinish(0, false)
            default:
                break
            }
        }

        private func holdList() {
            var view = pan.view?.superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            guard let list = view as? UIScrollView else { return }
            heldList = list
            // Put the page back where it was before the finger moved, in case it already drifted.
            heldOffset = CGPoint(x: -list.adjustedContentInset.left, y: list.contentOffset.y)
            list.alwaysBounceHorizontal = false
            list.isScrollEnabled = false
            list.setContentOffset(heldOffset, animated: false)
        }

        private func pinList() {
            guard let list = heldList, list.contentOffset != heldOffset else { return }
            list.setContentOffset(heldOffset, animated: false)
        }

        private func releaseList() {
            heldList?.isScrollEnabled = true
            heldList = nil
        }

        @objc private func tapped() { onTap() }
    }
}

/// Fails as soon as the finger is moving down the list, so the scroll view can take over.
private final class SidewaysPan: UIPanGestureRecognizer {
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard state == .possible else { return }
        let moved = translation(in: view)
        guard hypot(moved.x, moved.y) > 8 else { return }
        if abs(moved.y) >= abs(moved.x) {
            state = .failed
        }
    }
}

struct OccurrenceRowView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    let occurrence: TaskOccurrence
    var onChange: () async -> Void
    var onClear: () -> Void = {}
    @State private var poof = false
    @State private var fading = false

    var body: some View {
        HStack {
            Button {
                Task { await toggle() }
            } label: {
                Image(systemName: occurrence.status == .completed || poof ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(occurrence.status == .completed || poof ? palette.success : palette.muted)
            }
            VStack(alignment: .leading) {
                Text(occurrence.task?.title ?? "Recurring")
                if isOverdue {
                    Text("Overdue")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.73, green: 0.38, blue: 0.36))
                        .clipShape(Capsule())
                }
                if let dueLabel {
                    Text(dueLabel)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.accentSoft)
                        .clipShape(Capsule())
                }
                Text(occurrenceCaption)
                    .font(.caption2)
                    .foregroundStyle(palette.muted)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background { DoneWash(on: poof) }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .leading) {
            if isOverdue {
                Capsule()
                    .fill(Color(red: 0.73, green: 0.38, blue: 0.36))
                    .frame(width: 4)
                    .padding(.vertical, 10)
                    .padding(.leading, 3)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(poof ? palette.success.opacity(0.28) : palette.border))
        .overlay { if poof { SparkleBurst(moving: !fading).allowsHitTesting(false) } }
        .modifier(CollapseIfFading(fading: fading))
    }

    private var isOverdue: Bool {
        DueMark.occurrence(occurrence, zone: model.user?.timezone)
    }

    private var dueLabel: String? {
        guard let task = occurrence.task, let when = task.attentionDate.flatMap(ISO8601.date) else { return nil }
        guard let due = DueMark.combine(day: occurrence.occurrenceDate, time: when) else { return nil }
        return DayStamp.shortDay(due, time: due)
    }

    private var occurrenceCaption: String {
        if occurrence.status == .completed {
            return ISO8601.doneIn(from: occurrence.createdAt, to: occurrence.completedAt) ?? "Recurring"
        }
        if let rule = occurrence.task?.recurrenceRule { return RepeatPhrase.line(rule) }
        return "Recurring"
    }

    private func toggle() async {
        if occurrence.status == .completed {
            try? await model.api.postVoid("tasks/\(occurrence.taskId)/occurrences/\(occurrence.id)/undo")
            await onChange()
            return
        }
        poof = true
        onClear()
        async let save: () = completeOccurrence()
        try? await Task.sleep(nanoseconds: 180_000_000)
        withAnimation(.easeOut(duration: 0.2)) { fading = true }
        try? await Task.sleep(nanoseconds: 220_000_000)
        await save
        await onChange()
        await TaskActivity.stop(taskId: occurrence.taskId)
    }

    private func completeOccurrence() async {
        do {
            try await model.api.postVoid("tasks/\(occurrence.taskId)/occurrences/\(occurrence.id)/complete")
        } catch {}
    }
}

/// Light green over the card. Opaque, so the swipe color behind cannot darken it.
private struct DoneWash: View {
    var on: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            palette.surface
            if on { palette.success.opacity(0.12) }
        }
    }
}

/// Fades the row and gives its height back to the list in the same motion.
private struct CollapseIfFading: ViewModifier {
    var fading: Bool
    @State private var fullHeight: CGFloat = 0

    func body(content: Content) -> some View {
        content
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

    private func remember(_ height: CGFloat) {
        guard !fading, height > 1 else { return }
        fullHeight = height
    }
}

struct SparkleBurst: View {
    var moving: Bool
    @Environment(\.palette) private var palette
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

enum DueMark {
    static func task(_ task: TaskItem, zone: String?) -> Bool {
        guard task.status != .completed else { return false }
        guard let when = task.attentionDate.flatMap(ISO8601.date) else { return false }
        guard !DayStamp.isDateOnly(when, accountTimeZone: zone) else { return false }
        if let rule = task.recurrenceRule {
            guard RepeatPhrase.hits(rule, on: Date()) else { return false }
            guard let due = combine(day: dayString(Date()), time: when) else { return false }
            return due < Date()
        }
        if task.recurrenceRuleId != nil { return false }
        return when < Date()
    }

    static func occurrence(_ item: TaskOccurrence, zone: String?) -> Bool {
        guard item.status != .completed, let task = item.task else { return false }
        guard let when = task.attentionDate.flatMap(ISO8601.date) else { return false }
        guard !DayStamp.isDateOnly(when, accountTimeZone: zone) else { return false }
        guard let due = combine(day: item.occurrenceDate, time: when) else { return false }
        return due < Date()
    }

    static func combine(day: String, time: Date) -> Date? {
        let parts = day.prefix(10).split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let date = Int(parts[2]) else { return nil }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Calendar.current.date(from: DateComponents(year: year, month: month, day: date, hour: clock.hour, minute: clock.minute))
    }

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

enum RepeatPhrase {
    static let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let longNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    /// Week-of-month choices for "the 2nd Friday" repeats. -1 is the last.
    static let positions: [RepeatPosition] = [
        RepeatPosition(value: 1, label: "1st"),
        RepeatPosition(value: 2, label: "2nd"),
        RepeatPosition(value: 3, label: "3rd"),
        RepeatPosition(value: 4, label: "4th"),
        RepeatPosition(value: -1, label: "Last"),
    ]

    static func positionLabel(_ pos: Int) -> String {
        positions.first { $0.value == pos }?.label ?? "\(pos)th"
    }

    /// Day of the month for the Nth weekday (weekday 0 = Sunday), or nil when the month has none.
    static func nthWeekday(year: Int, month: Int, weekday: Int, pos: Int, in cal: Calendar) -> Int? {
        guard let first = cal.date(from: DateComponents(year: year, month: month, day: 1)),
              let dim = cal.range(of: .day, in: .month, for: first)?.count else { return nil }
        if pos == -1 {
            guard let last = cal.date(from: DateComponents(year: year, month: month, day: dim)) else { return nil }
            let lastWeekday = cal.component(.weekday, from: last) - 1
            return dim - ((lastWeekday - weekday + 7) % 7)
        }
        guard (1...5).contains(pos) else { return nil }
        let firstWeekday = cal.component(.weekday, from: first) - 1
        let day = 1 + ((weekday - firstWeekday + 7) % 7) + (pos - 1) * 7
        return day <= dim ? day : nil
    }

    static func iso(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func day(_ raw: String) -> Date? {
        date(String(raw.prefix(10)))
    }

    static func nextDate(_ rule: RecurrenceRule, from today: Date) -> Date? {
        let cal = Calendar.current
        let start = cal.startOfDay(for: today)
        for offset in 0..<120 {
            guard let day = cal.date(byAdding: .day, value: offset, to: start) else { return nil }
            if hits(rule, on: day) { return day }
        }
        return nil
    }

    static func line(_ rule: RecurrenceRule) -> String {
        let interval = max(1, rule.interval)
        switch rule.frequency {
        case "daily":
            return interval == 1 ? "Every day" : "Every \(interval) days"
        case "monthly":
            let unit = interval == 1 ? "month" : "\(interval) months"
            if let pos = rule.bySetPos, let weekday = rule.byWeekday.first, longNames.indices.contains(weekday) {
                return "Every \(unit) on the \(positionLabel(pos).lowercased()) \(longNames[weekday])"
            }
            if let day = rule.byMonthday { return "Every \(unit) on day \(day)" }
            return "Every \(unit)"
        default:
            let unit = interval == 1 ? "week" : "\(interval) weeks"
            let days = rule.byWeekday.compactMap { names.indices.contains($0) ? names[$0] : nil }
            if days.isEmpty { return "Every \(unit)" }
            return "Every \(unit) on \(days.joined(separator: ", "))"
        }
    }

    /// True when this local day is one the rule generates. Week math follows the server's Sunday weeks.
    static func hits(_ rule: RecurrenceRule, on day: Date) -> Bool {
        let todayISO = dayString(day)
        let startISO = String(rule.startDate.prefix(10))
        guard todayISO >= startISO else { return false }
        if let end = rule.endDate, todayISO > String(end.prefix(10)) { return false }
        let interval = max(1, rule.interval)
        guard let start = date(startISO), let todayDate = date(todayISO) else { return false }
        switch rule.frequency {
        case "daily":
            let days = Calendar(identifier: .gregorian).dateComponents([.day], from: start, to: todayDate).day ?? 0
            return days >= 0 && days % interval == 0
        case "monthly":
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
            let wanted = rule.byMonthday ?? utc.component(.day, from: start)
            let months = (utc.component(.year, from: todayDate) - utc.component(.year, from: start)) * 12
                + (utc.component(.month, from: todayDate) - utc.component(.month, from: start))
            guard months >= 0, months % interval == 0 else { return false }
            if let pos = rule.bySetPos {
                let weekday = rule.byWeekday.first ?? (utc.component(.weekday, from: start) - 1)
                let wantedDay = nthWeekday(
                    year: utc.component(.year, from: todayDate),
                    month: utc.component(.month, from: todayDate),
                    weekday: weekday,
                    pos: pos,
                    in: utc
                )
                return wantedDay == utc.component(.day, from: todayDate)
            }
            let dim = utc.range(of: .day, in: .month, for: todayDate)?.count ?? 31
            return utc.component(.day, from: todayDate) == min(wanted, dim)
        default:
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
            let weekday = utc.component(.weekday, from: todayDate) - 1
            let days = rule.byWeekday.isEmpty ? [utc.component(.weekday, from: start) - 1] : rule.byWeekday
            guard days.contains(weekday) else { return false }
            let weeks = utc.dateComponents([.day], from: sunday(start, utc), to: sunday(todayDate, utc)).day ?? 0
            return weeks >= 0 && (weeks / 7) % interval == 0
        }
    }

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func date(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return utc.date(from: DateComponents(year: year, month: month, day: day))
    }

    private static func sunday(_ date: Date, _ calendar: Calendar) -> Date {
        let weekday = calendar.component(.weekday, from: date) - 1
        return calendar.date(byAdding: .day, value: -weekday, to: date) ?? date
    }
}

struct RepeatPayload: Encodable {
    let frequency: String
    let interval: Int
    let byWeekday: [Int]
    let byMonthday: Int?
    var bySetPos: Int? = nil
    let startDate: String
    let endDate: String?
}

struct RepeatWrite: Encodable {
    let recurrence: RepeatPayload?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let recurrence {
            try c.encode(recurrence, forKey: .recurrence)
        } else {
            try c.encodeNil(forKey: .recurrence)
        }
    }

    private enum CodingKeys: String, CodingKey { case recurrence }
}

/// Lays pills out left to right and starts a new line when the next one won't fit.
private struct PillWrap: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, min(x - spacing, width))
        }
        return CGSize(width: widest, height: subviews.isEmpty ? 0 : y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

/// One "1st" / "2nd" / "Last" choice for monthly weekday repeats.
struct RepeatPosition: Hashable {
    let value: Int
    let label: String
}
