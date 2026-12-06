import Foundation

/// Web addresses saved from the root search with the save_link keybind, newest first, without duplicates.
/// A link can have an alias, a short name that finds it.
public struct SavedLinks {
    public private(set) var entries: [String]
    /// The alias of each link that has one.
    public private(set) var aliases: [String: String]

    public init(entries: [String] = [], aliases: [String: String] = [:]) {
        var unique: [String] = []
        for e in entries where !unique.contains(e) { unique.append(e) }
        self.entries = unique
        self.aliases = aliases.filter { unique.contains($0.key) && !$0.value.isEmpty }
    }

    public func contains(_ link: String) -> Bool { entries.contains(link) }

    /// Saves a link, or moves a saved one to the front. An alias replaces the link's alias and is taken
    /// from any other link that has it; nil keeps the alias the link has.
    public mutating func add(_ link: String, alias: String? = nil) {
        entries.removeAll { $0 == link }
        entries.insert(link, at: 0)
        guard let alias = alias?.trimmingCharacters(in: .whitespaces), !alias.isEmpty else { return }
        aliases = aliases.filter { $0.value.lowercased() != alias.lowercased() }
        aliases[link] = alias
    }

    /// Gives a saved link an alias, taken from any other link that has it; nil or empty removes the
    /// link's alias. The order of the links stays.
    public mutating func setAlias(_ alias: String?, for link: String) {
        guard contains(link) else { return }
        guard let alias = alias?.trimmingCharacters(in: .whitespaces), !alias.isEmpty else { aliases[link] = nil; return }
        aliases = aliases.filter { $0.value.lowercased() != alias.lowercased() }
        aliases[link] = alias
    }

    public mutating func remove(_ link: String) {
        entries.removeAll { $0 == link }
        aliases[link] = nil
    }

    /// The link whose alias is the text, ignoring case.
    public func link(aliased text: String) -> String? {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return nil }
        return entries.first { aliases[$0]?.lowercased() == q }
    }

    /// The saved links matching the typed text, best first; none for empty text. With `aliases`, a
    /// link's alias matches too, and the link with exactly that alias is first.
    public func matching(_ query: String, limit: Int = 20, aliases useAliases: Bool = true) -> [String] {
        guard useAliases else { return Fuzzy.rank(query, entries, limit: limit, name: Self.name) }
        let ranked = Fuzzy.rank(query, entries, limit: limit) { link in
            aliases[link].map { $0 + " " + Self.name(link) } ?? Self.name(link)
        }
        guard let exact = link(aliased: query) else { return ranked }
        return [exact] + ranked.filter { $0 != exact }
    }

    /// A link as matched against: without its scheme, so "git" finds https://github.com as a prefix.
    public static func name(_ link: String) -> String {
        guard let r = link.range(of: "://") else { return link }
        let rest = link[r.upperBound...]
        return String(rest.hasPrefix("www.") ? rest.dropFirst(4) : rest)
    }

    /// Typed text that gives an alias to an address: an alias, a space, then the address, such as
    /// `gh github.com`. The alias is all the text before the last space.
    public static func aliased(from text: String) -> (alias: String, url: URL)? {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard let space = s.lastIndex(where: \.isWhitespace), let url = WebAddress.url(from: String(s[s.index(after: space)...])) else { return nil }
        let alias = s[..<space].trimmingCharacters(in: .whitespaces)
        return alias.isEmpty ? nil : (alias, url)
    }

    /// One link in links.json: a string, or `{"url": …, "alias": …}` for a link with an alias.
    private struct Stored: Codable {
        var url: String
        var alias: String?

        enum CodingKeys: String, CodingKey { case url, alias }

        init(url: String, alias: String?) { (self.url, self.alias) = (url, alias) }

        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) { (url, alias) = (s, nil); return }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            url = try c.decode(String.self, forKey: .url)
            alias = try c.decodeIfPresent(String.self, forKey: .alias)
        }

        func encode(to encoder: Encoder) throws {
            guard let alias else {
                var c = encoder.singleValueContainer()
                return try c.encode(url)
            }
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(url, forKey: .url)
            try c.encode(alias, forKey: .alias)
        }
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries.map { Stored(url: $0, alias: aliases[$0]) }).write(to: url, options: [.atomic])
    }

    public static func load(from url: URL) throws -> SavedLinks {
        guard FileManager.default.fileExists(atPath: url.path) else { return SavedLinks() }
        let stored = try JSONDecoder().decode([Stored].self, from: Data(contentsOf: url))
        var aliases: [String: String] = [:]
        for s in stored { if let a = s.alias { aliases[s.url] = a } }
        return SavedLinks(entries: stored.map(\.url), aliases: aliases)
    }

    /// Next to the clipboard history: `$XDG_DATA_HOME/raymarch/links.json`.
    public static var storeURL: URL {
        ClipboardHistory.storeURL.deletingLastPathComponent().appendingPathComponent("links.json")
    }
}
