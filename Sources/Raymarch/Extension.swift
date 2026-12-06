import AppKit
import RaymarchCore

/// An action listed in the launcher alongside apps, built in or from an extension.
struct Command {
    /// Key under [commands.symbols] and [hotkeys.commands] in the config. An extension's commands
    /// are "<extension>:<name>", e.g. "keepassxc:search"; it gives only the name and the prefix is added.
    var id: String
    var title: String
    var keepsOpen = false
    /// Runs when a hotkey that ran the command is let go, for commands that act while a key is held.
    var release: (() -> Void)? = nil
    /// Run instead of `run`, with the text typed in the root search, by the command's hotkey (launcher
    /// or global). The launcher stays open for it, so it closes the launcher itself if it should.
    var withText: ((String) -> Void)? = nil
    let run: () -> Void
}

/// An optional feature configured under [extensions.<id>]. An extension only ever adds to the root
/// search: commands listed beside apps (which get hotkeys, usage ranking and the actions menu like any
/// other), and rows computed from the typed text, shown above the apps. Anything bigger, such as a list
/// of its own, is a PanelMode it presents from one of its commands.
///
/// Adding one: conform, add an instance to AppDelegate.allExtensions, and document its table with
/// `enabled = false` in Config.defaultTOML, so it stays off in everyone else's config.
@MainActor
protocol LauncherExtension: AnyObject {
    /// The name of its table, [extensions.<id>].
    static var id: String { get }
    /// Reads its settings; called on launch and whenever the config changes, only while enabled.
    /// Throwing leaves the extension off and logs why.
    func apply(_ settings: ExtensionSettings) throws
    /// Its commands, with ids that are just the name, e.g. "search"; the launcher adds "<id>:" and shows
    /// that as the command's name, so the title given here is not shown.
    var commands: [Command] { get }
    /// Rows shown first for a query, e.g. a calculation's answer. Runs on every keystroke (and with an
    /// empty query when the launcher opens), so keep it cheap.
    func lead(for query: String) -> [PanelItem]
    /// Rows shown after the apps and commands, e.g. matching files. Same rules as `lead`.
    func trail(for query: String) -> [PanelItem]
    /// Rows shown after every trail, e.g. agents matching the query (search.agents_last). Same rules as `lead`.
    func last(for query: String) -> [PanelItem]
    /// The launcher closed.
    func panelDidClose()
    /// It was turned off (or its settings stopped parsing): stop anything it runs in the background.
    func disable()
}

extension LauncherExtension {
    /// "<extension>:<name>", the id of one of its commands (or a row's symbol) in the config.
    static func qualified(_ name: String) -> String { "\(id):\(name)" }

    /// Its commands with their ids qualified; the qualified id is also the name shown, e.g. "spotify:play_pause".
    var qualifiedCommands: [Command] {
        commands.map { var c = $0; c.id = Self.qualified(c.id); c.title = c.id; return c }
    }
    func apply(_ settings: ExtensionSettings) throws {}
    var commands: [Command] { [] }
    func lead(for query: String) -> [PanelItem] { [] }
    func trail(for query: String) -> [PanelItem] { [] }
    func last(for query: String) -> [PanelItem] { [] }
    func panelDidClose() {}
    func disable() {}
}

/// What an extension may do to the launcher, handed to it by the app delegate.
@MainActor
struct ExtensionHost {
    /// Shows a mode of the extension's own with this text typed, or closes the panel if that mode is
    /// already showing. Its close key should go back to the root search.
    let present: (PanelMode, _ query: String) -> Void
    /// Shows a mode of the extension's own with this text typed, whatever the panel is showing.
    let show: (PanelMode, _ query: String) -> Void
    /// Opens (or returns to) the root search with this text typed, the cursor at its end.
    let root: (_ query: String) -> Void
    /// Replaces the search text and searches again.
    let setQuery: (String) -> Void
    /// Searches again in place if the panel is showing the named mode, e.g. once data has loaded.
    let refresh: (_ mode: String) -> Void
    /// Pastes the clipboard into the frontmost app (needs Accessibility permission).
    let paste: () -> Void
    /// The symbol configured under [commands.symbols] for a qualified id, or the fallback.
    let symbol: (_ id: String, _ fallback: String) -> String
    /// Edge length of a row's icon, in points, for making thumbnails.
    let iconPoints: () -> CGFloat
}
