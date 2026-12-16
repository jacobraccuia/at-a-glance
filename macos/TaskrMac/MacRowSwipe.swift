import AppKit
import SwiftUI

/// Two-finger sideways swipe on a task row, like the iPhone.
/// Left archives, further left deletes. Right moves the task further out, one place per stop.
/// A swipe that starts up or down is left alone, so the list still scrolls.
struct MacRowSwipe: ViewModifier {
    let place: Horizon
    var enabled = true
    let onMove: (_ horizon: String, _ label: String) -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void

    @State private var dragX: CGFloat = 0
    @State private var frame: CGRect = .zero
    @State private var monitor: Any?
    @State private var claimed = false
    @State private var decided = false
    @State private var pendingX: CGFloat = 0
    @State private var pendingY: CGFloat = 0

    private let archiveAt: CGFloat = 100
    private let deleteAt: CGFloat = 200

    private var rightSteps: [(label: String, horizon: String)] {
        switch place {
        case .today: return [("Tomorrow", "tomorrow"), ("Upcoming", "nextWeek"), ("Later", "later"), ("Waiting", "waiting")]
        case .tomorrow: return [("Upcoming", "nextWeek"), ("Later", "later"), ("Waiting", "waiting")]
        case .nextWeek: return [("Later", "later"), ("Waiting", "waiting")]
        case .past: return [("Today", "today"), ("Tomorrow", "tomorrow"), ("Later", "later"), ("Waiting", "waiting")]
        case .later: return [("Waiting", "waiting")]
        case .waiting: return [("Today", "today"), ("Later", "later")]
        }
    }

    private var rightMarks: [CGFloat] {
        switch rightSteps.count {
        case 4: return [60, 130, 200, 270]
        case 3: return [70, 170, 270]
        case 2: return [70, 170]
        default: return rightSteps.isEmpty ? [] : [70]
        }
    }

    private func rightIndex(_ x: CGFloat) -> Int {
        var index = -1
        for (i, mark) in rightMarks.enumerated() where x >= mark { index = i }
        return index
    }

    private var swipeColor: Color {
        if dragX <= -deleteAt { return Color(red: 0.72, green: 0.22, blue: 0.2) }
        if dragX < 0 { return Color(red: 0.38, green: 0.4, blue: 0.5) }
        switch max(0, rightIndex(dragX)) {
        case 3: return Color(red: 0.35, green: 0.30, blue: 0.55)
        case 2: return Color(red: 0.32, green: 0.30, blue: 0.28)
        case 1: return Color(red: 0.55, green: 0.32, blue: 0.08)
        default: return Color(red: 0.85, green: 0.52, blue: 0.1)
        }
    }

    func body(content: Content) -> some View {
        ZStack {
            backdrop
            content.offset(x: dragX)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .animation(dragX == 0 ? .easeOut(duration: 0.2) : nil, value: dragX)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { frame = proxy.frame(in: .global) }
                    .onChange(of: proxy.frame(in: .global)) { _, next in frame = next }
            }
        }
        .onAppear(perform: install)
        .onDisappear(perform: uninstall)
    }

    private var backdrop: some View {
        HStack(spacing: 6) {
            if dragX > 12, !rightSteps.isEmpty {
                Image(systemName: "clock")
                Text(rightSteps[max(0, rightIndex(dragX))].label).font(.caption.weight(.semibold))
                Spacer()
            }
            if dragX < -12 {
                Spacer()
                Image(systemName: dragX <= -deleteAt ? "trash" : "archivebox")
                Text(dragX <= -deleteAt ? "Delete" : "Archive").font(.caption.weight(.semibold))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(abs(dragX) > 8 ? swipeColor : Color.clear)
    }

    private func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            handle(event) ? nil : event
        }
    }

    private func uninstall() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        reset()
    }

    private func reset() {
        claimed = false
        decided = false
        pendingX = 0
        pendingY = 0
        dragX = 0
    }

    /// True when this row took the event, so the list must not scroll with it.
    private func handle(_ event: NSEvent) -> Bool {
        guard enabled, event.hasPreciseScrollingDeltas else { return false }
        // Coasting after the fingers lift belongs to whoever had the swipe.
        if event.momentumPhase != [] { return claimed }

        if event.phase.contains(.began) {
            reset()
            guard isOver(event) else { return false }
            decided = false
            return false
        }
        if event.phase.contains(.changed) {
            // Fingers right is positive whichever way the person's scrolling is set.
            let dx = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            if !decided {
                guard isOver(event) else { return false }
                pendingX += dx
                pendingY += event.scrollingDeltaY
                guard hypot(pendingX, pendingY) > 6 else { return false }
                decided = true
                claimed = abs(pendingX) > abs(pendingY) * 1.75
                if claimed { track(pendingX) }
                return claimed
            }
            guard claimed else { return false }
            track(dragX + dx)
            return true
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            let took = claimed
            if took { finish(cancelled: event.phase.contains(.cancelled)) }
            claimed = false
            decided = false
            return took
        }
        return claimed
    }

    private func isOver(_ event: NSEvent) -> Bool {
        guard let window = event.window, let height = window.contentView?.bounds.height else { return false }
        let point = CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
        return frame.contains(point)
    }

    private func track(_ x: CGFloat) {
        let rightCap = (rightMarks.last ?? 0) + (rightMarks.isEmpty ? 0 : 80)
        dragX = min(rightCap, max(-320, x))
    }

    private func finish(cancelled: Bool) {
        let amount = dragX
        dragX = 0
        guard !cancelled else { return }
        if amount <= -deleteAt {
            onDelete()
        } else if amount <= -archiveAt {
            onArchive()
        } else {
            let index = rightIndex(amount)
            if index >= 0 {
                let step = rightSteps[index]
                onMove(step.horizon, step.label)
            }
        }
    }
}
