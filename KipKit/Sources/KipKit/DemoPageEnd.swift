import Foundation

/// `KIP_DEMO_PAGE=long`, `bar` or `inside`: the page in "Green title for my page" is one whose end
/// is easy to lose behind something Kip draws, to see that all of it can be reached (kip#189).
enum DemoPageEnd: String, CaseIterable {
    /// Taller than the screen.
    case long
    /// With a bar of its own that stays along the bottom.
    case bar
    /// Exactly as tall as the screen, and scrolls inside itself.
    case inside

    static let lastLine = "The last line of the page."

    static var chosen: DemoPageEnd? {
        ProcessInfo.processInfo.environment["KIP_DEMO_PAGE"].flatMap(DemoPageEnd.init(rawValue:))
    }

    var html: String {
        let rows = (1...60).map { "<p>Row \($0)</p>" }.joined()
        let last = "<p>\(Self.lastLine)</p>"
        let style: String
        let body: String
        switch self {
        case .long:
            style = "body{margin:24px}"
            body = rows + last
        case .bar:
            style = "body{margin:24px 24px 80px}footer{position:fixed;left:0;right:0;bottom:0;padding:0 24px;background:Canvas;border-top:1px solid GrayText}"
            body = rows + "<footer>\(last)</footer>"
        case .inside:
            style = "body{margin:0}main{height:100vh;overflow:auto;box-sizing:border-box;padding:0 24px}"
            body = "<main>\(rows)\(last)</main>"
        }
        return """
            <!doctype html><html lang="en"><meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1"><title>Prices</title>
            <style>:root{color-scheme:light dark;font:18px system-ui}\(style)</style>\(body)</html>
            """
    }
}
