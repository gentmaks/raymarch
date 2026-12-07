import Foundation

/// The menu items of an app, every menu flattened into one list, for menu_bar:search.
public enum MenuItems {
    public struct Entry: Equatable, Sendable {
        public let title: String
        /// The menus it is in, the menu bar's first: ["File", "Export"].
        public let path: [String]
        /// Its key equivalent as key caps, e.g. ["⇧", "⌘", "S"]; empty when it has none.
        public let shortcut: [String]

        public init(title: String, path: [String], shortcut: [String] = []) {
            self.title = title
            self.path = path
            self.shortcut = shortcut
        }

        /// "File › Export"
        public var location: String { path.joined(separator: " › ") }
    }

    /// Key caps for a menu item's key equivalent, from what Accessibility reports: the character, the
    /// modifiers (1 shift, 2 option, 4 control, 8 = no command, 16 fn), and for keys without a character the
    /// menu glyph or the virtual key. Empty when the item has no key.
    public static func shortcut(char: String?, modifiers: Int?, glyph: Int? = nil, virtualKey: Int? = nil) -> [String] {
        guard let key = key(char) ?? glyph.flatMap({ glyphs[$0] }) ?? virtualKey.flatMap({ virtualKeys[$0] }) else { return [] }
        let m = modifiers ?? 0
        var caps: [String] = m & 16 != 0 ? ["fn"] : []
        if m & 4 != 0 { caps.append("⌃") }
        if m & 2 != 0 { caps.append("⌥") }
        if m & 1 != 0 { caps.append("⇧") }
        if m & 8 == 0 { caps.append("⌘") }
        return caps + [key]
    }

    private static func key(_ char: String?) -> String? {
        guard let char, let scalar = char.unicodeScalars.first else { return nil }
        if let named = characters[scalar.value] { return named }
        // F1 to F35, as AppKit writes function keys.
        if (0xF704...0xF726).contains(scalar.value) { return "F\(scalar.value - 0xF703)" }
        if scalar.value < 0x20 || (0xF700...0xF8FF).contains(scalar.value) { return nil }
        return char.uppercased()
    }

    private static let characters: [UInt32: String] = [
        0x03: "↩", 0x0D: "↩", 0x09: "⇥", 0x20: "␣", 0x08: "⌫", 0x7F: "⌫", 0x1B: "⎋",
        0xF700: "↑", 0xF701: "↓", 0xF702: "←", 0xF703: "→",
        0xF728: "⌦", 0xF729: "↖", 0xF72B: "↘", 0xF72C: "⇞", 0xF72D: "⇟",
    ]

    /// Menu glyph codes (Carbon's kMenu…Glyph).
    private static let glyphs: [Int: String] = {
        var g: [Int: String] = [
            0x02: "⇥", 0x03: "⇤", 0x04: "⌤", 0x09: "␣", 0x0A: "⌦", 0x0B: "↩", 0x0D: "↩", 0x17: "⌫",
            0x1B: "⎋", 0x1C: "⌧", 0x62: "⇞", 0x64: "←", 0x65: "→", 0x66: "↖", 0x68: "↑", 0x69: "↘",
            0x6A: "↓", 0x6B: "⇟", 0x8C: "⏏",
        ]
        for n in 1...12 { g[0x6E + n] = "F\(n)" }
        return g
    }()

    private static let virtualKeys: [Int: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 49: "␣", 51: "⌫", 53: "⎋", 117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12",
    ]

    /// Entries prepared for searching on every keystroke.
    public struct Index: Sendable {
        public let entries: [Entry]
        private let titles: SearchIndex
        /// Each item after its menus, "file export as pdf…", so "file exp" finds it too.
        private let full: SearchIndex
        private let titleLengths: [Int]

        public init(_ entries: [Entry]) {
            self.entries = entries
            titles = SearchIndex(names: entries.map(\.title))
            full = SearchIndex(names: entries.map { ($0.path + [$0.title]).joined(separator: " ") })
            titleLengths = entries.map(\.title.count)
        }

        /// Positions of the entries for a query, best first: a match in the title before one that needs
        /// the names of the menus; ties go to the shorter title, then to menu order. An empty query
        /// gives every entry in menu order.
        public func search(_ query: String) -> [Int] {
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return Array(entries.indices) }
            var best = [Int](repeating: -1, count: entries.count)
            titles.matches(query) { i, score in best[i] = score + 5000 }
            full.matches(query) { i, score in if best[i] < score { best[i] = score } }
            return entries.indices.filter { best[$0] >= 0 }.sorted {
                best[$0] != best[$1] ? best[$0] > best[$1]
                    : titleLengths[$0] != titleLengths[$1] ? titleLengths[$0] < titleLengths[$1] : $0 < $1
            }
        }
    }
}
