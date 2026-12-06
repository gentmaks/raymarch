import AppKit
import RaymarchCore

/// dictionary:search looks up what you type (or the selected word) in the macOS dictionaries:
/// definitions, then synonyms from a thesaurus, then the origin. Choosing a row copies its text.
@MainActor
final class DictionaryExtension: LauncherExtension {
    static let id = "dictionary"
    private let host: ExtensionHost
    private let dictionary = Dictionary()
    private var definitions = "", thesaurus = "", placeholder = ""
    private var useTyped = true
    /// Whether the launcher is open, so the selected word is only copied out of another app.
    private let launcherVisible: () -> Bool

    init(host: ExtensionHost, launcherVisible: @escaping () -> Bool) {
        self.host = host
        self.launcherVisible = launcherVisible
    }

    func apply(_ s: ExtensionSettings) throws {
        definitions = try s.string("definitions")
        thesaurus = try s.string("thesaurus")
        placeholder = try s.string("placeholder")
        useTyped = try s.bool("use_typed")
    }

    var commands: [Command] {
        [Command(id: "search", title: "search",
                 withText: useTyped ? { [unowned self] in host.show(mode, $0) } : nil) { [unowned self] in
            host.present(mode, SelectedText.word(allowCopy: !launcherVisible()))
        }]
    }

    private var mode: PanelMode {
        PanelMode(name: "dictionary", placeholder: placeholder) { [unowned self] q in
            let word = q.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else { return .empty }
            let entry = dictionary.lookup(word, definitions: definitions, thesaurus: thesaurus)
            let open = PanelItem(title: "Open “\(word)” in Dictionary", iconPath: nil,
                                 symbol: host.symbol(Self.qualified("search"), "book"), kind: .command) {
                let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word
                if let url = URL(string: "dict://" + encoded) { NSWorkspace.shared.open(url) }
            }
            func copy(_ text: String) -> () -> Void {
                { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
            }
            func row(_ s: Sense, _ kind: ItemKind) -> PanelItem {
                PanelItem(title: s.partOfSpeech.map { "\($0) · \(s.text)" } ?? s.text, iconPath: nil,
                          kind: kind, action: copy(s.text))
            }
            let origin = entry.origin.map { [PanelItem(title: $0, iconPath: nil, kind: .origin, action: copy($0))] } ?? []
            return PanelResults(entry.senses.map { row($0, .definition) } + entry.synonyms.map { row($0, .synonyms) }
                                + origin + [open])
        } onClose: { [unowned self] in
            host.root("")
        }
    }
}
