import Foundation

/// Web addresses saved from the root search with the save_link keybind, newest first, without duplicates.
public struct SavedLinks {
    public private(set) var entries: [String]

    public init(entries: [String] = []) {
        self.entries = []
        for e in entries where !self.entries.contains(e) { self.entries.append(e) }
    }

    public func contains(_ link: String) -> Bool { entries.contains(link) }

    public mutating func add(_ link: String) {
        entries.removeAll { $0 == link }
        entries.insert(link, at: 0)
    }

    public mutating func remove(_ link: String) {
        entries.removeAll { $0 == link }
    }

    /// The saved links matching the typed text, best first; none for empty text.
    public func matching(_ query: String, limit: Int = 20) -> [String] {
        Fuzzy.rank(query, entries, limit: limit, name: Self.name)
    }

    /// A link as matched against: without its scheme, so "git" finds https://github.com as a prefix.
    static func name(_ link: String) -> String {
        guard let r = link.range(of: "://") else { return link }
        let rest = link[r.upperBound...]
        return String(rest.hasPrefix("www.") ? rest.dropFirst(4) : rest)
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: url, options: [.atomic])
    }

    public static func load(from url: URL) throws -> SavedLinks {
        guard FileManager.default.fileExists(atPath: url.path) else { return SavedLinks() }
        return SavedLinks(entries: try JSONDecoder().decode([String].self, from: Data(contentsOf: url)))
    }

    /// Next to the clipboard history: `$XDG_DATA_HOME/raymarch/links.json`.
    public static var storeURL: URL {
        ClipboardHistory.storeURL.deletingLastPathComponent().appendingPathComponent("links.json")
    }
}
