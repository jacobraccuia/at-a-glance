import SwiftUI
import UIKit

extension View {
    /// Put inside a vertical ScrollView's content. The page then can't be dragged or bounced sideways,
    /// even when something inside it is a little wider than the screen.
    func verticalOnlyScroll() -> some View {
        background(VerticalOnlyScroll())
    }
}

private struct VerticalOnlyScroll: UIViewRepresentable {
    func makeUIView(context: Context) -> LockView { LockView() }
    func updateUIView(_ uiView: LockView, context: Context) {}

    final class LockView: UIView {
        private var watch: NSKeyValueObservation?
        private weak var list: UIScrollView?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                watch = nil
                return
            }
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            guard let found = view as? UIScrollView, found !== list else { return }
            list = found
            found.alwaysBounceHorizontal = false
            found.showsHorizontalScrollIndicator = false
            watch = found.observe(\.contentOffset, options: [.new]) { scroll, _ in
                let left = -scroll.adjustedContentInset.left
                guard scroll.contentOffset.x != left else { return }
                scroll.contentOffset.x = left
            }
        }
    }
}
