import Foundation

/// Takes sign-in codes and sign-in links out of a message before it leaves the reader, so a
/// model never sees them. It goes by how services word these messages. It can miss one that's
/// worded in an unusual way.
///
/// A code someone you know sends you, like "the gate code is 4821", stays: that's something you
/// may well ask Kip for.
public enum CodeHider {
    public static let hiddenCode = "[code hidden]"
    public static let hiddenLink = "[sign-in link hidden]"

    // The patterns. scripts/test-messages.py reads them from here and tries them out too, so
    // keep each a single raw string that both ICU and Python understand.

    /// Words only a service's sign-in message uses.
    static let certain = #"verification (?:code|pin|number)|one[- ]?time (?:code|pass\w*|pin)|\botp\b|\b2fa\b|two[- ]?(?:factor|step)|authentication code|(?:sign|log)[- ]?in code|(?:verify|confirm) (?:your|it['’]s you)|code to (?:verify|sign in|log in)|bestätigungscode|einmal(?:code|passwort|kennwort)|código de (?:verifica\w+|seguridad|segurança)|code de (?:vérification|sécurité)|codice di (?:verifica|sicurezza)|verificatiecode|verifieringskod|doğrulama kodu|код подтверждения|验证码|驗證碼|認証コード|確認コード|認証番号|인증 ?번호|인증 ?코드"#
    /// Words that could be a sign-in code or a gate code.
    static let maybe = #"\bcode\b|\bpin\b|\bpasscode\b|\bcódigo\b|\bcodice\b|\bkode\b|\bkod\b|\bkod[iu]\b|\bкод\b"#
    /// What a service adds to a code, and a friend doesn't.
    static let warning = #"(?:do not|don['’]t|never) (?:share|give|forward|tell)|(?:won['’]t|will never|will not) (?:call|ask|contact)|expires? in|valid for|no lo compartas|nicht weitergeben|ne (?:le |la )?(?:partagez|communiquez)"#
    /// The last line that lets a phone fill in a code by itself: `@example.com #123456`.
    static let autofill = #"(?m)^@[a-z0-9.-]+ #\S+"#
    /// Four to eight digits, maybe with a space or a hyphen in them or a letter in front
    /// (`G-123456`), that aren't part of a price, a date, a time or a longer number.
    static let digits = #"(?<![\d$€£¥])(?<!\d[ .,:/-])(?:\b[A-Z]{1,2}-)?\d(?:[ -]?\d){3,7}(?!\d|[ .,:/-]\d)"#
    /// Letters and digits mixed, in capitals: `X7K2P9`.
    static let mixed = #"\b(?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{5,8}\b"#
    /// What a message with a way in to an account says around its link.
    static let linkCue = #"password reset|reset (?:your |the )?password|magic link|(?:sign|log)[- ]?in link|link to (?:sign|log) in|(?:sign|log) in (?:here|now|with this|using)|(?:verify|confirm|recover|unlock) (?:your|it['’]s you)"#
    static let link = #"(?:https?://|www\.)\S+|\b[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}/\S+"#

    /// The text without codes and sign-in links, and whether there were any. `sender` is the
    /// number or address it came from; nil for your own.
    public static func hide(in text: String, sender: String?) -> (text: String, hid: Bool) {
        let fromService = sender.map(isService) ?? false
        var out = text
        let fills = matches(autofill, text)
        if matches(certain, text) || fills || (matches(maybe, text) && (fromService || matches(warning, text))) {
            if fills { out = replace(autofill, in: out, with: hiddenCode) }
            let plain = replace(digits, in: out, with: hiddenCode)
            // Without digits alone, it may be one with letters. Only when there's no doubt: a
            // flight's booking code looks the same.
            out = plain == out && (matches(certain, text) || fills) ? replace(mixed, in: out, with: hiddenCode, ignoringCase: false) : plain
        }
        if matches(linkCue, text) {
            out = replace(link, in: out, with: hiddenLink)
        }
        return (out, out != text)
    }

    /// A short number or a name in place of a number: a company, not someone you know.
    static func isService(_ sender: String) -> Bool {
        if sender.contains("@") { return false }
        return sender.filter { $0.isASCII && $0.isNumber }.count <= 6
    }

    private static func regex(_ pattern: String, ignoringCase: Bool = true) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: ignoringCase ? [.caseInsensitive] : [])
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        // A pattern that doesn't compile hides rather than shows. The tests check that all do.
        guard let r = regex(pattern) else { return true }
        return r.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func replace(_ pattern: String, in text: String, with new: String, ignoringCase: Bool = true) -> String {
        guard let r = regex(pattern, ignoringCase: ignoringCase) else { return new }
        return r.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                          withTemplate: NSRegularExpression.escapedTemplate(for: new))
    }
}
