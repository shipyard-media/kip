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
        // `KIP_DEMO_WINDOW_SIZE=WIDTHxHEIGHT`: the window's size, to see a narrow or wide layout.
        if let size = environment["KIP_DEMO_WINDOW_SIZE"]?.split(separator: "x").compactMap({ Double($0) }),
           size.count == 2 {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                let windows = NSApp.orderedWindows.filter { !($0 is NSPanel) && $0.contentView != nil }
                windows.first?.setContentSize(NSSize(width: size[0], height: size[1]))
            }
        }
        guard environment["KIP_SNAPSHOT"] == "1" else { return }
        Task { @MainActor in
            // Let the window lay out and the demo agent fill in.
            try? await Task.sleep(for: .seconds(4))
            write(capture(includingPopover: ["profile", "modelPicker", "modelPickerSearch", "subscriptionSignIn", "addConnector"].contains(environment["KIP_DEMO_SCREEN"] ?? "")))
            NSApp.terminate(nil)
        }
    }

    private static func capture(includingPopover: Bool) -> Data? {
        let windows = NSApp.orderedWindows.filter { !($0 is NSPanel) && $0.contentView != nil }
        guard let window = windows.first(where: \.isVisible) ?? windows.first,
              let content = window.contentView
        else { return nil }
        if let image = windowServerImage(of: window, includingPopover: includingPopover) {
            return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        }
        // Drawing the views ourselves misses what the window server composites: translucent
        // sidebars and selections come out black. Only a fallback.
        // The frame view holds the title bar and toolbar as well as the content.
        let view = content.superview ?? content
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// The window as the window server shows it, materials and all. An app may capture its own
    /// windows this way without the screen recording permission. The function is deprecated in
    /// favor of ScreenCaptureKit, which does need that permission, so it's looked up at run time
    /// rather than linked (no deprecation warning, and nil if a future macOS drops it).
    private static func windowServerImage(of window: NSWindow, includingPopover: Bool) -> CGImage? {
        typealias CreateImage = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else {
            return nil
        }
        let create = unsafeBitCast(symbol, to: CreateImage.self)
        // AppKit presents a popover in its own window. Composite the app's visible windows
        // in front-to-back order so the profile screenshot includes it.
        let children = (window.childWindows ?? []).filter(\.isVisible)
        let layers = includingPopover ? children + [window] : [window]
        // Core Graphics expects raw window IDs in this CFArray (no object callbacks).
        let ids = CFArrayCreateMutable(nil, 0, nil)!
        for layer in layers { CFArrayAppendValue(ids, UnsafeRawPointer(bitPattern: layer.windowNumber)) }
        let options: UInt32 = (1 << 0) | (1 << 3)   // boundsIgnoreFraming | bestResolution
        guard let image = create(.null, ids, options)?.takeRetainedValue(), image.width > 1, image.height > 1
        else { return nil }
        return image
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
