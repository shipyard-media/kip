import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// What shows of a reply that comes with a page (kip#168): its first lines, with the rest behind
/// More. The page is the result and explains most of itself. A question or a problem from Kip
/// never folds.
public enum ReplyFold {
    /// About two lines in the conversation's column.
    static let lead = 200
    /// Hiding less than about a line isn't worth a tap.
    static let least = 80

    /// The part of a reply to show, or nil when all of it should show.
    public static func shown(of text: String) -> String? {
        let all = blocks(of: text)
        guard let first = all.firstIndex(where: isProse) else { return nil }
        var kept = Array(all[...first])
        var hidden: [String] = []

        // A long first paragraph ends after the sentence that fits.
        if !matters(all[first]), let cut = cut(all[first]) {
            kept[first] = cut.lead
            hidden.append(cut.rest)
        }
        // The list of what counts as a problem is English, so other languages keep more.
        let sure = isEnglish(text) ? first : first + 1
        var keepsList = false
        for (i, block) in all.enumerated().dropFirst(first + 1) {
            let keep = i <= sure || matters(block) || (keepsList && !isProse(block))
            keepsList = keep && matters(block)
            if keep { kept.append(block) } else { hidden.append(block) }
        }
        guard hidden.reduce(0, { $0 + $1.count }) >= least else { return nil }
        return kept.joined(separator: "\n\n")
    }

    /// Paragraphs, lists, headings and code, split at the blank lines between them.
    static func blocks(of text: String) -> [String] {
        var blocks: [String] = []
        var lines: [String] = []
        var inCode = false
        func end() {
            if !lines.isEmpty { blocks.append(lines.joined(separator: "\n")) }
            lines = []
        }
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if bare.hasPrefix("```") { inCode.toggle() }
            if bare.isEmpty, !inCode { end() } else { lines.append(line) }
        }
        end()
        return blocks
    }

    /// Something said in sentences, rather than a list, a heading, a table or code.
    static func isProse(_ block: String) -> Bool {
        let start = block.trimmingCharacters(in: .whitespaces)
        if ["#", "- ", "* ", "+ ", "```", "|", ">", "---"].contains(where: { start.hasPrefix($0) }) { return false }
        return start.range(of: #"^\d+[.)] "#, options: .regularExpression) == nil
    }

    /// Kip asks something, or says what it couldn't do or what you need to do.
    static func matters(_ block: String) -> Bool {
        if block.hasPrefix("```") { return false }
        if block.range(of: #"[?\x{FF1F}\x{061F}](\W|$)"#, options: .regularExpression) != nil { return true }
        return block.range(of: problem, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let problem = #"\bI (could|did|do|have|was|am|wo)(n['\x{2019}]t| not)\b|\bI can(['\x{2019}]t|not)\b|\b(does|did|do|is|was)(n['\x{2019}]t| not) work|\b(unable|failed|error|errors|problem|warning|unfortunately)\b|\byou(['\x{2019}]ll| will)? need to\b|\bbefore you\b"#

    /// A paragraph cut after the last sentence that fits, when what's left is worth folding.
    private static func cut(_ paragraph: String) -> (lead: String, rest: String)? {
        guard paragraph.count > lead + least else { return nil }
        var end: String.Index?
        paragraph.enumerateSubstrings(in: paragraph.startIndex..., options: .bySentences) { _, range, _, stop in
            if end != nil, paragraph.distance(from: paragraph.startIndex, to: range.upperBound) > lead {
                stop = true
                return
            }
            end = range.upperBound
        }
        guard let end, end < paragraph.endIndex else { return nil }
        let lead = paragraph[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = paragraph[end...].trimmingCharacters(in: .whitespacesAndNewlines)
        // Never in the middle of bold, code or a link.
        guard !rest.isEmpty, lead.components(separatedBy: "**").count % 2 == 1,
              lead.filter({ $0 == "`" }).count % 2 == 0,
              lead.filter({ $0 == "[" }).count == lead.filter({ $0 == "]" }).count,
              lead.filter({ $0 == "(" }).count == lead.filter({ $0 == ")" }).count else { return nil }
        return (lead, rest)
    }

    static func isEnglish(_ text: String) -> Bool {
        #if canImport(NaturalLanguage)
        return NLLanguageRecognizer.dominantLanguage(for: String(text.prefix(600))) == .english
        #else
        return true
        #endif
    }
}
