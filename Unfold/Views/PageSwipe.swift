import SwiftUI

#if os(iOS)
/// A finger that goes sideways over the book. One that goes up or down is the page's own scrolling, and one
/// towards a page that isn't there is let through too.
struct PageSwipe: UIGestureRecognizerRepresentable {
    let hasPage: (_ isEarlier: Bool) -> Bool
    /// How far it is, to the right more than 0, and then how fast it was when it lifted: in points, and a second.
    let moved: (_ isEarlier: Bool, _ way: CGFloat) -> Void
    let ended: (_ isEarlier: Bool, _ way: CGFloat, _ speed: CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var hasPage: (Bool) -> Bool = { _ in false }
        var isEarlier = true

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let speed = (recognizer as? UIPanGestureRecognizer)?.velocity(in: recognizer.view) else { return false }
            isEarlier = speed.x > 0
            return abs(speed.x) > abs(speed.y) * 1.5 && hasPage(isEarlier)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.hasPage = hasPage
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) { context.coordinator.hasPage = hasPage }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let isEarlier = context.coordinator.isEarlier, way = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed: moved(isEarlier, way)
        case .ended: ended(isEarlier, way, recognizer.velocity(in: recognizer.view).x)
        // Taken away: back to where it was.
        case .cancelled, .failed: ended(isEarlier, 0, 0)
        default: break
        }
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
