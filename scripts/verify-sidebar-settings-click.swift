import AppKit
import ApplicationServices

// Reproducible live check for the Mac sidebar (#107): drives a Debug build of Kip in demo mode
// with real mouse events and checks through the accessibility tree that clicking a conversation
// row or empty space in the left sidebar does not open the profile ("Settings") menu, while
// clicking the profile bar at the bottom of the sidebar does, and Settings in that menu opens
// the Settings window. It needs the Mac screen, so it is run by hand, not in CI:
//   swiftc -O scripts/verify-sidebar-settings-click.swift -o /tmp/verify-sidebar-settings-click
//   /tmp/verify-sidebar-settings-click /path/to/Kip.app
// It prints one PASS/FAIL line per check and exits non-zero if any check fails.

let args = CommandLine.arguments
guard args.count > 1 else { print("usage: verify-sidebar-settings-click <Kip.app>"); exit(2) }
let appPath = args[1]
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String) {
    print("\(ok ? "PASS" : "FAIL")  \(name): \(detail)")
    if !ok { failures += 1 }
}
func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

func click(_ p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(150000)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(80000)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    wait(1.2)
}
func key(_ code: CGKeyCode) {
    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
    wait(0.8)
}

// Accessibility.
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; AXUIElementCopyAttributeValue(e, a as CFString, &v); return v }
func children(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func find(_ e: AXUIElement, _ pred: (AXUIElement) -> Bool, depth: Int = 0) -> [AXUIElement] {
    var out = pred(e) ? [e] : []
    if depth < 20 { for c in children(e) { out += find(c, pred, depth: depth + 1) } }
    return out
}
func role(_ e: AXUIElement) -> String { attr(e, kAXRoleAttribute) as? String ?? "" }
func text(_ e: AXUIElement, _ a: String) -> String { attr(e, a) as? String ?? "" }
func point(_ e: AXUIElement, _ a: String) -> CGPoint { var p = CGPoint.zero; if let v = attr(e, a) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }; return p }
func size(_ e: AXUIElement) -> CGSize { var s = CGSize.zero; if let v = attr(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }; return s }
func rect(_ e: AXUIElement) -> CGRect { CGRect(origin: point(e, kAXPositionAttribute), size: size(e)) }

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
func windows() -> [AXUIElement] { (attr(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? [] }
var window: AXUIElement?
for _ in 0..<40 {
    wait(0.5)
    if let w = windows().first(where: { size($0).width > 400 }) { window = w; break }
}
guard let window else { print("FAIL  Kip window did not appear"); exit(1) }
func raise() {
    AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    NSRunningApplication(processIdentifier: app.processIdentifier)?.activate()
}
raise()
wait(2.0)
let win = rect(window)
print("Kip Debug (demo) pid \(app.processIdentifier), window \(win)")

struct Row { let rect: CGRect; let selected: Bool; var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) } }
func rows() -> [Row] {
    guard let list = find(window, { role($0) == "AXOutline" }).first else { return [] }
    var seen = Set<Double>()
    var out: [Row] = []
    for r in find(list, { role($0) == "AXRow" }) {
        let rc = rect(r)
        if rc.height < 20 || seen.contains(Double(rc.minY)) { continue }
        seen.insert(Double(rc.minY))
        out.append(Row(rect: rc, selected: (attr(r, kAXSelectedAttribute) as? Bool) ?? false))
    }
    return out.sorted { $0.rect.minY < $1.rect.minY }
}
func describe(_ rs: [Row]) -> String { rs.enumerated().map { "\($0.offset)\($0.element.selected ? "*" : "")" }.joined(separator: " ") }

/// The profile bar: the button at the bottom of the sidebar whose hint mentions Settings.
func profileBar() -> AXUIElement? {
    find(window) { e in
        role(e) == "AXButton" && text(e, kAXHelpAttribute).contains("Settings")
    }.max { rect($0).minY < rect($1).minY }
}
/// The profile menu is open when its "Models & Connections" entry is in the tree (the main
/// window, or the popover as its own window).
func menuOpen() -> Bool {
    let all = [window] + windows()
    return all.contains { w in
        !find(w) { e in
            let t = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].map { text(e, $0) }.joined(separator: " ")
            return t.contains("Models & Connections")
        }.isEmpty
    }
}
func settingsWindows() -> [String] {
    windows().filter { size($0).width <= 700 && size($0).height < win.height - 50 && rect($0) != win }
        .map { text($0, kAXTitleAttribute) }
}
func closeMenuIfOpen() { if menuOpen() { key(53) } }

var rs = rows()
print("sidebar rows (index, * = selected): \(describe(rs))")
guard rs.count >= 3 else { print("FAIL  expected at least 3 sidebar rows, found \(rs.count)"); exit(1) }
guard let bar = profileBar() else { print("FAIL  profile bar not found"); exit(1) }
let barRect = rect(bar)
print("profile bar \(barRect)")
check("profile menu starts closed", !menuOpen(), "menu open = \(menuOpen())")

// 1. Click an unselected conversation row: it selects, and the menu stays closed.
guard let target = rs.indices.first(where: { !rs[$0].selected && rs[$0].rect.minY > rs[0].rect.minY }) else { print("FAIL  no unselected row"); exit(1) }
raise()
click(rs[target].center)
rs = rows()
check("click conversation row \(target) selects it", rs.indices.contains(target) && rs[target].selected, "rows now \(describe(rs))")
check("click conversation row \(target) does not open the Settings menu", !menuOpen(), "menu open = \(menuOpen())")
closeMenuIfOpen()

// 2. Click empty space in the sidebar, below the last row and above the profile bar.
rs = rows()
let lastBottom = rs.last!.rect.maxY
let emptyY = (lastBottom + barRect.minY) / 2
guard barRect.minY - lastBottom > 40 else { print("FAIL  no empty sidebar space (last row bottom \(lastBottom), bar top \(barRect.minY))"); exit(1) }
let empty = CGPoint(x: rs.last!.rect.midX, y: emptyY)
let selectedBefore = describe(rs)
raise()
click(empty)
rs = rows()
check("click empty sidebar space does not open the Settings menu", !menuOpen(), "clicked (\(Int(empty.x)), \(Int(empty.y))); menu open = \(menuOpen())")
check("click empty sidebar space keeps the selection", describe(rs) == selectedBefore, "rows \(selectedBefore) -> \(describe(rs))")
closeMenuIfOpen()

// 3. Click empty space higher up, in the sidebar's left margin beside the rows, and near the top.
let high = CGPoint(x: win.minX + 150, y: win.minY + 60)
raise()
click(high)
check("click sidebar toolbar area does not open the Settings menu", !menuOpen(), "clicked (\(Int(high.x)), \(Int(high.y))); menu open = \(menuOpen())")
closeMenuIfOpen()

// 4. Click the profile bar: the menu opens.
raise()
click(CGPoint(x: barRect.midX, y: barRect.midY))
check("click the profile bar opens the Settings menu", menuOpen(), "menu open = \(menuOpen())")

// 5. Settings in that menu opens the Settings window.
if menuOpen() {
    let entries = ([window] + windows()).flatMap { w in
        find(w) { e in
            role(e) == "AXButton" && [kAXTitleAttribute, kAXDescriptionAttribute].map { text(e, $0) }.contains("Settings")
        }
    }
    if let s = entries.first {
        let rc = rect(s)
        click(CGPoint(x: rc.midX, y: rc.midY))
        wait(1.0)
        let titles = windows().map { text($0, kAXTitleAttribute) }
        check("Settings in the menu opens the Settings window", windows().count >= 2, "windows: \(titles)")
    } else {
        check("Settings entry found in the menu", false, "no Settings button")
    }
}

print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
exit(failures == 0 ? 0 : 1)
