import KipKit
import SwiftUI

/// The welcome screen's boat turns in your hand: drag it and it grows and turns, let go and it
/// slows down and stops on the picture it had (kip#212). It never moves by itself, and not at all
/// with Reduce Motion.
struct TurnsByHand: ViewModifier {
    let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 324 pixels each, so only the last few stay open, and none once the screen goes away.
    @State private var pictures = BoatPictures(keeping: 24)
    /// Grown and lifted, under a finger or a pressed pointer.
    @State private var held = false
    /// How far a drag has turned it, in degrees, and where that drag began.
    @State private var turned: Double?
    @State private var start = 0.0
    @State private var settling: (path: BoatTurn.Settling, since: Date)?

    /// Degrees for each point you drag.
    private static let gearing: Double = {
        #if os(iOS)
        return 1.8
        #else
        return 2.8
        #endif
    }()

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content
                .opacity(turned == nil && settling == nil ? 1 : 0)
                .overlay { turning }
                .scaleEffect(held ? 2 : 1)
                .offset(y: held ? -14 : 0)
                // Outside what grows, so the distance you drag isn't scaled with it.
                .overlay { hand }
                .task(id: settling?.since) {
                    guard settling != nil else { return }
                    try? await Task.sleep(for: .seconds(BoatTurn.Settling.seconds))
                    if !Task.isCancelled { settling = nil }
                }
                .onDisappear {
                    held = false
                    turned = nil
                    settling = nil
                    pictures = BoatPictures(keeping: 24)
                }
        }
    }

    @ViewBuilder
    private var turning: some View {
        if let turned {
            boat(at: turned)
        } else if let settling {
            TimelineView(UntilThen(end: settling.since.addingTimeInterval(BoatTurn.Settling.seconds))) { context in
                boat(at: settling.path.degrees(after: context.date.timeIntervalSince(settling.since)))
            }
        }
    }

    @ViewBuilder
    private func boat(at degrees: Double) -> some View {
        if let picture = pictures.picture(BoatTurn.picture(at: degrees)) {
            BoatPicture(image: picture).accessibilityHidden(true)
        } else {
            KipStill().accessibilityHidden(true)
        }
    }

    // MARK: Your hand

    private func hold() {
        guard !held else { return }
        withAnimation(.easeInOut(duration: 0.24)) { held = true }
    }

    /// - Parameter across: points to the right of where the drag began.
    private func drag(_ across: Double) {
        if turned == nil {
            // Caught while it was still slowing down: it goes on from there.
            start = settling.map { $0.path.degrees(after: Date().timeIntervalSince($0.since)) } ?? 0
            settling = nil
        }
        hold()
        turned = start + across * Self.gearing
    }

    /// - Parameter speed: points a second to the right.
    private func letGo(speed: Double) {
        if let turned {
            settling = (BoatTurn.Settling(from: turned, speed: speed * Self.gearing), Date())
            self.turned = nil
            withAnimation(.easeInOut(duration: 0.45).delay(0.65)) { held = false }
        } else {
            withAnimation(.easeInOut(duration: 0.45)) { held = false }
        }
    }

    #if os(iOS)
    private var hand: some View {
        SidewaysDrag(touched: hold, dragged: drag, ended: letGo)
            // A little larger than the boat, so it's easy to catch.
            .padding(-10)
            .accessibilityHidden(true)
    }
    #else
    private var hand: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        NSCursor.closedHand.set()
                        // A click that hasn't moved only picks it up.
                        if turned == nil, abs(value.translation.width) < 1 { hold() } else { drag(value.translation.width) }
                    }
                    .onEnded { value in
                        letGo(speed: value.velocity.width)
                        NSCursor.openHand.set()
                    }
            )
            .onContinuousHover { phase in
                switch phase {
                case .active: if !held { NSCursor.openHand.set() }
                case .ended: if turned == nil { NSCursor.arrow.set() }
                }
            }
            .accessibilityHidden(true)
    }
    #endif
}

#if os(iOS)
/// Takes drags that start sideways and leaves the rest to the scroll view it's in.
private struct SidewaysDrag: UIViewRepresentable {
    let touched: @MainActor () -> Void
    let dragged: @MainActor (Double) -> Void
    let ended: @MainActor (Double) -> Void

    func makeUIView(context: Context) -> TouchView { TouchView() }

    func updateUIView(_ view: TouchView, context: Context) {
        view.touched = touched
        view.dragged = dragged
        view.ended = ended
    }

    final class TouchView: UIView, UIGestureRecognizerDelegate {
        var touched: @MainActor () -> Void = {}
        var dragged: @MainActor (Double) -> Void = { _ in }
        var ended: @MainActor (Double) -> Void = { _ in }
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(panned))

        init() {
            super.init(frame: .zero)
            backgroundColor = .clear
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            addGestureRecognizer(pan)
        }

        required init?(coder: NSCoder) { nil }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard recognizer === pan else { return super.gestureRecognizerShouldBegin(recognizer) }
            let speed = pan.velocity(in: self)
            return abs(speed.x) > abs(speed.y)
        }

        @objc private func panned() {
            switch pan.state {
            case .began:
                // From here, not from where the finger came down: the boat doesn't jump.
                pan.setTranslation(.zero, in: self)
                dragged(0)
            case .changed: dragged(pan.translation(in: self).x)
            case .ended: ended(pan.velocity(in: self).x)
            case .cancelled, .failed: ended(0)
            default: break
            }
        }

        // The finger on the boat, before it moves. Once the drag has begun, the drag says the rest.
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { touched() }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { released() }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { released() }

        private func released() {
            if pan.state != .began, pan.state != .changed { ended(0) }
        }
    }
}
#endif
