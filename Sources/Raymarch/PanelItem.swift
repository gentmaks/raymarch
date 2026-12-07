import AppKit
import RaymarchCore

/// What sort of thing a result is, shown on the right of its row.
/// Each new source of results (files, snippets, extensions…) adds a constant here.
struct ItemKind: Hashable {
    let label: String
    /// A one-off message such as a brew status: sized on its own rather than widening the shared kind column.
    var standalone = false

    static let application = ItemKind(label: "Application")
    static let command = ItemKind(label: "Command")
    static let color = ItemKind(label: "Color")
    static let definition = ItemKind(label: "Definition")
    static let synonyms = ItemKind(label: "Synonyms")
    static let origin = ItemKind(label: "Origin")
    static let calculator = ItemKind(label: "Copy Answer")
    static let url = ItemKind(label: "Open URL")
    static let link = ItemKind(label: "Link")
    static let password = ItemKind(label: "Password")
}

/// Something a global hotkey can be bound to; written to [hotkeys.apps] or [hotkeys.commands].
enum HotkeyTarget: Hashable {
    case app(String)
    case command(String)
}

/// One result row: what it shows and what choosing it does.
struct PanelItem {
    let title: String
    /// A file whose Finder icon is shown.
    let iconPath: String?
    /// Shown when there is no icon path: an SF Symbol name or short text.
    var symbol: String? = nil
    /// A ready-made icon, e.g. a color swatch; used when there is no icon path.
    var image: NSImage? = nil
    /// Shown on the right; nil shows nothing.
    var kind: ItemKind? = nil
    /// Key caps shown just left of the kind, e.g. an AeroSpace binding for an app. Display only.
    var shortcut: [String]? = nil
    /// A file whose icon goes left of the key caps: the app that defines a suggested shortcut, e.g. AeroSpace.
    var shortcutBadge: String? = nil
    /// What a hotkey set from the actions menu would open; nil means the item can't have one.
    var hotkeyTarget: HotkeyTarget? = nil
    /// Run without closing the panel, e.g. for commands whose effect you want to see in place.
    var keepsOpen = false
    /// Give focus back to the previous app on close; false for items that bring another app forward.
    var restoresFocus = true
    /// Quits, force quits or restarts the item's app and returns a message; nil for items that aren't apps.
    var quit: ((AppControl) -> String)? = nil
    /// Whether quitting applies right now (the app is running).
    var isRunning: () -> Bool = { false }
    /// Show a spinner instead of the icon.
    var busy = false
    /// A coding agent at work: the title in the working color after a turning ring, as Herdr shows it.
    var working = false
    /// An agent raymarch:self_modify started: its title and ring in the self_modify color instead.
    var selfModify = false
    /// A finished agent leading the root search: its title in the finished_agent color.
    var finishedAgent = false
    /// A blocked agent: its title in the blocked_agent color.
    var blockedAgent = false
    /// What the detail pane shows while this is selected, in modes with one.
    var detail: (() -> PanelDetail)? = nil
    /// What the open_in_app keybind (⌘↩) does, and its name in the footer: shows the item in the app it lives in.
    var openInApp: (title: String, run: () -> Void)? = nil
    /// What the close_agent keybind (⌘W on an agent or its terminal preview) does: closes the agent's pane.
    var closeAgent: (title: String, run: () -> Void)? = nil
    /// What the save_link keybind does on a web address, and its name in the menu ("Save Link" or
    /// "Remove Link"); returns a message for the footer.
    var saveLink: (title: String, run: () -> String)? = nil
    /// What the set_alias keybind does on a saved link: opens the view that takes its alias.
    var setAlias: (() -> Void)? = nil
    let action: () -> Void
}

/// What the pane beside the list shows for the selected item, in modes that have one.
struct PanelDetail {
    enum Preview {
        case text(String)
        /// A terminal's text in a fixed-width font, its last lines showing, each cut at the pane's edge.
        case terminal(String)
        case image(URL)
    }
    /// Says when the pane shows something else, so moving to another row with the same detail does nothing.
    let id: String
    let preview: Preview
    /// Details of one group (an agent's terminal as it changes) keep the terminal preview's scroll.
    var group: String? = nil
    /// Label and value rows under "Information"; a value may have a file whose icon goes beside it.
    var information: [(label: String, value: String, iconPath: String?)] = []
}

/// The results of a search. Rows are made only when they are shown, so a search that matches
/// hundreds of items builds the dozen on screen.
final class PanelResults {
    let count: Int
    private let make: (Int) -> PanelItem
    private var made: [Int: PanelItem] = [:]

    init(count: Int, make: @escaping (Int) -> PanelItem) {
        self.count = count
        self.make = make
    }

    convenience init(_ items: [PanelItem]) { self.init(count: items.count) { items[$0] } }

    static let empty = PanelResults([])

    var isEmpty: Bool { count == 0 }
    var first: PanelItem? { count > 0 ? self[0] : nil }

    subscript(index: Int) -> PanelItem {
        if let item = made[index] { return item }
        let item = make(index)
        made[index] = item
        return item
    }
}

/// What to do to a running app.
enum AppControl { case quit, forceQuit, restart }

/// What the panel is currently searching, e.g. apps or clipboard history.
struct PanelMode {
    let name: String
    let placeholder: String
    /// Called with the query on open (empty), on every edit and on requery.
    let search: (String) -> PanelResults
    /// What the close keybind does; nil closes the panel. Sub-views use it to go back to the root.
    var onClose: (() -> Void)? = nil
    /// The list takes the left part and the selected item's detail the rest.
    var showsDetail = false
    /// With showsDetail, the detail takes the whole panel and the list is hidden; keys still act on its rows.
    var detailOnly = false
}
