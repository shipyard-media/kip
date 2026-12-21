
import AppKit

// Reproducible live check for the Mac sidebar conversation rows (#92): drives a Debug build of Kip in
// demo mode with real mouse events and reads back what AppKit and the accessibility tree report:
// the pointing hand and hover fill on hover, left-click selection, the right-click Rename/Delete menu,
// and a drag. It needs the Mac screen, so it is run by hand, not in CI:
//   swiftc -O scripts/verify-sidebar-hover.swift -o /tmp/verify-sidebar-hover
//   /tmp/verify-sidebar-hover /path/to/Kip.app
// It prints one PASS/FAIL line per check and exits non-zero if any check fails.

let args = CommandLine.arguments
guard args.count > 1 else { print("usage: verify-sidebar-hover <Kip.app>"); exit(2) }
let appPath = args[1]
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String) {
    print("\(ok ? "PASS" : "FAIL")  \(name): \(detail)")
    if !ok { failures += 1 }
}
func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

// Cursor on screen, identified by the image AppKit reports for the system cursor.
func sig(_ c: NSCursor) -> Data? { c.image.tiffRepresentation }
let handSig = sig(.pointingHand)
func cursorName() -> String {
    guard let s = NSCursor.currentSystem, let t = sig(s) else { return "unknown" }
    return t == handSig ? "pointingHand" : "arrow"
}

// Mouse events.
func move(_ p: CGPoint) {
    let start = CGEvent(source: nil)!.location
    for i in 1...12 {
        let t = Double(i) / 12
        let q = CGPoint(x: start.x + (p.x - start.x) * t, y: start.y + (p.y - start.y) * t)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: q, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(20000)
    }
    // A small wiggle inside the target, as a hand moving the mouse would.
    for dx in [2.0, -2.0] {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: p.x + dx, y: p.y), mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(30000)
    }
    wait(0.9)
}
func click(_ p: CGPoint, right: Bool) {
    move(p)
    let down: CGEventType = right ? .rightMouseDown : .leftMouseDown
    let up: CGEventType = right ? .rightMouseUp : .leftMouseUp
    let button: CGMouseButton = right ? .right : .left
    CGEvent(mouseEventSource: nil, mouseType: down, mouseCursorPosition: p, mouseButton: button)?.post(tap: .cghidEventTap)
    usleep(80000)
    CGEvent(mouseEventSource: nil, mouseType: up, mouseCursorPosition: p, mouseButton: button)?.post(tap: .cghidEventTap)
    wait(1.0)
}
func key(_ code: CGKeyCode) {
    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
    wait(0.6)
}

// Pixels, for the hover fill.
func capture() -> NSBitmapImageRep? {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("kip-verify-\(UUID().uuidString).png")
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", url.path]; try? p.run(); p.waitUntilExit()
    defer { try? FileManager.default.removeItem(at: url) }
    guard let d = try? Data(contentsOf: url) else { return nil }
    return NSBitmapImageRep(data: d)
}
let scale = Double(NSScreen.screens[0].backingScaleFactor)
/// Average brightness of a strip in the row's leading margin, in screen points.
func brightness(_ img: NSBitmapImageRep, x: Double, y: Double) -> Double {
    var sum = 0.0, n = 0.0
    for px in Int(x * scale)..<Int((x + 6) * scale) {
        for py in Int((y - 4) * scale)..<Int((y + 4) * scale) {
            if let c = img.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB) {
                sum += Double(c.redComponent + c.greenComponent + c.blueComponent) / 3; n += 1
            }
        }
    }
    return n > 0 ? sum / n : 0
}

// Accessibility.
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; AXUIElementCopyAttributeValue(e, a as CFString, &v); return v }
func children(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func find(_ e: AXUIElement, _ pred: (AXUIElement) -> Bool, depth: Int = 0) -> [AXUIElement] {
    var out = pred(e) ? [e] : []
    if depth < 16 { for c in children(e) { out += find(c, pred, depth: depth + 1) } }
    return out
}
func role(_ e: AXUIElement) -> String { attr(e, kAXRoleAttribute) as? String ?? "" }
func point(_ e: AXUIElement, _ a: String) -> CGPoint { var p = CGPoint.zero; if let v = attr(e, a) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }; return p }
func size(_ e: AXUIElement) -> CGSize { var s = CGSize.zero; if let v = attr(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }; return s }

// Launch the Debug build in demo mode, showing the sidebar list.
let app = Process()
app.executableURL = URL(fileURLWithPath: appPath + "/Contents/MacOS/Kip")
var env = ProcessInfo.processInfo.environment
env["KIP_DEMO"] = "1"; env["KIP_DEMO_SCREEN"] = "conversation"; env["KIP_DEMO_APPEARANCE"] = "light"
env.removeValue(forKey: "KIP_DEMO_HOVER_ROW")
app.environment = env
app.standardOutput = FileHandle.nullDevice; app.standardError = FileHandle.nullDevice
try! app.run()
defer { app.terminate() }
let ax = AXUIElementCreateApplication(app.processIdentifier)
var window: AXUIElement?
for _ in 0..<40 {
    wait(0.5)
    if let w = (attr(ax, kAXWindowsAttribute) as? [AXUIElement])?.first { window = w; break }
}
guard let window else { print("FAIL  Kip window did not appear"); exit(1) }
AXUIElementPerformAction(window, kAXRaiseAction as CFString)
NSRunningApplication(processIdentifier: app.processIdentifier)?.activate()
wait(2.0)
let winOrigin = point(window, kAXPositionAttribute)
print("Kip Debug (demo, conversation) pid \(app.processIdentifier), window at \(Int(winOrigin.x)),\(Int(winOrigin.y)) size \(size(window))")

func title() -> String { attr(window, kAXTitleAttribute) as? String ?? "" }
struct Row { let y: Double; let h: Double; let selected: Bool; let center: CGPoint }
func rows() -> [Row] {
    let outlines = find(window) { role($0) == "AXOutline" }
    guard let list = outlines.first else { return [] }
    var seen = Set<Double>()
    var out: [Row] = []
    for r in find(list) { role($0) == "AXRow" } {
        let p = point(r, kAXPositionAttribute), s = size(r)
        if s.height < 20 || seen.contains(p.y) { continue }
        seen.insert(p.y)
        let sel = (attr(r, kAXSelectedAttribute) as? Bool) ?? false
        out.append(Row(y: Double(p.y), h: Double(s.height), selected: sel, center: CGPoint(x: p.x + 150, y: p.y + s.height / 2)))
    }
    return out.sorted { $0.y < $1.y }
}
func describe(_ rs: [Row]) -> String {
    rs.enumerated().map { "\($0.offset)\($0.element.selected ? "*" : "")" }.joined(separator: " ")
}

var rs = rows()
print("sidebar rows (index, * = selected): \(describe(rs))")
guard rs.count >= 3 else { print("FAIL  expected at least 3 sidebar rows, found \(rs.count)"); exit(1) }
let away = CGPoint(x: winOrigin.x + size(window).width * 0.65, y: winOrigin.y + size(window).height * 0.35)

// Pick rows: the selected one, and two unselected conversation rows below the first entries.
guard let selIdx = rs.firstIndex(where: { $0.selected }) else { print("FAIL  no selected row"); exit(1) }
let unsel = rs.indices.filter { $0 != selIdx && rs[$0].y > rs[selIdx].y }
guard unsel.count >= 2 else { print("FAIL  need two unselected rows below the selection"); exit(1) }
let hoverIdx = unsel[0], clickIdx = unsel[1]
let marginX = Double(winOrigin.x) + 24

// 1. Hover an unselected row: pointing hand and the hover fill.
move(away)
let before = capture()
let baseBright = before.map { brightness($0, x: marginX, y: Double(rs[hoverIdx].center.y)) } ?? 0
move(rs[hoverIdx].center)
check("hover unselected row \(hoverIdx) shows pointingHand", cursorName() == "pointingHand", "cursor = \(cursorName())")
let hovered = capture()
let hoverBright = hovered.map { brightness($0, x: marginX, y: Double(rs[hoverIdx].center.y)) } ?? 0
check("hover unselected row \(hoverIdx) draws the hover fill", hoverBright < baseBright - 0.01,
      String(format: "row margin brightness %.3f -> %.3f (darker = fill)", baseBright, hoverBright))

// 2. Hover the selected row: pointing hand, selection look unchanged.
move(rs[selIdx].center)
check("hover selected row \(selIdx) shows pointingHand", cursorName() == "pointingHand", "cursor = \(cursorName())")
let selHover = capture()
let selBefore = before.map { brightness($0, x: marginX, y: Double(rs[selIdx].center.y)) } ?? 0
let selAfter = selHover.map { brightness($0, x: marginX, y: Double(rs[selIdx].center.y)) } ?? 0
check("hover selected row \(selIdx) keeps its selection look", abs(selAfter - selBefore) < 0.01 && rows()[selIdx].selected,
      String(format: "selection brightness %.3f -> %.3f, still selected = %@", selBefore, selAfter, rows()[selIdx].selected ? "yes" : "no"))

// 3. Move away: arrow returns and the hover fill clears.
move(away)
check("moving away restores arrow", cursorName() == "arrow", "cursor = \(cursorName())")
let left = capture()
let leftBright = left.map { brightness($0, x: marginX, y: Double(rs[hoverIdx].center.y)) } ?? 0
check("moving away clears the hover fill on row \(hoverIdx)", abs(leftBright - baseBright) < 0.01,
      String(format: "row margin brightness %.3f (before hover %.3f)", leftBright, baseBright))

// 4. Left-click an unselected row selects it and changes the active conversation.
let titleBefore = title()
click(rs[clickIdx].center, right: false)
rs = rows()
let titleAfter = title()
check("left-click unselected row \(clickIdx) selects it", rs.indices.contains(clickIdx) && rs[clickIdx].selected && !rs[selIdx].selected,
      "rows now \(describe(rs))")
check("left-click row \(clickIdx) changes the active conversation", titleAfter != titleBefore,
      "window title \"\(titleBefore)\" -> \"\(titleAfter)\"")

// 5. Right-click a row opens the Rename…/Delete… context menu.
let rcIdx = selIdx
click(rs[rcIdx].center, right: true)
let menus = find(window, { role($0) == "AXMenu" })
let items = menus.flatMap { find($0) { role($0) == "AXMenuItem" } }.compactMap { attr($0, kAXTitleAttribute) as? String }
check("right-click row \(rcIdx) opens the context menu", items.contains("Rename…") && items.contains(where: { $0.hasPrefix("Delete") }),
      "menu items: \(items.isEmpty ? "(none)" : items.joined(separator: ", "))")
key(53) // Escape closes the menu without choosing anything.
rs = rows()
check("right-click did not change the selection", rs.indices.contains(clickIdx) && rs[clickIdx].selected, "rows now \(describe(rs))")

// 6. Drag from a row (press, move, release) still reaches the list: selection is unchanged afterwards.
let d = rs[rcIdx].center
move(d)
CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: d, mouseButton: .left)?.post(tap: .cghidEventTap)
for i in 1...8 {
    let q = CGPoint(x: d.x, y: d.y + Double(i) * 6)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: q, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(40000)
}
CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: CGPoint(x: d.x, y: d.y + 48), mouseButton: .left)?.post(tap: .cghidEventTap)
wait(1.2)
key(53)
rs = rows()
check("after a drag the sidebar still responds (a row is selected)", rs.contains(where: { $0.selected }), "rows now \(describe(rs))")

move(away)
print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
exit(failures == 0 ? 0 : 1)
