#if os(macOS)
import AppKit

/// For screenshots in demo mode only. CI can't record other apps' windows from the shell, so with
/// `KIP_DEMO=1` and `KIP_SNAPSHOT=1` the Mac app draws its own window to a PNG, writes it to
/// standard output as base64 between two marker lines, and quits. `KIP_DEMO_APPEARANCE` set to
/// `light` or `dark` picks the app's appearance without touching the machine's.
@MainActor
enum WindowSnapshot {
    private static var started = false

    static func runIfAsked(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard environment["KIP_DEMO"] == "1", !started else { return }
        started = true
        switch environment["KIP_DEMO_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        guard environment["KIP_SNAPSHOT"] == "1" else { return }
        Task { @MainActor in
            // Let the window lay out and the demo agent fill in.
            try? await Task.sleep(for: .seconds(4))
            write(capture())
            NSApp.terminate(nil)
        }
    }

    private static func capture() -> Data? {
        let windows = NSApp.windows.filter { !($0 is NSPanel) && $0.contentView != nil }
        guard let window = windows.first(where: \.isVisible) ?? windows.first,
              let content = window.contentView
        else { return nil }
        // The frame view holds the title bar and toolbar as well as the content.
        let view = content.superview ?? content
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    private static func write(_ png: Data?) {
        let out = FileHandle.standardOutput
        guard let png else {
            out.write(Data("KIP_SNAPSHOT_FAILED\n".utf8))
            return
        }
        var text = "KIP_SNAPSHOT_BEGIN\n"
        text += png.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
        text += "\nKIP_SNAPSHOT_END\n"
        out.write(Data(text.utf8))
    }
}
#endif
