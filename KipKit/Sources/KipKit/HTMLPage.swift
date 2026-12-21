import Foundation

/// Detecting HTML files, reading their `<title>`, and spotting project HTML paths mentioned
/// in replies when the agent didn't call `user.show`.
public enum HTMLContent {
    private static let htmlMIMEs: Set<String> = ["text/html", "application/xhtml+xml"]
    private static let genericMIMEs: Set<String> = ["", "application/octet-stream", "text/plain"]
    private static let htmlExtensions: Set<String> = ["html", "htm", "xhtml"]

    /// True when the MIME type says HTML, or when it's generic/empty and the filename ends
    /// with `.html`, `.htm`, or `.xhtml`.
    public static func isHTML(mime: String, filename: String) -> Bool {
        let mediaType = mediaType(of: mime)
        if htmlMIMEs.contains(mediaType) { return true }
        guard genericMIMEs.contains(mediaType) else { return false }
        let ext = (filename as NSString).pathExtension.lowercased()
        return htmlExtensions.contains(ext)
    }

    /// True when a `Content-Type` header names an HTML MIME type (`text/html`, `application/xhtml+xml`).
    public static func isHTMLMIME(_ mime: String) -> Bool {
        htmlMIMEs.contains(mediaType(of: mime))
    }

    /// True for a type that says nothing about what's inside (`application/octet-stream`,
    /// `text/plain`, none), so the file's name decides.
    static func isGenericMIME(_ mime: String) -> Bool {
        genericMIMEs.contains(mediaType(of: mime))
    }

    static func mediaType(of mime: String) -> String {
        mime.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
    }

    /// Sniffs the first couple kilobytes when a response omits `Content-Type` or sends a generic one.
    public static func looksLikeHTML(_ data: Data) -> Bool {
        guard let text = decodePrefix(data, maxBytes: 2048) else { return false }
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}").union(.whitespacesAndNewlines))
            .lowercased()
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("<!doctype html") || trimmed.hasPrefix("<html") { return true }
        for tag in ["<html", "<head", "<body", "<title"] {
            if let range = trimmed.range(of: tag),
               range.upperBound == trimmed.endIndex
                || trimmed[range.upperBound].isWhitespace
                || trimmed[range.upperBound] == ">" {
                return true
            }
        }
        return false
    }

    /// Extracts and cleans `<title>…</title>` from the first 16 KB of an HTML document.
    public static func extractTitle(from data: Data) -> String? {
        guard var html = decodePrefix(data, maxBytes: 16 * 1024) else { return nil }
        for pattern in [
            #"<!--[\s\S]*?-->"#,
            #"<script\b[^>]*>[\s\S]*?</script>"#,
            #"<style\b[^>]*>[\s\S]*?</style>"#,
        ] {
            html = html.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        guard let regex = try? NSRegularExpression(pattern: #"<title\b[^>]*>([\s\S]*?)</title>"#, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let rawRange = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let decoded = decodeEntities(String(html[rawRange]))
        let collapsed = decoded
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(80))
    }

    private static func decodePrefix(_ data: Data, maxBytes: Int) -> String? {
        let prefix = data.prefix(maxBytes)
        if let utf8 = String(data: prefix, encoding: .utf8) { return utf8 }
        // A multi-byte UTF-8 sequence split at the 16 KB boundary makes strict UTF-8 return nil;
        // trimming up to 3 trailing bytes avoids misreading the whole prefix as Latin-1.
        if data.count > maxBytes {
            for trim in 1...min(3, prefix.count) {
                if let utf8 = String(data: prefix.dropLast(trim), encoding: .utf8) { return utf8 }
            }
        }
        return String(data: prefix, encoding: .isoLatin1)
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named: [String: String] = [
            "amp": "&",
            "lt": "<",
            "gt": ">",
            "quot": "\"",
            "apos": "'",
            "nbsp": " ",
        ]
        var result = ""
        result.reserveCapacity(text.count)
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "&", let semi = text[index...].firstIndex(of: ";") {
                let entityStart = text.index(after: index)
                let body = text[entityStart..<semi]
                if !body.isEmpty, body.count <= 12, !body.contains("&"), !body.contains(where: \.isWhitespace) {
                    if let replacement = resolveEntity(body, named: named) {
                        result.append(replacement)
                        index = text.index(after: semi)
                        continue
                    }
                }
            }
            result.append(text[index])
            index = text.index(after: index)
        }
        return result
    }

    private static func resolveEntity(_ body: Substring, named: [String: String]) -> String? {
        if let direct = named[body.lowercased()] { return direct }
        guard body.hasPrefix("#") else { return nil }
        let rest = body.dropFirst()
        let code: UInt32?
        if rest.hasPrefix("x") || rest.hasPrefix("X") {
            code = UInt32(rest.dropFirst(), radix: 16)
        } else {
            code = UInt32(rest, radix: 10)
        }
        guard let code, code > 0, let scalar = UnicodeScalar(code) else { return nil }
        return String(scalar)
    }
}

/// A relative `.html`/`.htm`/`.xhtml` file path mentioned in an assistant reply, when the agent
/// wrote a page in the project without calling `user.show`.
public struct HTMLPathRef: Identifiable, Hashable, Sendable {
    public var path: String
    public var id: String { path }

    public init(path: String) {
        self.path = path
    }

    /// Relative HTML file paths mentioned in `text`, in order, deduplicated, at most 3.
    /// Skips fenced code blocks, URLs with schemes, absolute paths other than `/work/`,
    /// `.`/`..` components, and hidden dot-segments like `.kip/x.html`.
    public static func find(in text: String) -> [HTMLPathRef] {
        let prose = stripFencedCodeBlocks(from: text)
        // Match markdown links, inline backticks, or bare tokens in one pass so URLs and links
        // aren't re-scanned as bare paths.
        let pattern = #"\[[^\]\n]*\]\(([^)\n]+)\)|`([^`\n]+)`|([a-zA-Z][a-zA-Z0-9+.-]*:[^\s<>"'`()\[\]]+|[^\s<>"'`()\[\]{}]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        var found: [HTMLPathRef] = []
        var seen: Set<String> = []
        let fullRange = NSRange(prose.startIndex..., in: prose)

        for match in regex.matches(in: prose, range: fullRange) {
            let candidate: String?
            if let r = Range(match.range(at: 1), in: prose) {
                candidate = markdownDestination(String(prose[r]))
            } else if let r = Range(match.range(at: 2), in: prose) {
                candidate = String(prose[r])
            } else if let r = Range(match.range(at: 3), in: prose) {
                candidate = trimTrailingPunctuation(String(prose[r]))
            } else {
                candidate = nil
            }
            guard let candidate, let normalized = normalize(candidate) else { continue }
            if seen.insert(normalized).inserted {
                found.append(HTMLPathRef(path: normalized))
                if found.count == 3 { break }
            }
        }
        return found
    }

    static func stripPrefixes(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("/work/") {
            s = String(s.dropFirst("/work/".count))
        }
        if s.hasPrefix("./") {
            s = String(s.dropFirst(2))
        }
        return s
    }

    static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*:"#, options: .regularExpression) != nil {
            return nil
        }
        if s.hasPrefix("/work/") {
            s = String(s.dropFirst("/work/".count))
        } else if s.hasPrefix("/") {
            return nil
        }
        if s.hasPrefix("./") {
            s = String(s.dropFirst(2))
        }
        guard !s.isEmpty else { return nil }
        let lower = s.lowercased()
        guard lower.hasSuffix(".html") || lower.hasSuffix(".htm") || lower.hasSuffix(".xhtml") else {
            return nil
        }
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty,
              parts.allSatisfy({ part in
                  !part.isEmpty && part != "." && part != ".." && !part.hasPrefix(".")
                      && !part.contains("\\") && !part.contains("\0")
              }) else {
            return nil
        }
        let normalized = parts.joined(separator: "/")
        guard AgentClient.filePath(normalized) != nil else { return nil }
        return normalized
    }

    private static func markdownDestination(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), let end = trimmed.dropFirst().firstIndex(of: ">") {
            return String(trimmed[trimmed.index(after: trimmed.startIndex)..<end])
        }
        return String(trimmed.prefix { !$0.isWhitespace })
    }

    private static func trimTrailingPunctuation(_ raw: String) -> String {
        var s = raw
        while let last = s.last, ".,;:!?".contains(last) {
            s.removeLast()
        }
        return s
    }

    private static func stripFencedCodeBlocks(from text: String) -> String {
        var kept: [String] = []
        var fenceChar: Character?
        var fenceCount = 0

        // Swift treats "\r\n" as one Character, so split on any newline.
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let current = fenceChar {
                let run = trimmed.prefix { $0 == current }
                let after = trimmed.dropFirst(run.count).trimmingCharacters(in: .whitespacesAndNewlines)
                if run.count >= fenceCount && after.isEmpty {
                    fenceChar = nil
                    fenceCount = 0
                }
                continue
            }
            if trimmed.hasPrefix("```") {
                let run = trimmed.prefix { $0 == "`" }
                let info = trimmed.dropFirst(run.count)
                // Inline ```foo``` on one line isn't a fenced block.
                if !info.contains("`") {
                    fenceChar = "`"
                    fenceCount = run.count
                    continue
                }
            } else if trimmed.hasPrefix("~~~") {
                let run = trimmed.prefix { $0 == "~" }
                fenceChar = "~"
                fenceCount = run.count
                continue
            }
            kept.append(String(line))
        }
        return kept.joined(separator: "\n")
    }
}

/// Decides what Kip's web viewer does with every navigation request: project pages stay inside,
/// external websites open in your browser only when you tap a link, and scripted redirects stop.
public enum PreviewNavigation {
    public enum Decision: Hashable, Sendable {
        case allow
        case cancel
        case openExternally
    }

    public static func decide(url: URL?, isLinkActivated: Bool, isMainFrame: Bool, isNewWindow: Bool) -> Decision {
        guard let url, let scheme = url.scheme?.lowercased() else { return .cancel }
        if scheme == PreviewURL.scheme || scheme == "about" || scheme == "data" || scheme == "blob" {
            return .allow
        }
        if !isMainFrame && !isNewWindow {
            return (scheme == "https" || scheme == "http") ? .allow : .cancel
        }
        if scheme == "https" || scheme == "http" || scheme == "mailto" {
            return isLinkActivated ? .openExternally : .cancel
        }
        return .cancel
    }

    /// Whether a `shouldPerformDownload` navigation is allowed to proceed to `WKDownload`.
    public static func canDownload(url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        switch scheme {
        case "blob", "data", PreviewURL.scheme:
            return true
        case "http", "https":
            return !isLocalOrPrivateNetwork(url)
        default:
            return false
        }
    }

    static func isLocalOrPrivateNetwork(_ url: URL) -> Bool {
        if PrivateNetworkAddress.contains(url) || PrivateNetworkAddress.isLoopback(url) {
            return true
        }
        guard let rawHost = url.host()?.lowercased(), !rawHost.isEmpty else { return true }
        var host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        while host.hasSuffix(".") {
            host.removeLast()
        }
        if host.isEmpty || host.contains(":") || !host.contains(".") { return true }
        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".ts.net")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".lan")
            || host.hasSuffix(".home.arpa") {
            return true
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4,
           let a = UInt8(parts[0]), let b = UInt8(parts[1]),
           UInt8(parts[2]) != nil, UInt8(parts[3]) != nil {
            if a == 0 || a == 10 || a == 127 { return true }
            if a == 169 && b == 254 { return true }
            if a == 172 && (16...31).contains(b) { return true }
            if a == 192 && b == 168 { return true }
            if a == 100 && (64...127).contains(b) { return true }
        }
        return false
    }
}

/// Decides which HTML paths mentioned in an assistant reply get a fallback preview card.
///
/// A card is only attached for a page the same run actually wrote: a successful (or still
/// unresolved) write/edit step whose target names the file, or a shell command whose visible
/// text writes it (`> page.html`, `>> page.html`, `tee page.html`, `--output page.html`). A filename
/// that merely shows up in prose — listing a folder, explaining what's there, declining to
/// touch it — gets no card. Pages the agent showed with `user.show` / `user.send_file` arrive
/// as previews or HTML attachments and render on their own, so they're never duplicated here.
///
/// Steps only carry a short target (planloopd reduces a file path to its basename), so a write
/// matches a mention by basename; a target that includes directories has to agree with the
/// mention's path too. Other commands (`ls`, `cat`, `cp`, `open`, scripts, builds) don't count
/// even when they name the file: their target can't tell reading from writing, and pages that
/// coding workflows and CLI agents create already arrive as real preview events.
public enum HTMLFallback {
    public static func paths(
        in run: String?,
        candidates: [HTMLPathRef],
        existingPreviews: [AgentPreview],
        messages: [ChatMessage],
        work: [WorkStep]
    ) -> [String] {
        paths(in: run, candidates: candidates, existingPreviews: existingPreviews, messages: messages, work: work, beforeMessageID: nil)
    }

    /// `work` may hold every step in the conversation; only the message's own run counts.
    public static func paths(
        for message: ChatMessage,
        existingPreviews: [AgentPreview],
        messages: [ChatMessage],
        work: [WorkStep]
    ) -> [String] {
        guard message.run != nil else { return [] }
        let candidates = HTMLPathRef.find(in: message.text)
        guard !candidates.isEmpty else { return [] }
        return paths(
            in: message.run,
            candidates: candidates,
            existingPreviews: existingPreviews,
            messages: messages,
            work: work,
            beforeMessageID: message.id
        )
    }

    static func paths(
        in run: String?,
        candidates: [HTMLPathRef],
        existingPreviews: [AgentPreview],
        messages: [ChatMessage],
        work: [WorkStep],
        beforeMessageID: String?
    ) -> [String] {
        // Without a run there's no telling which steps belong to this reply.
        guard let run else { return [] }
        let writes = work.filter { $0.run == run && $0.ok != false }
        guard !writes.isEmpty else { return [] }
        var covered: Set<String> = []
        for preview in existingPreviews where preview.run == run {
            covered.insert(HTMLPathRef.stripPrefixes(preview.path))
        }
        for message in messages where message.run == run {
            for attachment in message.attachments where attachment.isHTMLPage {
                if let path = attachment.projectPreviewPath {
                    covered.insert(HTMLPathRef.stripPrefixes(path))
                }
            }
        }
        if let beforeMessageID {
            for message in messages {
                if message.id == beforeMessageID { break }
                guard message.run == run, message.role == .assistant, message.status == .sent else { continue }
                for ref in HTMLPathRef.find(in: message.text) {
                    covered.insert(HTMLPathRef.stripPrefixes(ref.path))
                }
            }
        }
        var result: [String] = []
        var seen: Set<String> = []
        for candidate in candidates {
            let path = HTMLPathRef.stripPrefixes(candidate.path)
            guard !path.isEmpty, !covered.contains(path), seen.insert(path).inserted else { continue }
            guard writes.contains(where: { wrote(path, in: $0) }) else { continue }
            result.append(path)
        }
        return result
    }

    /// Whether `step` (already known to be in the right run and not failed) wrote `path`.
    static func wrote(_ path: String, in step: WorkStep) -> Bool {
        guard let target = step.target, !target.isEmpty else { return false }
        switch step.kind {
        case .editFile:
            return matches(target: target, path: path)
        case .command:
            return commandOutputs(in: target).contains { matches(target: $0, path: path) }
        default:
            return false
        }
    }

    /// Whether a step target (usually a basename, maybe cut short with "…") names `path`.
    /// Case-insensitive, like the Mac's file system.
    static func matches(target raw: String, path: String) -> Bool {
        var target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let truncated = target.hasSuffix("\u{2026}")
        if truncated { target.removeLast() }
        target = HTMLPathRef.stripPrefixes(target)
        while target.hasSuffix("/") { target.removeLast() }
        guard !target.isEmpty else { return false }
        target = target.lowercased()
        let candidate = HTMLPathRef.stripPrefixes(path).lowercased()
        let candidateName = candidate.split(separator: "/").last.map(String.init) ?? candidate
        if target.contains("/") {
            if truncated { return candidate.hasPrefix(target) }
            return candidate == target || target.hasSuffix("/" + candidate) || candidate.hasSuffix("/" + target)
        }
        if truncated { return candidateName.hasPrefix(target) }
        return candidateName == target
    }

    /// Files a shell command's visible text writes to: redirections (`>`, `>>`, `>|`), `tee`,
    /// and `--output`. Anything else a command mentions is treated as only read (`-o` is left
    /// out on purpose: `ls -o page.html` lists a file).
    static func commandOutputs(in command: String) -> [String] {
        var text = command
        if text.hasSuffix("\u{2026}") { text.removeLast() }
        let pattern = #"(?:\d?>>?|>\||(?:^|[\s;&|(])tee(?:\s+-{1,2}[A-Za-z-]+)*|(?:^|\s)--output(?:=|\s+))\s*["']?([^\s"'<>|;&()]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }
}
