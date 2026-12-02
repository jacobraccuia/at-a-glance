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

    /// A short sideways pull archives. The long pull deletes. Scroll still wins.
    private let archiveAt: CGFloat = 100
    private let deleteAt: CGFloat = 200

    /// Every place further out. Today has three. Later has none.
    private var rightSteps: [(label: String, horizon: String)] {
        switch place {
        case .today: return [("Tomorrow", "tomorrow"), ("Upcoming", "nextWeek"), ("Later", "later")]
        case .tomorrow: return [("Upcoming", "nextWeek"), ("Later", "later")]
        case .nextWeek: return [("Later", "later")]
        case .later, .all: return []
        }
    }

    private var rightMarks: [CGFloat] {
        switch rightSteps.count {
        case 3: return [150, 240, 330]
        case 2: return [160, 250]
        default: return rightSteps.isEmpty ? [] : [160]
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
        ZStack {
            swipeBackdrop
            rowBody
                .offset(x: dragX)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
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
        guard task.status != .completed, stamp == nil else { return }
        let rightCap = (rightMarks.last ?? 0) + (rightMarks.isEmpty ? 0 : 80)
        dragX = min(rightCap, max(-320, dx))
        onClaimSwipe(dragX <= -archiveAt || (rightMarks.first.map { dragX >= $0 } ?? false))
    }

    /// A sideways swipe that actually finished. A scroll never reaches this.
    private func finish(_ dx: CGFloat, committed: Bool) {
        let amount = committed ? dx : 0
        dragX = 0
        onClaimSwipe(false)
        guard committed, task.status != .completed, stamp == nil else { return }
        if amount <= -deleteAt {
            Task { await delete() }
        } else if amount <= -archiveAt {
            Task { await archive() }
        } else if let step = rightStep(amount) {
            let back = place.rawValue
            Task { await settle(step.label) { await move(step.horizon, back: back, name: step.label) } }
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
            Button {
                Task { await toggle() }
            } label: {
                Image(systemName: task.status == .completed || poof ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(task.status == .completed || poof ? palette.success : palette.muted)
                    .frame(width: 32, height: 32)
                    .scaleEffect(poof ? 1.15 : 1)
            }
            .accessibilityLabel(task.status == .completed ? "Mark not done" : "Mark done")

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .strikethrough(task.status == .completed || stamp != nil, color: palette.muted.opacity(0.45))
                    .foregroundStyle(task.status == .completed || stamp != nil ? palette.ink.opacity(0.82) : palette.ink)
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
                    onTap: { onOpen() },
                    onMove: { track($0) },
                    onFinish: { finish($0, committed: $1) }
                )
            )
        }
        .padding(10)
        .background { DoneWash(on: poof) }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(poof ? palette.success.opacity(0.28) : palette.border))
        .offset(y: poof ? -8 : 0)
        .animation(.easeOut(duration: 0.55), value: poof)
        .overlay { if poof { SparkleBurst(moving: !fading).allowsHitTesting(false) } }
    }

    private var hasMeta: Bool {
        if task.importance == .high || task.effort != nil || task.hardDeadline != nil || task.attentionDate != nil || task.estimateMinutes != nil {
            return true
        }
        if let wait = task.waitingOn, !wait.isEmpty { return true }
        if let notes = task.notes, !notes.isEmpty { return true }
        if let name = task.bucket?.name, !name.isEmpty { return true }
        if task.status == .completed, ISO8601.doneIn(from: task.createdAt, to: task.completedAt) != nil { return true }
        if let attention = task.attentionDate, ISO8601.date(attention) != nil { return true }
        return false
    }

    /// The day it was placed on. A hard deadline with no day says Due.
    private var whenLabel: String? {
        let scheduled = task.attentionDate.flatMap(ISO8601.date)
        let deadline = task.hardDeadline.flatMap(ISO8601.date)
        guard let date = scheduled ?? deadline else { return nil }
        let time = DayStamp.isDateOnly(date, accountTimeZone: model.user?.timezone) ? nil : date
        let label = DayStamp.shortDay(date, time: time)
        return scheduled == nil ? "Due \(label)" : label
    }

    private var meta: some View {
        HStack(spacing: 6) {
            if task.importance == .high { pill("Important") }
                if let effort = task.effort { pill("\(effort.label) effort") }
                if let label = whenLabel {
                    pill(label)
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
        }
        .font(.caption2)
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(palette.accentSoft)
            .clipShape(Capsule())
    }

    private func bucketPill(_ bucket: Bucket) -> some View {
        let rgb = bucket.color.flatMap(BucketColor.components)
        let fill = rgb.map { BucketColor.mix($0, (1, 1, 1), towardB: 0.72) } ?? palette.accentSoft
        let ink = rgb.map { BucketColor.readable($0) } ?? palette.ink
        return Text(bucket.name)
            .foregroundStyle(ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(fill)
            .clipShape(Capsule())
    }

    private func settle(_ label: String, _ work: () async -> Void) async {
        guard stamp == nil else { return }
        stamp = label
        if label == "Done" { poof = true }
        async let save: () = work()
        let hold: UInt64 = label == "Done" ? 400_000_000 : 380_000_000
        try? await Task.sleep(nanoseconds: hold)
        withAnimation(.easeOut(duration: 0.32)) { fading = true }
        try? await Task.sleep(nanoseconds: 450_000_000)
        await save
        onClear()
        await onChange()
    }

    private func toggle() async {
        guard !task.id.hasPrefix("local-") else { return }
        if task.status == .completed {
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
        struct Body: Encodable { let horizon: String }
        do {
            try await model.api.postVoid("tasks/\(task.id)/horizon", body: Body(horizon: horizon))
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

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            let dx = pan.translation(in: pan.view?.window).x
            switch pan.state {
            case .began, .changed:
                onMove(dx)
            case .ended:
                onFinish(dx, true)
            case .cancelled, .failed:
                onFinish(0, false)
            default:
                break
            }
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
                Text(occurrence.status == .completed ? (ISO8601.doneIn(from: occurrence.createdAt, to: occurrence.completedAt) ?? "Recurring") : "Recurring")
                    .font(.caption2)
                    .foregroundStyle(palette.muted)
            }
            Spacer()
        }
        .padding(10)
        .background { DoneWash(on: poof) }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(poof ? palette.success.opacity(0.28) : palette.border))
        .overlay { if poof { SparkleBurst(moving: !fading).allowsHitTesting(false) } }
        .modifier(CollapseIfFading(fading: fading))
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
        try? await Task.sleep(nanoseconds: 400_000_000)
        withAnimation(.easeOut(duration: 0.32)) { fading = true }
        try? await Task.sleep(nanoseconds: 450_000_000)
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
