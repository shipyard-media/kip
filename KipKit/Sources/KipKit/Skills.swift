import Foundation

/// Something Kip knows how to do well, like splitting a check. Kip comes with a few, and keeps
/// the ones you ask it to save. It picks one by itself when what you ask fits.
public struct KipSkill: Decodable, Hashable, Sendable, Identifiable {
    public enum Source: String, Sendable {
        /// Comes with Kip. It can be off, but not removed.
        case builtIn = "built_in"
        /// You saved it.
        case yours
        /// Comes with Kip, and you changed it. Kip uses your version.
        case changed
    }

    public var name: String
    public var title: String
    /// What it does, in a sentence.
    public var summary: String
    public var source: Source
    public var isOn: Bool
    public var id: String { name }

    public init(name: String, title: String, summary: String, source: Source, isOn: Bool) {
        self.name = name
        self.title = title
        self.summary = summary
        self.source = source
        self.isOn = isOn
    }

    private enum Key: String, CodingKey { case name, title, summary, source, on }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        name = try c.decode(String.self, forKey: .name)
        let title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.title = title.isEmpty ? name : title
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        // A kind this Kip doesn't know offers nothing to remove.
        source = (try c.decodeIfPresent(String.self, forKey: .source)).flatMap(Source.init(rawValue:)) ?? .builtIn
        isOn = try c.decodeIfPresent(Bool.self, forKey: .on) ?? true
    }

    /// A name fit to put in a path: what the skill's folder is called.
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && !name.hasPrefix(".") && name.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0)
                || $0 == "-" || $0 == "_" || $0 == "."
        }
    }
}

/// Every skill on your Mac, on or off.
public struct SkillList: Decodable, Hashable, Sendable {
    public var skills: [KipSkill]
    /// The ones you saved couldn't be read; the ones that come with Kip are still listed.
    public var isMissingYours: Bool

    public init(skills: [KipSkill], isMissingYours: Bool = false) {
        self.skills = skills
        self.isMissingYours = isMissingYours
    }

    private enum Key: String, CodingKey { case skills, problem }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        skills = try c.decode([KipSkill].self, forKey: .skills)
        isMissingYours = try c.decodeIfPresent(String.self, forKey: .problem) != nil
    }

    /// The ones that come with Kip, changed by you or not, in Kip's order.
    public var fromKip: [KipSkill] { skills.filter { $0.source != .yours } }
    /// The ones you saved.
    public var yours: [KipSkill] { skills.filter { $0.source == .yours } }

    /// The list as it will be once `name` is turned on or off, to show while your Mac does it.
    public func turning(_ name: String, on: Bool) -> SkillList {
        var list = self
        for i in list.skills.indices where list.skills[i].name == name {
            list.skills[i].isOn = on
        }
        return list
    }
}
