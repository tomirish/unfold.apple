import SwiftUI

#if os(iOS)
/// A finger that goes sideways over the book, to what was before or after. One that goes up or down is the page's own
/// scrolling, and one towards a time that isn't there is let through too.
struct RangeSwipe: UIGestureRecognizerRepresentable {
    let hasMore: (_ isEarlier: Bool) -> Bool
    let ended: (_ isEarlier: Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var hasMore: (Bool) -> Bool = { _ in false }
        var isEarlier = true

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let speed = (recognizer as? UIPanGestureRecognizer)?.velocity(in: recognizer.view) else { return false }
            isEarlier = speed.x > 0
            return abs(speed.x) > abs(speed.y) * 1.5 && hasMore(isEarlier)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.hasMore = hasMore
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) { context.coordinator.hasMore = hasMore }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .ended else { return }
        let isEarlier = context.coordinator.isEarlier, way = recognizer.translation(in: recognizer.view).x + recognizer.velocity(in: recognizer.view).x * 0.2
        // Not one that turned back on its way.
        if (isEarlier ? way : -way) > 60 { ended(isEarlier) }
    }
}

/// A finger that rests on the bars and then goes from one to the next. Held first, it is neither a swipe nor the
/// page's scrolling, and it is no tap when it lifts.
private struct HeldFinger: UIGestureRecognizerRepresentable {
    /// Where it is, and nil once it has lifted.
    let moved: (CGPoint?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.3
        return hold
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: moved(context.converter.localLocation)
        default: moved(nil)
        }
    }
}
#endif

extension View {
    /// On the Mac the pointer has no need of it: nothing covers the bar.
    func onHeldFinger(_ moved: @escaping (CGPoint?) -> Void) -> some View {
        #if os(iOS)
        gesture(HeldFinger(moved: moved))
        #else
        self
        #endif
    }
}
