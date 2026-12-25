import Foundation

// The three moments where Kip's boat moves (kip#212), as timing and position math only. The
// app draws the pictures. Everything is worked out from the clock, so whichever view draws the
// boat next goes on from the same picture.

enum Ease {
    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }

    /// 0 before `a`, 1 after `b`, and eased in and out between.
    static func inOut(_ a: Double, _ b: Double, _ t: Double) -> Double {
        let x = clamp((t - a) / (b - a))
        return x * x * (3 - 2 * x)
    }

    /// The same, but quick at first and slow at the end.
    static func out(_ a: Double, _ b: Double, _ t: Double) -> Double {
        1 - pow(1 - clamp((t - a) / (b - a)), 3)
    }
}

// MARK: - While Kip works

/// What to draw of the small boat at one moment.
public struct BoatPose: Equatable, Sendable {
    public enum Picture: Equatable, Sendable {
        case still
        /// `rock_00` to `rock_24`, half a degree apart. 12 is level.
        case rock(Int)
        /// `nod_00` to `nod_47`, 60 a second. The last one is the still.
        case nod(Int)

        /// The picture's name in the app. nil for the still.
        public var name: String? {
            switch self {
            case .still: return nil
            case .rock(let n): return "rock_" + Self.twoDigits(n)
            case .nod(let n): return "nod_" + Self.twoDigits(n)
            }
        }

        private static func twoDigits(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    }

    /// A bit of smoke from the funnel, behind the boat. All in shares of the boat's size.
    public struct Puff: Equatable, Sendable {
        /// Its middle, from the boat's top left corner. It rises past the top, so `y` goes below 0.
        public var x: Double
        public var y: Double
        /// How wide its picture is drawn.
        public var size: Double
        public var opacity: Double
    }

    public var picture: Picture
    public var puffs: [Puff]

    public init(picture: Picture = .still, puffs: [Puff] = []) {
        self.picture = picture
        self.puffs = puffs
    }

    public static let still = BoatPose()
}

/// One stretch of work: the boat rocks through it, levels out at the end of it, and may nod.
public struct BoatSpell: Equatable, Sendable {
    public var started: Date
    /// nil while Kip works.
    public var ended: Date?
    public var nods: Bool

    public init(started: Date, ended: Date? = nil, nods: Bool = false) {
        self.started = started
        self.ended = ended
        self.nods = nods
    }

    /// Seconds from one rock, and one puff, to the next.
    static let period = 2.8
    /// How far it leans, in degrees.
    static let lean = 4.5
    /// Seconds it takes to level out.
    static let levelling = 0.7
    static let nodPictures = 48
    static let nodRate = 60.0
    static let puffLife = 1.8

    /// When it's back to the still. nil while Kip works.
    public var restsAt: Date? {
        ended?.addingTimeInterval(Self.levelling + (nods ? Double(Self.nodPictures) / Self.nodRate : 0))
    }

    public func pose(at now: Date) -> BoatPose {
        let t = now.timeIntervalSince(started)
        guard t > 0 else { return .still }
        if let restsAt, now >= restsAt { return .still }
        // Seconds since the work ended, below 0 until it does.
        let e = ended.map { now.timeIntervalSince($0) } ?? -1
        if e >= Self.levelling {
            // A hair over, so a frame that falls on a picture's own time doesn't round down.
            return BoatPose(picture: .nod(min(Self.nodPictures - 1, Int((e - Self.levelling) * Self.nodRate + 1e-6))))
        }
        let grow = Ease.inOut(0, 1.2, t), calm = 1 - Ease.inOut(0, Self.levelling, e)
        let angle = Self.lean * grow * calm * sin(2 * .pi * t / Self.period)
        return BoatPose(picture: .rock(Int(((angle + 6) / 0.5).rounded())), puffs: puffs(t: t, e: e))
    }

    /// One puff each rock, and a smaller one just after. None starts once the work has ended, and
    /// any in the air fade.
    private func puffs(t: Double, e: Double) -> [BoatPose.Puff] {
        let fade = 1 - Ease.inOut(0, 0.45, e)
        guard fade > 0 else { return [] }
        let end = ended.map { $0.timeIntervalSince(started) } ?? .infinity
        var puffs: [BoatPose.Puff] = []
        // Only the last ones can still be in the air, however long Kip has worked.
        let latest = Int(t / Self.period)
        for k in max(0, latest - 1)...latest {
            for (j, small) in [(lag: 0.0, size: 1.0), (lag: 0.34, size: 0.68)].enumerated() {
                let born = 0.55 + Double(k) * Self.period + small.lag
                let u = (t - born) / Self.puffLife
                guard born < end, u > 0, u < 1 else { continue }
                let rise = Ease.out(0, 1, u), second = Double(j)
                puffs.append(BoatPose.Puff(
                    x: 0.535 + 0.035 * sin(2.2 * u + 2 * second) + 0.02 * second,
                    y: 0.25 - 0.40 * rise,
                    size: 1.55 * small.size * (0.09 + 0.13 * rise),
                    opacity: 0.8 * Ease.inOut(0, 0.12, u) * (1 - Ease.inOut(0.40, 1, u)) * fade))
            }
        }
        return puffs
    }
}

/// When a conversation's boat rocks: kept with the conversation, not in a view, because the line
/// at the end of a chat gives way to the reply's last line the moment Kip is done.
public struct BoatClock: Equatable, Sendable {
    /// Work shorter than this ends without a nod.
    static let nodAfter: TimeInterval = 5
    static let blink: TimeInterval = 0.05

    public private(set) var spell: BoatSpell
    /// The one before, which finishes levelling out or nodding before the next rock grows in.
    private var before: BoatSpell?
    /// Seconds already worked on this reply, before Kip had to wait for you.
    private var worked: TimeInterval = 0

    public init(workingSince now: Date) {
        spell = BoatSpell(started: now)
    }

    public var isWorking: Bool { spell.ended == nil }
    /// When the boat is still again. nil while Kip works.
    public var restsAt: Date? { spell.restsAt }

    /// Seconds the boat takes to give way to the reply's buttons.
    public static let fade: TimeInterval = 0.2

    /// When it starts to give way (kip#231): after its nod, or as soon as Kip is done when there's
    /// none. nil while Kip works.
    public var leavesAt: Date? { spell.nods ? spell.restsAt : spell.ended }

    /// Whether the boat still has the buttons' place. It goes by the time alone: whenever it's
    /// asked once the fade is over, the answer is no, so the buttons can't be left waiting for a
    /// last picture of the boat that never came (kip#234).
    public func isLeaving(at now: Date) -> Bool {
        guard let leavesAt else { return false }
        return now < leavesAt.addingTimeInterval(Self.fade)
    }

    /// Kip works, or goes on after waiting for you.
    public mutating func work(at now: Date) {
        guard let ended = spell.ended else { return }
        if !spell.nods, now.timeIntervalSince(ended) < Self.blink {
            // It never really stopped: one thing it was busy with gave way to the next.
            worked = max(0, worked - ended.timeIntervalSince(spell.started))
            spell.ended = nil
        } else if let rests = spell.restsAt, rests > now {
            before = spell
            spell = BoatSpell(started: rests)
        } else {
            before = nil
            spell = BoatSpell(started: now)
        }
    }

    /// Kip waits for your OK or your answer, or nothing says how the work ended: no nod.
    public mutating func pause(at now: Date) {
        guard isWorking else { return }
        worked += duration(at: now)
        end(at: now, nods: false)
    }

    /// The reply is done. It nods when that went well and took a while.
    public mutating func finish(well: Bool, at now: Date) {
        if isWorking {
            end(at: now, nods: well && worked + duration(at: now) >= Self.nodAfter)
        }
        worked = 0
    }

    public func pose(at now: Date) -> BoatPose {
        if let before, now < spell.started { return before.pose(at: now) }
        return spell.pose(at: now)
    }

    private func duration(at now: Date) -> TimeInterval { max(0, now.timeIntervalSince(spell.started)) }

    private mutating func end(at now: Date, nods: Bool) {
        if now <= spell.started, let last = before {
            // Over before the last nod was: that nod is all there is to see.
            spell = last
            before = nil
        } else {
            spell.ended = now
            spell.nods = nods
        }
    }
}

// MARK: - Turning it by hand

/// The welcome screen's boat, turned with a finger or the pointer. In degrees, where dragging to
/// the right goes up and every full turn is the still.
public enum BoatTurn {
    public static let pictures = 144
    static let step = 360.0 / Double(pictures)

    /// `turn_000` is the still. The numbers go up as the bow comes toward you and on to the left, so
    /// dragging to the right counts down.
    public static func picture(at degrees: Double) -> String {
        let n = Int((-degrees / step).rounded()) % pictures
        let digits = String(n < 0 ? n + pictures : n)
        return "turn_" + String(repeating: "0", count: 3 - digits.count) + digits
    }

    /// After you let go: it keeps your speed, slows, and stops on the still.
    public struct Settling: Equatable, Sendable {
        static let slowing = 3.6
        /// Slower than this, in degrees a second, isn't going anywhere.
        static let barely = 40.0
        static let fastest = 2_400.0
        /// A flick: fast enough to go round once more.
        static let flick = 360.0
        /// By now it's within half a picture of the still, and stays there.
        public static let seconds = 2.6

        public let target: Double
        let left: Double
        let speed: Double

        /// - Parameters:
        ///   - degrees: how far it was turned.
        ///   - speed: in degrees a second, when you let go.
        public init(from degrees: Double, speed: Double) {
            var speed = min(Self.fastest, max(-Self.fastest, speed))
            let turns = degrees / 360
            var target: Double
            if abs(speed) < Self.barely {
                target = turns.rounded() * 360
            } else {
                target = (speed > 0 ? turns.rounded(.up) : turns.rounded(.down)) * 360
                // It never runs past the still and comes back: a flick takes another turn, and
                // anything slower just stops there.
                if abs(speed) >= Self.flick {
                    while abs(target - degrees) * Self.slowing < abs(speed) { target += speed > 0 ? 360 : -360 }
                } else if abs(target - degrees) * Self.slowing < abs(speed) {
                    speed = (target - degrees) * Self.slowing
                }
            }
            self.target = target
            self.left = target - degrees
            self.speed = speed
        }

        public func degrees(after s: Double) -> Double {
            guard s < Self.seconds else { return target }
            let s = max(0, s)
            return target - (left + (Self.slowing * left - speed) * s) * exp(-Self.slowing * s)
        }
    }
}

// MARK: - The first pairing

/// On the Mac: the code gives way to the boat, which sails off the sheet's right edge. In
/// seconds since the new device was seen.
public enum PairingFarewell {
    public static let clipStarts = 0.16
    public static let closes = 3.4
    public static let boatSize = 250.0

    public static func code(at t: Double) -> Double { 1 - Ease.inOut(0, 0.22, t) }
    public static func boatOpacity(at t: Double) -> Double { Ease.clamp((t - 0.04) / 0.12) }
    /// Grows a touch past its size, then settles. Never quite 0, which can't be drawn.
    public static func boatScale(at t: Double) -> Double {
        let x = Ease.clamp((t - 0.04) / 0.40) - 1
        return max(0.01, 1 + 2 * x * x * x + x * x)
    }
    /// Points to the right of where the code was.
    public static func boatOffset(at t: Double) -> Double { 690 * pow(max(0, t - 0.68), 2.1) }
    public static func done(at t: Double) -> Double { Ease.inOut(1.5, 1.85, t) }
    /// With Reduce Motion there's no boat to wait for.
    public static func doneWithoutMotion(at t: Double) -> Double { Ease.inOut(0.2, 0.5, t) }
}

/// On the iPhone or iPad: the boat sails in, stops, and Kip says hello. In seconds since pairing
/// worked.
public enum PairingHello {
    public static let clipStarts = 0.98
    public static let lands = 2.3
    public static let fades = 4.25
    public static let ends = 4.6
    public static let boatSize = 258.0

    /// Points from the middle, for a screen this wide: from just off the left edge to 0.
    public static func boatOffset(at t: Double, width: Double, size: Double = boatSize) -> Double {
        let left = 1 - Ease.out(1.03, lands, t)
        return -(width / 2 + size / 2 + 4) * pow(left, 1.25)
    }
    public static func hello(at t: Double) -> Double { Ease.inOut(2.33, 2.73, t) }
    public static func line(at t: Double) -> Double { Ease.inOut(2.53, 2.93, t) }
    public static func all(at t: Double) -> Double { 1 - Ease.inOut(fades, ends, t) }
    /// With Reduce Motion the still only fades in.
    public static func boatWithoutMotion(at t: Double) -> Double { Ease.inOut(clipStarts, clipStarts + 0.3, t) }

    /// "Hello, Todd", or "Hello" when Kip doesn't know your name.
    public static func words(name: String?) -> String {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? String(localized: "Hello") : String(localized: "Hello, \(name)")
    }
}

extension PairedDevice {
    /// "Your iPhone is paired", going by the name it gave itself.
    public var pairedWords: String {
        if name.localizedCaseInsensitiveContains("ipad") { return String(localized: "Your iPad is paired") }
        if !name.localizedCaseInsensitiveContains("iphone"), name.localizedCaseInsensitiveContains("mac") { return String(localized: "Your Mac is paired") }
        return String(localized: "Your iPhone is paired")
    }
}
