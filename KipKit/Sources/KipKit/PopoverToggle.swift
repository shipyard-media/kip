import Foundation

/// Decides what a click on a control that shows a popover should do: the sidebar's profile
/// bar and its menu. Each click on the control toggles the menu, and no click is lost or
/// counted twice, however fast they come.
///
/// The control's action alone can't get this right on the Mac. A popover there closes itself
/// on the mouse-down of any click outside it, the control included, before the control sees
/// that click. The control also only acts on mouse-up, which makes opening feel slow. So the
/// Mac reports each mouse-down on the control (`pressBegan`) and opens or closes right away,
/// like a menu. It also reports each time the popover closes itself (`popoverClosedItself`),
/// so a press can tell whether that close came from this very click. The control's action
/// (`activated`) then only acts when no press went before it: the keyboard, VoiceOver, or a
/// tap on iPhone and iPad.
///
/// Some presses never reach the control's action on mouse-up: a click on the control that
/// closed the open popover, and a press dragged off the control. Once that mouse-up has been
/// handled, the Mac says so (`pressEnded`), so the press stops waiting for a release and a
/// later VoiceOver activation that still sees the old mouse-up isn't taken for it.
///
/// Times are seconds on one clock, e.g. `NSEvent.timestamp`. AppKit stamps every effect of one
/// mouse-down with that event's time, so "the same click" is an exact match, not a guess.
/// Nothing here reads the clock, so tests can play any sequence of events.
public struct PopoverToggle: Equatable, Sendable {
    /// Two moments at most this far apart belong to the same mouse-down. A second click can't
    /// come this soon: it needs a mouse-up in between.
    public static let sameClick: TimeInterval = 0.01
    /// The longest a click is held. Only used when a mouse-up arrives whose mouse-down was
    /// never reported, to tell whether the popover closed on that click's way down.
    public static let longestClick: TimeInterval = 1.0

    /// The latest mouse-down on the control.
    private var pressedAt: TimeInterval?
    /// Whether that press's mouse-up has already reached the control's action, or has been
    /// handled without reaching it (`pressEnded`).
    private var pressReleased = false
    /// When the popover last closed itself, until a click accounts for it.
    private var closedItselfAt: TimeInterval?
    /// Counts the mouse-downs on the control, so a mouse-up that finishes later can tell
    /// whether a newer press has begun since.
    private var pressCount = 0

    public init() {}

    /// The popover closed on its own: a click outside it, Escape, or switching apps. Not when
    /// the app closes it.
    public mutating func popoverClosedItself(at time: TimeInterval) {
        closedItselfAt = time
    }

    /// A mouse-down landed on the control. Returns whether the popover should show now, or
    /// nil to leave it as it is.
    public mutating func pressBegan(at time: TimeInterval, isPresented: Bool) -> Bool? {
        pressedAt = time
        pressCount += 1
        pressReleased = false
        if let closed = closedItselfAt, closed >= time - Self.sameClick {
            // The popover closed on this very mouse-down: it was a click to close.
            closedItselfAt = nil
            return nil
        }
        // An earlier close (a click elsewhere) isn't this press's. This press handles its own
        // release, so the old close mustn't swallow a later activation.
        closedItselfAt = nil
        return !isPresented
    }

    /// Which press is the latest. Read when a mouse-up arrives, and handed back to
    /// `pressEnded(afterPress:)` once that mouse-up has been handled.
    public var currentPress: Int { pressCount }

    /// A mouse-up at `time` that arrived while `press` was the latest has been handled,
    /// whether or not it reached the control's action. If no newer press began meanwhile, a
    /// press still waiting for its release stops waiting: its release already came and went.
    ///
    /// A close recorded before that mouse-up belongs to a click that is now over, whether or
    /// not its mouse-up ran the control's action. Forgetting it keeps a later VoiceOver
    /// activation that still sees that mouse-up from being taken for the click that closed
    /// the popover.
    public mutating func pressEnded(afterPress press: Int, at time: TimeInterval) {
        guard press == pressCount else { return }
        pressReleased = true
        if let closed = closedItselfAt, closed <= time + Self.sameClick {
            closedItselfAt = nil
        }
    }

    /// The control's action ran. `release` is the mouse-up's time when a click triggered it;
    /// nil for the keyboard, VoiceOver or a touch. Returns whether the popover should show
    /// now, or nil to leave it as it is.
    public mutating func activated(pointerReleaseAt release: TimeInterval?, isPresented: Bool) -> Bool? {
        if let release {
            if let pressed = pressedAt, !pressReleased, release >= pressed - Self.sameClick {
                // The end of a click already handled when it went down.
                pressReleased = true
                closedItselfAt = nil
                return nil
            }
            if let closed = closedItselfAt, release >= closed - Self.sameClick,
               release - closed <= Self.longestClick {
                // A click whose mouse-down went unreported, and which closed the popover on
                // its way down. Opening again would undo it.
                closedItselfAt = nil
                return nil
            }
        }
        // Whatever this activation is, it has been dealt with; no earlier close is left over.
        closedItselfAt = nil
        return !isPresented
    }
}
