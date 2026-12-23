import CryptoKit
import Foundation

/// Finds what's new in a page after Kip changed it, and outlines it for a moment (kip#163). Kip
/// compares the page before and after in its own web view, so the agent has nothing to say about
/// it. Both scripts run apart from the page's own ones, which can't see them.
public enum PageChanges {
    /// How long the outline stays, in milliseconds.
    static let shownFor = 2000
    /// Above this many changed parts, the whole is what changed.
    static let mostParts = 12

    /// A fingerprint for each thing in the page: its own words, how it looks and where its picture
    /// comes from. Not its size or place, which move when something else changes.
    static let fingerprints = """
    const looks = ['color', 'background-color', 'background-image', 'font-size', 'font-weight', 'font-style',
      'font-family', 'text-align', 'text-decoration-line', 'border-top-width', 'border-top-color', 'border-top-style',
      'border-top-left-radius', 'padding-top', 'padding-left', 'margin-top', 'margin-left', 'box-shadow', 'opacity',
      'display', 'flex-direction', 'max-width'];
    const sized = new Set(['IMG', 'CANVAS', 'SVG', 'VIDEO', 'BUTTON', 'INPUT', 'SELECT', 'HR']);
    const skipped = new Set(['SCRIPT', 'STYLE', 'LINK', 'META', 'TITLE', 'NOSCRIPT', 'TEMPLATE', 'BR']);
    const print = (element) => {
      const style = getComputedStyle(element);
      let words = '';
      for (const node of element.childNodes) if (node.nodeType === 3) words += node.data.trim() + ' ';
      const parts = [element.tagName, words.trim(), element.getAttribute('src'), element.getAttribute('placeholder')];
      for (const look of looks) parts.push(style.getPropertyValue(look));
      if (sized.has(element.tagName.toUpperCase())) parts.push(style.width, style.height);
      const text = parts.join('\\u0001');
      let hash = 5381;
      for (let i = 0; i < text.length; i++) hash = ((hash * 33) ^ text.charCodeAt(i)) >>> 0;
      return hash + ':' + text.length;
    };
    const everything = () => {
      const found = [];
      const walk = (element) => {
        if (found.length >= 4000 || skipped.has(element.tagName.toUpperCase())) return;
        found.push(element);
        for (const child of element.children) walk(child);
      };
      if (document.body) walk(document.body);
      return found;
    };
    """

    /// Run before the page loads again: how it looks, and how far it's scrolled.
    public static let before = fingerprints + """
    return { prints: everything().map(print), x: window.scrollX, y: window.scrollY };
    """

    /// Run once it has loaded again, with what `before` gave: puts the scroll back, outlines
    /// what's new and gives a few words for it. The outline doesn't take taps and leaves nothing
    /// behind in the page.
    public static let after = fingerprints + """
    window.scrollTo(x, y);
    const left = new Map();
    for (const one of prints) left.set(one, (left.get(one) || 0) + 1);
    let changed = [];
    for (const element of everything()) {
      const one = print(element);
      const count = left.get(one) || 0;
      if (count > 0) left.set(one, count - 1); else changed.push(element);
    }
    const all = new Set(changed);
    changed = changed.filter((element) => {
      for (let up = element.parentElement; up; up = up.parentElement) if (all.has(up)) return false;
      const box = element.getBoundingClientRect();
      return box.width > 0 && box.height > 0;
    });
    if (changed.length === 0) return { count: 0, words: '' };
    const said = changed.map((element) => element === document.body ? '' : (element.innerText || element.getAttribute('alt') || '').trim()).find((text) => text) || '';
    const words = said.replace(/\\s+/g, ' ').slice(0, 60);
    const shown = changed.length > most ? [document.body] : changed;
    const layer = document.createElement('div');
    layer.setAttribute('aria-hidden', 'true');
    layer.style.cssText = 'all: initial; position: absolute; left: 0; top: 0; width: 0; height: 0; pointer-events: none; z-index: 2147483647;';
    document.documentElement.appendChild(layer);
    const origin = layer.getBoundingClientRect();
    for (const element of shown) {
      const box = element.getBoundingClientRect();
      const line = document.createElement('div');
      line.style.cssText = 'all: initial; position: absolute; box-sizing: border-box; pointer-events: none; border: 2.5px solid '
        + color + '; border-radius: 8px;';
      line.style.left = (box.left - origin.left - 5) + 'px';
      line.style.top = (box.top - origin.top - 5) + 'px';
      line.style.width = (box.width + 10) + 'px';
      line.style.height = (box.height + 10) + 'px';
      layer.appendChild(line);
    }
    if (!still && layer.animate) {
      layer.animate([{ opacity: 0 }, { opacity: 1, offset: 0.12 }, { opacity: 0.45, offset: 0.4 }, { opacity: 1, offset: 0.65 }, { opacity: 0 }],
        { duration: time, easing: 'ease-in-out' });
    }
    setTimeout(() => layer.remove(), time);
    return { count: changed.length, words };
    """

    /// What `after` needs. `seen` is what `before` gave.
    public static func arguments(seen: [String: Any], still: Bool, color: String) -> [String: Any] {
        ["prints": seen["prints"] as? [String] ?? [], "x": seen["x"] as? Double ?? 0, "y": seen["y"] as? Double ?? 0,
         "still": still, "color": color, "time": shownFor, "most": mostParts]
    }

    /// What VoiceOver says.
    public static func spoken(_ result: [String: Any]?) -> String {
        guard let words = result?["words"] as? String, !words.isEmpty else { return String(localized: "Page updated") }
        return String(localized: "Page updated. Changed: \(words)")
    }
}

/// The files a page was made of when it loaded, to tell whether Kip has changed any since. A page
/// that hasn't changed isn't loaded again, so a game or a form in it goes on.
public struct ServedFiles: Sendable {
    /// Checking more than this would cost more than loading the page.
    static let most = 40

    private var sums: [String: SHA256.Digest] = [:]

    public init() {}

    /// The paths to look at again.
    public var paths: [String] { sums.keys.sorted() }

    public mutating func add(_ path: String, _ data: Data) {
        guard sums[path] != nil || sums.count < Self.most else { return }
        sums[path] = SHA256.hash(data: data)
    }

    public mutating func forget() { sums = [:] }

    /// `data` is the file now. nil: it's gone.
    public func isChanged(_ path: String, _ data: Data?) -> Bool {
        guard let sum = sums[path] else { return false }
        return data.map { SHA256.hash(data: $0) != sum } ?? true
    }
}
