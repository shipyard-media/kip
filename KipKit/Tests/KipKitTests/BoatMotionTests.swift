import Foundation
import Testing
@testable import KipKit

/// Kip's boat moves in three places, worked out from the clock alone (kip#212).
@Suite("How Kip's boat moves")
struct BoatMotionTests {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    func at(_ t: Double) -> Date { start.addingTimeInterval(t) }

    // MARK: While Kip works

    @Test("It rocks around level, and has hardly begun in the first moments")
    func rocks() {
        let clock = BoatClock(workingSince: start)
        #expect(clock.pose(at: at(0.1)).picture == .rock(12))
        // The top of the second rock, and the bottom: 4.5 degrees each way.
        #expect(clock.pose(at: at(2.8 + 0.7)).picture == .rock(21))
        #expect(clock.pose(at: at(2.8 + 2.1)).picture == .rock(3))
        #expect(clock.restsAt == nil)
    }

    @Test("Smoke comes out now and then, rises and thins out")
    func puffs() throws {
        let clock = BoatClock(workingSince: start)
        #expect(clock.pose(at: at(0.5)).puffs.isEmpty)
        let young = try #require(clock.pose(at: at(0.85)).puffs.first), old = try #require(clock.pose(at: at(2.2)).puffs.first)
        #expect(old.y < young.y && old.size > young.size && old.opacity < young.opacity)
        // However long it has worked, never more than the two of one rock.
        for t in stride(from: 600.0, to: 603, by: 0.05) { #expect(clock.pose(at: at(t)).puffs.count <= 2) }
    }

    @Test("Whenever the work ends, it's level with no smoke 0.7 seconds later, and never jumps on the way")
    func levelsOut() {
        for end in stride(from: 5.0, to: 11, by: 0.13) {
            var clock = BoatClock(workingSince: start)
            let before = clock.pose(at: at(end))
            clock.finish(well: true, at: at(end))
            #expect(clock.pose(at: at(end)) == before)
            #expect(clock.pose(at: at(end + 0.701)).puffs.isEmpty)
            #expect(clock.pose(at: at(end + 0.701)).picture == .nod(0))
            var last = 12
            for e in stride(from: 0.0, to: 0.7, by: 1.0 / 60) {
                guard case .rock(let n) = clock.pose(at: at(end + e)).picture else { Issue.record("not rocking"); return }
                if e > 0 { #expect(abs(n - last) <= 1) }
                last = n
            }
            #expect(abs(last - 12) <= 1)
        }
    }

    @Test("It nods once after five seconds or more, and ends on the still")
    func nods() throws {
        var clock = BoatClock(workingSince: start)
        clock.finish(well: true, at: at(6))
        #expect(clock.pose(at: at(6.7 + 47.5 / 60)).picture == .nod(47))
        let rests = try #require(clock.restsAt)
        #expect(abs(rests.timeIntervalSince(at(7.5))) < 0.001)
        #expect(clock.pose(at: rests) == .still)
        #expect(clock.pose(at: at(3_600)) == .still)
    }

    @Test("No nod after a quick one, a stop, a failure, or while it waits for you")
    func staysQuiet() {
        var quick = BoatClock(workingSince: start)
        quick.finish(well: true, at: at(4.9))
        var stopped = BoatClock(workingSince: start)
        stopped.finish(well: false, at: at(60))
        var waiting = BoatClock(workingSince: start)
        waiting.pause(at: at(60))
        for (clock, end) in [(quick, 4.9), (stopped, 60.0), (waiting, 60.0)] {
            #expect(clock.pose(at: at(end + 0.701)) == .still)
        }
    }

    @Test("The buttons take its place after the nod, or at once when there's none")
    func givesWay() {
        var long = BoatClock(workingSince: start)
        #expect(long.leavesAt == nil && !long.isLeaving(at: at(9)))
        long.finish(well: true, at: at(10))
        #expect(long.leavesAt == long.restsAt)
        #expect(long.isLeaving(at: at(11.4)))
        #expect(!long.isLeaving(at: at(11.75)))
        for (well, seconds) in [(true, 4.0), (false, 60.0)] {
            var clock = BoatClock(workingSince: start)
            clock.finish(well: well, at: at(seconds))
            #expect(clock.leavesAt == at(seconds))
            #expect(!clock.isLeaving(at: at(seconds + 0.21)))
        }
    }

    @Test("At the very end of its fade the boat is gone, whatever the time of day", arguments: 0..<200)
    func neverStuck(n: Int) {
        // Dates round to about a ten millionth of a second, which kept the buttons away (kip#234).
        let began = Date(timeIntervalSinceReferenceDate: 820_000_000 + Double(n) * 1.234567)
        for seconds in [2.0, 9.0] {
            var clock = BoatClock(workingSince: began)
            clock.finish(well: true, at: began.addingTimeInterval(seconds))
            #expect(!clock.isLeaving(at: clock.leavesAt!.addingTimeInterval(BoatClock.fade)))
        }
    }

    @MainActor
    @Test("A reply that ends in an open chat leaves the boat's place to its buttons", arguments: ["success", "done", "error", "cancelled"])
    func endsInAnOpenChat(state: String) throws {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "Santiago.", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Santiago."))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: state)))
        #expect(store.liveLine(in: "c") == nil)
        // The words its buttons are for are there and complete, not only after the chat loads again.
        #expect(ReplySegments.lastWords(run: "r", in: store.messages["c"] ?? [])?.status == .sent)
        let boat = try #require(store.boats["c"])
        #expect(boat.leavesAt != nil && !boat.isLeaving(at: Date().addingTimeInterval(BoatClock.fade)))
    }

    @Test("The time before it had to ask counts, and an answer starts it rocking again")
    func goesOnAfterAsking() {
        var clock = BoatClock(workingSince: start)
        clock.pause(at: at(4))
        clock.work(at: at(100))
        #expect(clock.isWorking)
        #expect(clock.pose(at: at(100)) == .still)
        clock.finish(well: true, at: at(102))
        #expect(clock.pose(at: at(102.8)).picture.name?.hasPrefix("nod") == true)
    }

    @Test("New work lets a nod finish first")
    func newWorkWaitsForTheNod() {
        var clock = BoatClock(workingSince: start)
        clock.finish(well: true, at: at(10))
        clock.work(at: at(10.9))
        #expect(clock.pose(at: at(11.2)).picture.name?.hasPrefix("nod") == true)
        #expect(clock.pose(at: at(11.6)).picture == .rock(12))
        // Over before the nod was: nothing else to see.
        var short = BoatClock(workingSince: start)
        short.finish(well: true, at: at(10))
        short.work(at: at(10.9))
        short.finish(well: true, at: at(11))
        #expect(short.pose(at: at(11.2)).picture.name?.hasPrefix("nod") == true)
        #expect(short.pose(at: at(11.6)) == .still)
    }

    @Test("One thing giving way to the next isn't a stop")
    func noDipBetween() {
        var clock = BoatClock(workingSince: start)
        clock.pause(at: at(3.5))
        clock.work(at: at(3.501))
        #expect(clock == BoatClock(workingSince: start))
    }

    @MainActor
    @Test("The store keeps each conversation's boat")
    func store() {
        let store = ChatStore()
        #expect(store.boats["c"] == nil)
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        #expect(store.boats["c"]?.isWorking == true)
        let asks = Approval(id: "ap", kind: .tool, title: "Run", conv: "c", run: "r")
        store.apply(.approval(asks))
        #expect(store.boats["c"]?.isWorking == false)
        var answered = asks
        answered.state = "approved"
        store.apply(.approval(answered))
        #expect(store.boats["c"]?.isWorking == true)
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))
        #expect(store.boats["c"]?.isWorking == false)
        #expect(RunInfo(id: "r", conv: "c", state: "success").endedWell)
        for state in ["cancelled", "error", "limit"] { #expect(!RunInfo(id: "r", conv: "c", state: state).endedWell) }
    }

    // MARK: Turning it by hand

    @Test("Dragging right brings its face to the right, and a full turn is the still")
    func turning() {
        #expect(BoatTurn.picture(at: 0) == "turn_000")
        #expect(BoatTurn.picture(at: 15) == "turn_138")
        #expect(BoatTurn.picture(at: -15) == "turn_006")
        #expect(BoatTurn.picture(at: 1) == "turn_000")
        #expect(BoatTurn.picture(at: 720) == "turn_000")
    }

    @Test("Let go, it keeps its speed, never turns back, and stops on the still", arguments: [
        (215.0, 193.0), (10, 900), (350, 60), (-100, -300), (5, 0), (200, 10), (90, 5_000),
    ])
    func settles(from: Double, speed: Double) {
        let path = BoatTurn.Settling(from: from, speed: speed)
        #expect(path.target.truncatingRemainder(dividingBy: 360) == 0)
        #expect(abs(path.degrees(after: 0) - from) < 0.001)
        let way = path.target >= from ? 1.0 : -1.0
        if abs(speed) >= 40 { #expect(way == (speed > 0 ? 1 : -1)) }
        var last = from
        for s in stride(from: 0.0, through: 3, by: 1.0 / 60) {
            let now = path.degrees(after: s)
            // Barely moving the other way, it may drift on a little first.
            if abs(speed) >= 40 || speed == 0 { #expect((now - last) * way > -0.001) }
            last = now
        }
        #expect(last == path.target)
        #expect(BoatTurn.picture(at: path.degrees(after: BoatTurn.Settling.seconds - 0.001)) == "turn_000")
    }

    // MARK: The first pairing

    @Test("On the Mac the code gives way to the boat, which is gone before the good news")
    func farewell() {
        #expect(PairingFarewell.code(at: 0) == 1 && PairingFarewell.code(at: 0.3) == 0)
        #expect(PairingFarewell.boatOpacity(at: 0) == 0)
        #expect(PairingFarewell.boatScale(at: 0.5) == 1)
        #expect(PairingFarewell.boatOffset(at: 0.68) == 0)
        // Half the sheet and half the boat: out of sight.
        #expect(PairingFarewell.boatOffset(at: 1.4) > 160 + 125)
        #expect(PairingFarewell.done(at: 1.5) == 0 && PairingFarewell.done(at: 2) == 1)
    }

    @Test("On the iPhone it comes in from out of sight and stops in the middle", arguments: [375.0, 440, 1_032])
    func hello(width: Double) {
        #expect(PairingHello.boatOffset(at: 0, width: width) == -(width / 2 + 133))
        #expect(PairingHello.boatOffset(at: PairingHello.lands, width: width) == 0)
        #expect(PairingHello.all(at: 4) == 1 && PairingHello.all(at: PairingHello.ends) == 0)
        #expect(PairingHello.words(name: " Todd ") == "Hello, Todd")
        #expect(PairingHello.words(name: nil) == "Hello" && PairingHello.words(name: " ") == "Hello")
    }

    @Test("The Mac says what paired")
    func pairedWords() {
        #expect(PairedDevice(id: "1", name: "Mackenzie\u{2019}s iPhone").pairedWords == "Your iPhone is paired")
        #expect(PairedDevice(id: "2", name: "iPad").pairedWords == "Your iPad is paired")
        #expect(PairedDevice(id: "3", name: "Todd\u{2019}s MacBook Air").pairedWords == "Your Mac is paired")
        #expect(PairedDevice(id: "4", name: "").pairedWords == "Your iPhone is paired")
    }

    // MARK: The pictures

    @Test("Every picture it can ask for is in the app")
    func pictures() {
        let folder = KipBoatTests.repoRoot.appendingPathComponent("Kip/Resources/Tugboat")
        func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent(path + ".webp").path) }
        #expect(has("kip-still") && has("work/puff"))
        for n in 3...21 { #expect(has("work/" + BoatPose.Picture.rock(n).name!)) }
        for n in 0..<48 { #expect(has("work/" + BoatPose.Picture.nod(n).name!)) }
        for n in 0..<BoatTurn.pictures { #expect(has("turn/" + BoatTurn.picture(at: Double(n) * 2.5))) }
    }

    @Test("The clips play in two places, both of them the first pairing")
    func clips() throws {
        let views = KipBoatTests.repoRoot.appendingPathComponent("Kip")
        let files = try #require(FileManager.default.enumerator(at: views, includingPropertiesForKeys: nil))
        var places: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            if try String(contentsOf: file, encoding: .utf8).contains("KipClip(") { places.append(file.lastPathComponent) }
        }
        #expect(places.sorted() == ["PairedDevicesSection.swift", "PairedHello.swift"])
    }
}
