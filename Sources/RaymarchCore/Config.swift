import Foundation

public struct ConfigError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public struct RGBA: Equatable {
    public var r, g, b, a: Double

    /// Parses "#RRGGBB" or "#RRGGBBAA".
    public init(hex: String) throws {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else {
            throw ConfigError("invalid color '\(hex)', expected #RRGGBB or #RRGGBBAA")
        }
        let full = s.count == 6 ? (v << 8) | 0xFF : v
        r = Double((full >> 24) & 0xFF) / 255
        g = Double((full >> 16) & 0xFF) / 255
        b = Double((full >> 8) & 0xFF) / 255
        a = Double(full & 0xFF) / 255
    }
}

public struct Config {
    public struct Search {
        public var paths: [String]
        public var maxDepth: Int
        /// Show the app list before anything is typed.
        public var expanded: Bool
        /// Order results by how often and recently they were launched.
        public var rankByUsage: Bool
        /// With text typed, matching agents come after apps, commands, settings and files.
        public var agentsLast: Bool
        /// The root search opens with the text it had when the launcher closed.
        public var keepQuery: Bool
        /// Saved links can have aliases: `alias address` saves one, and the alias finds the link.
        public var linkAliases: Bool
        /// Command ids listed last in the root search for any typed text, also text that matches nothing.
        public var fallbacks: [String]
    }

    public struct Appearance {
        public var width: Double
        /// Full height when expanded; the most it grows to otherwise.
        public var height: Double
        public var topOffset: Double
        public var rowHeight: Double
        public var padding: Double
        public var font: String
        public var fontSize: Double
        public var background: RGBA
        public var foreground: RGBA
        public var dimmed: RGBA
        /// Color of UI accents: running apps' kind, highlighted messages.
        public var accent: RGBA
        /// Color of the command symbols; accent unless set.
        public var symbols: RGBA
        /// Title and spinner of an agent that is working, as Herdr shows one.
        public var working: RGBA
        /// Title and spinner of an agent raymarch:self_modify started.
        public var selfModify: RGBA
        /// Title of a finished agent (self_modify, home_agent) leading the root search until opened.
        public var finishedAgent: RGBA
        /// Title of an agent that is blocked: it waits for you.
        public var blockedAgent: RGBA
        public var selection: RGBA
        public var border: RGBA
        public var borderWidth: Double
        public var cornerRadius: Double
        /// Liquid glass behind the window, tinted with background; NSVisualEffectView blur before macOS 26.
        public var glass: Bool
        public var showIcons: Bool
        /// An eye at the right of the search bar, in the dimmed color; its iris and pupil follow the mouse pointer.
        public var eye: Bool
        /// The pupil's color while transcribe records and transcribes; it glows in it. nil = no change.
        public var eyeRecording: RGBA?
        /// The same for transcribe:record_send; the pupil goes from one color to the other gently. nil = eyeRecording.
        public var eyeSending: RGBA?
        /// The bar along the bottom showing the actions shortcut and messages.
        public var footer: Bool
        /// An agent's terminal preview scales its text so the widest line fills the preview, up to fontSize.
        public var terminalFit: Bool
        /// Which bottom corner the actions menu opens in: "left" or "right".
        public var actionsMenu: String
        public var placeholder: String
    }

    public struct Keybinds {
        public var next: [KeyCombo]
        public var previous: [KeyCombo]
        public var launch: [KeyCombo]
        public var close: [KeyCombo]
        /// Clear the search text; with none, the key does its other action.
        public var clear: [KeyCombo]
        /// In a submenu: go up one level with the search text cleared, before clear and close.
        public var back: [KeyCombo]
        /// Open the actions menu for the selected item.
        public var actions: [KeyCombo]
        /// Skip the menu and record a hotkey for the selected item.
        public var setHotkey: [KeyCombo]
        /// Quit the selected app if it is running.
        public var quit: [KeyCombo]
        /// Force quit the selected app if it is running.
        public var forceQuit: [KeyCombo]
        /// Quit the selected app and open it again once it has exited.
        public var restart: [KeyCombo]
        /// Make the text and rows bigger (fewer rows fit) or smaller (more fit), or go back to the configured size.
        public var zoomIn: [KeyCombo]
        public var zoomOut: [KeyCombo]
        public var zoomReset: [KeyCombo]
        /// Move the list and the selection up or down by a third of the rows on screen.
        public var scrollUp: [KeyCombo]
        public var scrollDown: [KeyCombo]
        /// Show or hide coding agents (Rex, Herdr) in the root search.
        public var toggleAgents: [KeyCombo]
        /// Show the selected item in the app it lives in, e.g. a coding agent in Rex or Herdr.
        public var openInApp: [KeyCombo]
        /// In an agent's terminal preview, close the agent's pane in the app it runs in (Rex).
        public var closeAgent: [KeyCombo]
        /// Save the selected web address, or remove a saved one; saved links show in the root search.
        public var saveLink: [KeyCombo]
        /// On a saved link: open a view that takes the link's alias.
        public var setAlias: [KeyCombo]
    }

    public struct ColorPicker {
        /// nil when no global shortcut is set.
        public var hotkey: KeyCombo?
        public var format: ColorFormat
        public var maxItems: Int
        public var placeholder: String
    }

    /// The app icon, drawn from a geometric template or a picture when the bundle is built.
    public struct Icon: Equatable {
        public enum Style: String, CaseIterable { case trace, march, orbit, rings, prism, grid, chevron, sphere
            /// Pictures (assets/icons). They have their own colors and shape.
            case eyeLight = "eye_light", eyeGreen = "eye_green", eyeDark = "eye_dark"
        }
        public enum Shape: String, CaseIterable { case squircle, circle, square }
        public var style: Style
        public var shape: Shape
        public var background: RGBA
        public var foreground: RGBA
        public var accent: RGBA
    }

    public var hotkey: KeyCombo
    /// Register the installed app as a login item; ignored when not running from an .app bundle.
    public var launchAtLogin: Bool
    /// Apply changes to the config file as soon as it is saved, also while the launcher is open.
    public var liveReload: Bool
    /// Close the launcher when another window or app takes focus; false keeps it open until closed.
    public var closeOnFocusLoss: Bool
    public var search: Search
    public var appearance: Appearance
    public var keybinds: Keybinds
    public var colorPicker: ColorPicker
    public var icon: Icon
    /// Symbols for built-in commands, keyed by command id; commands without one show "?".
    public var commandSymbols: [String: String]
    /// Global hotkeys set for apps, keyed by app name as written.
    public var appHotkeys: [String: KeyCombo]
    /// Global hotkeys set for commands, keyed by command id.
    public var commandHotkeys: [String: KeyCombo]
    /// Hotkeys for commands that work only while the launcher is open, keyed by command id.
    public var launcherHotkeys: [String: KeyCombo]
    /// Shortcuts that open apps elsewhere (e.g. AeroSpace), shown beside them; keyed by lowercased app name.
    public var appShortcuts: [String: String]
    /// Window manager configs whose app shortcuts are imported for display.
    public var shortcutImports: [String]
    /// [extensions.<id>] tables by id; each extension reads its own.
    public var extensions: [String: ExtensionSettings]

    /// The default config; it is also written out verbatim on first run, so it doubles as documentation.
    public static let defaultTOML = """
    # Raymarch configuration. Any key left out falls back to the default shown here.

    # Global shortcut that shows/hides the launcher.
    hotkey = "alt+space"

    # Start Raymarch when you log in. Applies to the installed app (make install), not make run.
    launch_at_login = true
    # Apply changes to this file as soon as it is saved, also while the launcher is open.
    live_reload = true
    # Close the launcher when focus moves to another window or app. false = it stays open (e.g. while
    # transcribing) until you close it: escape, or the hotkey, which first brings it back to focus.
    close_on_focus_loss = true

    [search]
    # Directories scanned for .app bundles. "~" expands to your home directory.
    paths = [
      "/Applications",
      "/System/Applications",
      "/System/Applications/Utilities",
      "~/Applications",
    ]
    # How many directory levels below each path to descend.
    max_depth = 2
    # true = list every app as soon as the launcher opens; false = only after typing.
    expanded = true
    # Put frequently and recently launched apps and commands first.
    rank_by_usage = true
    # With text typed, list matching agents (rex, herdr) after apps, commands, settings and files;
    # false = before them. With nothing typed they stay at the top.
    agents_last = true
    # true = the root search opens with the text it had when the launcher closed, selected,
    # so typing replaces it; false = it opens empty.
    keep_query = false
    # true = a saved link can have an alias. Type the alias, a space, then the address (`gh github.com`)
    # and press save_link to save the link with the alias. On a saved link, set_alias takes an alias. Type the
    # alias to find the link; with exactly the alias typed, the link is first, so Enter opens it.
    # false = the alias is not used.
    link_aliases = true
    # Commands (by id) that are always listed last when text is typed, also when nothing matches, e.g.
    # ["raymarch:self_modify", "dictionary:search", "menu_bar:search"]. Enter on one gives it the typed
    # text if it takes text: self_modify starts the agent on it, the others open with it as their search.
    # A command the text matches stays in its place and is not listed twice. A command of an extension
    # that is off is left out.
    fallbacks = []

    # Colors are #RRGGBB or #RRGGBBAA.
    [appearance]
    # Size and place match Raycast's default window: 750x474, centered,
    # its top edge top_offset points below the top of the screen.
    width = 750
    height = 474
    top_offset = 137
    row_height = 34
    padding = 8
    font = "Menlo"       # empty = system font
    font_size = 16
    background = "#000000"
    foreground = "#d3c6aa"
    dimmed = "#859289"
    accent = "#a7c080"   # UI accents: running apps' kind, highlighted messages
    symbols = ""         # command symbols; empty = accent
    working = "#dbbc7f"  # title and spinner of a coding agent that is working (rex, herdr)
    self_modify = "#d699b6" # the same for an agent raymarch:self_modify started
    finished_agent = "#7fbbb3" # a finished self_modify or home_agent agent, at the top until you open it
    blocked_agent = "#e67e80" # an agent that is blocked: it waits for you
    selection = "#4d4c43"
    border = "#343f44"
    border_width = 1
    corner_radius = 12
    glass = false        # liquid glass behind the window, tinted with background (blur before macOS 26)
    show_icons = true
    eye = true           # an eye at the right of the search bar, in dimmed: iris and pupil follow the mouse pointer; false = no eye
    eye_recording = "#66aaff" # the pupil glows in this color while transcribe records and transcribes, as the hexagon does; empty = no change
    eye_sending = "#ff3b30" # the same for transcribe:record_send: the pupil goes gently from one color to the other; empty = eye_recording
    footer = true        # bar along the bottom: messages and the actions shortcut
    terminal_fit = true  # agent terminal previews scale text to fill their width, up to font_size; false = fixed small text
    actions_menu = "right" # corner the actions and hotkey popups open in: left or right
    placeholder = "search apps"

    # Keys inside the launcher. Each action takes a list of combos.
    [keybinds]
    next = ["down", "ctrl+n", "tab"]
    previous = ["up", "ctrl+p", "shift+tab"]
    launch = ["return"]
    close = ["escape"]
    # Clear the search text, typed or not (kept text, text a submenu opens with). With no text the key
    # does its other action, so clear = ["escape"] clears first and closes (or goes back) second.
    clear = []
    # In a submenu, go up one level at once, with the search text cleared. It comes before clear and close:
    # with clear = ["escape"], back = ["escape"] makes escape clear first only in the root search.
    back = []
    actions = ["cmd+k"]      # menu of actions for the selected item
    set_hotkey = ["cmd+b"]   # record a global hotkey for the selected item, skipping the menu
    quit = ["cmd+q"]         # quit the selected app if it is running
    force_quit = ["cmd+f"]   # force quit the selected app if it is running
    restart = ["cmd+r"]      # quit the selected app and reopen it
    zoom_in = ["cmd+=", "cmd+shift+="]  # bigger text and rows; fewer rows fit
    zoom_out = ["cmd+-"]                # smaller text and rows; more rows fit
    zoom_reset = ["cmd+0"]              # back to the sizes under [appearance]
    scroll_up = ["ctrl+u"]              # up a third of the rows on screen; in an agent's terminal, back half of it
    scroll_down = ["ctrl+d"]            # down a third of the rows on screen; in an agent's terminal, forward half of it
    toggle_agents = ["ctrl+a"]          # show or hide coding agents (rex, herdr) in the root search
    open_in_app = ["cmd+return"]        # show the selected agent in rex or herdr
    close_agent = ["cmd+w"]             # on an agent or in its terminal preview, close its pane in rex
    # On a typed web address: save it (Actions > Save Link). Saved links show in the root search when the
    # typed text matches them; on a saved link the key removes it. They are kept in
    # $XDG_DATA_HOME/raymarch/links.json. See link_aliases under [search] for aliases.
    save_link = ["cmd+d"]
    # On a saved link, with link_aliases on: type an alias for it and press Enter (Actions > Set Alias).
    # With nothing typed, Enter removes the alias the link has.
    set_alias = ["cmd+e"]

    # Global hotkeys for apps (by name) and commands (by id). Set them from the launcher with
    # Actions > Set Hotkey or set_hotkey; Raymarch writes them here.
    [hotkeys.apps]

    [hotkeys.commands]
    "clipboard:history" = "alt+v"   # an empty string turns a default hotkey off
    "transcribe:record" = "f5"      # hold to record
    "transcribe:paste_last" = "cmd+alt+v"

    # Commands (by id) whose keys work only while the launcher is open, so other apps keep them,
    # e.g. "raymarch:self_modify" = "cmd+s". With text typed, self_modify's and home_agent's keys start
    # the agent on that text at once.
    [hotkeys.launcher]

    # Color picker: "Pick Color" shows a magnifier; clicking copies the color under it.
    # Picked colors are kept in "Color History", in $XDG_DATA_HOME/raymarch/colors.json.
    [color_picker]
    hotkey = ""          # e.g. "alt+c"; empty = only from the launcher
    format = "hex"       # hex (#A7C080), rgb (rgb(167, 192, 128)) or hsl (hsl(83, 34%, 63%))
    max_items = 50
    placeholder = "search colors"

    # The app icon shown in Finder, Spotlight and the launcher: a simple geometric figure or a picture.
    # It is drawn into the bundle when the app is built, so run make install after changing it.
    # Preview it with: raymarch --icon icon.png (or --icon-sheet sheet.png for every style).
    [icon]
    # style: trace, march, orbit, rings, prism, grid, chevron or sphere are figures.
    # eye_light, eye_green and eye_dark are pictures: shape and the colors do not apply to them.
    style = "trace"
    shape = "squircle"   # squircle, circle or square
    background = ""      # empty = appearance.background
    foreground = ""      # empty = appearance.foreground
    accent = ""          # empty = appearance.accent

    # Built-in commands are listed in the launcher next to apps. Give each a symbol:
    # an SF Symbol name (e.g. "arrow.clockwise"), "raymarch" for Raymarch's logo ([icon]),
    # or any short text such as an emoji.
    # Symbols are drawn in appearance.symbols. Commands without a symbol show "?".
    # Browse names in the SF Symbols app.
    [commands.symbols]
    pick_color = "eyedropper"
    color_history = "paintpalette"
    # Extension commands, and the macos: ones, are named "<name>:<command>", quoted as keys.
    "macos:sleep" = "moon"
    "macos:restart" = "restart"
    "macos:shut_down" = "power"
    "raymarch:restart" = "arrow.clockwise"
    "clipboard:history" = "clipboard"
    "dictionary:search" = "book"
    "raymarch:settings" = "gearshape"
    "raymarch:keybinds" = "keyboard"
    "raymarch:self_modify" = "raymarch"
    "raymarch:close_self_modify" = "xmark.circle"
    "raymarch:home_agent" = "house"
    "rex:agents" = "sparkles"
    "herdr:agents" = "sparkles"
    "brew:install" = "shippingbox"
    "brew:uninstall" = "trash"
    "brew:upgrade" = "arrow.triangle.2.circlepath"
    "system_settings:search" = "gearshape.2"
    "menu_bar:search" = "menubar.rectangle"
    "screenshot:screen" = "display"
    "screenshot:area" = "rectangle.dashed"
    "screenshot:ocr" = "text.viewfinder"
    "keepassxc:search" = "key"
    "pdf:open" = "doc.richtext"
    "spotify:play_pause" = "playpause"
    "transcribe:record" = "mic"
    "transcribe:record_send" = "return"
    "transcribe:history" = "text.quote"
    "transcribe:paste_last" = "doc.on.clipboard"
    "transcribe:models" = "arrow.down.circle"
    "taildrop:send" = "paperplane"
    "taildrop:receive" = "tray.and.arrow.down"
    "taildrop:clipboard" = "doc.on.clipboard"
    "airdrop:clipboard" = "doc.on.clipboard"
    "airdrop:send" = "airplayaudio"
    "airdrop:receive" = "tray.and.arrow.down"
    "wifi:join" = "wifi"

    # Extensions: optional features, each under [extensions.<name>] and off unless enabled = true.
    # Their commands are listed with the others as "<extension>:<command>", e.g. "keepassxc:search",
    # and take hotkeys under [hotkeys.commands] like any other: "keepassxc:search" = "cmd+shift+k".
    # Raymarch itself: raymarch:restart quits Raymarch and opens it again, and raymarch:settings
    # and raymarch:keybinds search the settings and the shortcuts: Enter flips a true/false one or types a
    # new value, written into this file.
    [extensions.raymarch]
    enabled = true
    settings = true                      # list raymarch:settings
    keybinds = true                      # list raymarch:keybinds
    # raymarch:self_modify: type a change and a Claude Code agent makes it in Raymarch's source, in a
    # new Rex session; Rex starts a headless server if none is running. Agents need the rex extension
    # to show in the launcher. raymarch:close_self_modify ends the Rex sessions of all those agents.
    self_modify_dir = ""                 # Raymarch's source; empty = where this build was made
    self_modify_rex = ""                 # the rex command; empty = find it on the PATH or inside Rex.app
    self_modify_command = "claude"       # the agent, run with your login shell's environment
    self_modify_model = "claude-opus-5-5"
    self_modify_effort = "medium"        # low, medium, high, xhigh or max; empty = the agent's default
    self_modify_permission_mode = "auto" # acceptEdits, auto, bypassPermissions, …; empty = ask
    self_modify_notify = true            # a notification when the agent finishes (needs the rex extension); it then leads the root search until you open it
    self_modify_notify_opens_agent = true # clicking the notification shows the agent's pane in Rex; false = opens the launcher
    self_modify_mute = false             # true = mute the self_modify agent's tab in Rex: no Rex sound or notification when it finishes
    self_modify_context = "You are changing Raymarch, a keyboard launcher for macOS written in Swift with AppKit, from inside Raymarch itself: the user typed the request into Raymarch's raymarch:self_modify command and is not watching this terminal, so don't ask questions; decide, make the change and finish. Sources/Raymarch holds the app and Sources/RaymarchCore the parts with tests. Every setting, with its documented default, is in Config.defaultTOML in Sources/RaymarchCore/Config.swift. Meet a request with a change to the user's config file when a setting already covers it, and with a code change otherwise, adding a setting for new behavior. Follow AGENTS.md and the user's CLAUDE.md. After a code change run make test, then make install, which rebuilds Raymarch and restarts it; it waits while Raymarch is recording, so let it. Commit in every git repository you change."
    # raymarch:home_agent: type any task and the same agent (self_modify_command, _model, _effort,
    # _permission_mode, _rex) does it in a new Rex session in your home directory.
    home_agent_dir = ""                  # where the agent starts; empty = your home directory
    home_agent_context = "The user typed this task into Raymarch, a macOS launcher, and is not watching this terminal, so don't ask questions; decide, do the task and finish. Follow the user's CLAUDE.md."

    # Clipboard history: copied text is remembered; clipboard:history browses it.
    # Copies marked as concealed (e.g. by password managers) are never recorded.
    [extensions.clipboard]
    enabled = true
    max_items = 200
    # Keep history across restarts, in $XDG_DATA_HOME/raymarch/clipboard.json (~/.local/share by default).
    persist = true
    # Paste into the frontmost app after choosing an entry (needs Accessibility permission).
    # When false, or without permission, the entry is only copied.
    paste = true
    placeholder = "search clipboard"

    # Dictionary: dictionary:search looks up what you type, or the selected word, in the macOS dictionaries.
    # Names are as shown in Dictionary.app's settings; part of a name is enough.
    [extensions.dictionary]
    enabled = true
    definitions = ""     # empty = the system default dictionary
    thesaurus = ""       # empty = the first thesaurus found, e.g. "Oxford American Writer’s Thesaurus"
    placeholder = "define a word"
    use_typed = true     # its hotkey, pressed with text typed in the root search, looks up that text; false = the selected word

    # Files: names from the Spotlight index, listed after apps and commands as you type. Each word typed
    # matches the start of a word in the name, so "inv 24" finds "Invoice-2024.pdf".
    [extensions.files]
    enabled = true
    paths = ["~"]                        # folders searched, with everything under them
    exclude = ["Library", "node_modules"] # folders skipped wherever they are; hidden ones always are
    max_results = 8
    min_length = 2                       # characters typed before files are searched

    # Rex: rex:agents lists the coding agents running in Rex's terminals, blocked ones first, and keeps
    # the list current while open. Enter on an agent opens a prompt: type a message to send it, or with
    # nothing typed, Enter shows the agent in Rex. Agents that report their status to Rex
    # are always found; ones that don't are found by the program names under agents.
    [extensions.rex]
    enabled = false
    agents = ["claude", "codex", "gemini", "opencode", "aider", "amp", "cursor-agent", "goose", "crush"]
    cli = ""             # the rex command; empty = find it on the PATH or inside Rex.app
    refresh = 2          # seconds between updates while the list is open
    starting_refresh = 0.4 # the same while an agent Raymarch started is not yet at work in Rex; its row shows at once
    in_root = true       # agents are rows at the top of the root search (only working ones until you type), in place of rex:agents
    colors = true        # an agent's terminal shows in its own colors and styles; false = plain text

    # Herdr: herdr:agents lists the coding agents running in Herdr, the ones that need you first. Enter on
    # one opens a prompt: type a message to send it, or press Enter on nothing to show the agent in Herdr.
    [extensions.herdr]
    enabled = false
    cli = ""             # herdr-core; empty = hc or herdr-core in ~/.local/bin, /opt/homebrew/bin or /usr/local/bin
    app_cli = ""         # herdr-app, which focuses the agent in the window; empty = found the same way
    refresh = 2          # seconds between updates while the list is open
    in_root = true       # agents are rows at the top of the root search (only working ones until you type), in place of herdr:agents

    [extensions.calculator]
    # Typed arithmetic such as 2 * (3 + 4) ^ 2 shows its answer as the first row; Enter copies it.
    enabled = true

    # Plain-language answers as the first row; Enter copies the answer. Dates: "3 days from now", "next friday",
    # "in two weeks", "today + 1 month", "days until christmas", "weeks since jan 1 2026". Units: "5 km to mi",
    # "350f in c", "2 cups in ml", "1 gb to mb". Currencies: "$100 to eur", "20 euros in yen".
    [extensions.natural_calc]
    enabled = false
    currencies = true    # exchange rates from open.er-api.com (no account), fetched at most twice a day; false = no network

    # PDFs: pdf:open lists the PDFs under paths, the newest first, and opens the one you choose in app.
    # While enabled, PDFs found by the files extension in the main search open in app too.
    [extensions.pdf]
    enabled = false
    paths = ["~/Documents", "~/Downloads"]   # folders listed, with everything under them
    app = "Preview"      # a name or path, as `open -a` takes it, e.g. "sioyek"; empty = the default app
    placeholder = "open a pdf"

    # Homebrew: brew:install and brew:uninstall open the search on "brew install " / "brew uninstall ";
    # type a name and choose the entry to run it in place. brew:upgrade upgrades every outdated formula and cask.
    [extensions.brew]
    enabled = true

    # System Settings: system_settings:search searches the panes of System Settings and the options in
    # them, the same ones its own search finds, and opens the one you choose. With nothing typed it lists the panes.
    [extensions.system_settings]
    enabled = false
    in_search = true     # also show the best matches in the main search, after apps and commands
    max_results = 3      # how many the main search shows
    min_length = 2       # characters typed before the main search shows any

    # Menu bar: menu_bar:search lists every menu item of the app in front, as File › Save, with its
    # shortcut; type to search them and Enter chooses the item, as a click on it would. With the launcher
    # open, the app is the one that was in front before it. Needs Accessibility permission.
    [extensions.menu_bar]
    enabled = false
    apple_menu = false   # also list the items of the Apple menu
    disabled = false     # also list items that are greyed out; choosing one does nothing
    placeholder = "search {app} menus"   # {app} = the name of the app

    # Screenshots to the clipboard: screenshot:screen (every display), screenshot:area (drag a region)
    # and screenshot:ocr (drag a region, copy its text). Needs Screen Recording permission.
    [extensions.screenshot]
    enabled = true

    # KeePassXC: keepassxc:search lists a KeePassXC database's entries; Enter pastes the password.
    # Needs keepassxc-cli (brew install --cask keepassxc). The master password is asked for once and
    # kept in the macOS keychain; a wrong one is forgotten and asked for again.
    [extensions.keepassxc]
    enabled = false
    database = ""        # e.g. "~/Passwords.kdbx"
    key_file = ""        # empty = none
    paste = true         # paste into the frontmost app; false only copies (pasting needs Accessibility)
    clear_after = 30     # seconds until the copied password is cleared from the clipboard; 0 = never
    placeholder = "search passwords"

    # Spotify: spotify:play_pause toggles playback. The first use asks for Automation permission.
    [extensions.spotify]
    enabled = false

    # Taildrop through the tailscale CLI: taildrop:send sends the files selected in Finder (or copied
    # files, or ones picked in an open panel) to a device you choose; taildrop:receive moves waiting
    # files into download_dir; taildrop:clipboard sends the clipboard (copied files, or text or an image
    # as a new file) without looking at Finder. Reading the Finder selection asks for Automation permission once.
    [extensions.taildrop]
    enabled = false
    cli = ""                      # empty = /opt/homebrew/bin/tailscale, /usr/local/bin or Tailscale.app
    download_dir = "~/Downloads"

    # AirDrop: airdrop:clipboard sends the clipboard (copied files as they are, a link as a link, text or
    # an image as a new file); airdrop:send sends the files selected in Finder, or copied files, or ones
    # picked in an open panel. Either opens the AirDrop window to choose who gets it. airdrop:receive
    # sets who can send to this Mac (Everyone, Contacts Only, No One), opens the AirDrop window, and lists
    # files received with AirDrop, newest first; Enter shows one in Finder.
    [extensions.airdrop]
    enabled = true

    # Wi-Fi: wifi:join lists the networks in range: the connected one first, then saved ones, then the
    # strongest. Type to search them. Enter joins an open or saved network at once; for another it opens
    # a view that takes the password: type it and press Enter. The password shows while you type it.
    # macOS gives network names only with Location Services permission, asked for the first time.
    [extensions.wifi]
    enabled = false
    refresh = 10         # seconds between scans while the list is open; 0 = scan once
    placeholder = "join a network"

    # Speech to text with NVIDIA Parakeet on device, through raymarch-transcribe (a separate project;
    # make install there). transcribe:record records while its hotkey (F5) is held; letting go
    # transcribes, copies and pastes. From the launcher it starts, and its row at the top stops it.
    # transcribe:record_send does the same, then presses Return, so the text is sent at once.
    # While recording, pressing Hyper (⌃⌥⇧⌘) turns it into record_send; letting go of Hyper turns it back.
    # While a record hotkey is held, cancel_key (Escape) stops and discards the recording, and copy_key (C)
    # stops, transcribes and only copies the text: no paste, and the text stays on the clipboard.
    # transcribe:history lists past transcriptions; Enter pastes one. transcribe:paste_last (⌥⌘V)
    # pastes the newest.
    # The models (Parakeet TDT 0.6B v3, 460 MB; Parakeet CTC 110M, 100 MB, only with a vocabulary) are
    # fetched the first time. Until they are ready nothing records: a record command opens
    # transcribe:models instead, which lists each model and how far its download is; a row at the top of
    # the root search and the menu bar show the progress too. Needs raymarch-transcribe 0.2.0 or later.
    [extensions.transcribe]
    enabled = false
    cli = ""             # raymarch-transcribe; empty = ~/.local/bin, /opt/homebrew/bin or /usr/local/bin
    paste = true         # paste into the frontmost app, then restore the clipboard; false only copies (pasting needs Accessibility)
    sounds = true        # a sound when recording starts, stops and fails
    sound_device = "AirPods"  # play the sounds on the first output whose name contains this; "default" or none connected = system output
    keep_open = true     # transcribe:record leaves the launcher open if it shows; false closes it
    caret_effect = true  # a turning hexagon, drawn by a shader over the screen, around the mouse pointer while recording and transcribing
    device = "builtin"   # the Mac's own microphone, so AirPods keep full quality; "default" = system input, or part of a device name
    warm_mic = true      # keep the microphone on between recordings: recording starts at once, with 0.3 s before the key; macOS shows the microphone in use
    placeholder = "search transcriptions"
    # Words the transcription bends toward: names and terms it would mishear. A second model listens for
    # each one and fixes what sounds like it ("Telphibious" → "Talthybius"), then case, spaces and hyphens
    # ("stormy seas" → "StormySeas"). Real words that sound alike can be pulled too ("herder" → "Herdr").
    vocabulary = []      # e.g. ["Raymarch", "Talthybius", "Typst"]
    remove_fillers = true  # remove um, uh, er, ah, hmm and mm, with their comma or full stop; false keeps them
    cancel_key = "escape"  # while a record hotkey is held: stop and discard the recording; "" = none
    copy_key = "c"         # while a record hotkey is held: stop, transcribe and only copy the text, no paste; "" = none
    menu_bar_progress = true  # while a model downloads, show its progress in the menu bar; its menu lists the models

    # Shortcuts that open apps outside Raymarch are shown next to the app as key caps, so you learn them.
    # They are reminders only: Raymarch never registers them.
    [apps]
    # Window manager configs to import app shortcuts from (AeroSpace, skhd); missing files are skipped.
    import = [
      "~/.config/aerospace/aerospace.toml",
      "~/.aerospace.toml",
      "~/.config/skhd/skhdrc",
      "~/.skhdrc",
    ]

    # Extra or overriding shortcuts by app name, as listed in the launcher. Separate keys with spaces.
    [apps.shortcuts]
    # Safari = "⌥ W"

    """

    public static var standard: Config { try! parse("") }

    /// Parses user TOML layered over the defaults.
    /// The defaults never change, so they are parsed once rather than on every load.
    private static let parsedDefaults = Result { try TOMLParser.parse(defaultTOML) }

    public static func parse(_ text: String) throws -> Config {
        let defaults = try parsedDefaults.get()
        let user: [String: TOMLValue]
        do { user = try TOMLParser.parse(text) } catch let e as TOMLError { throw ConfigError(e.description) }
        return try Config(TOMLValue.merge(defaults, user))
    }

    public static func load(from url: URL) throws -> Config {
        try parse(try String(contentsOf: url, encoding: .utf8))
    }

    init(_ t: [String: TOMLValue]) throws {
        let root = TOMLValue.table(t)
        func get<T>(_ section: String?, _ key: String, _ f: (TOMLValue) -> T?) throws -> T {
            let node = section.map { root[$0]?[key] } ?? root[key]
            let name = section.map { "\($0).\(key)" } ?? key
            guard let node else { throw ConfigError("missing '\(name)'") }
            guard let v = f(node) else { throw ConfigError("'\(name)' has the wrong type") }
            return v
        }
        func strings(_ s: String, _ k: String) throws -> [String] {
            try get(s, k) { v -> [String]? in
                guard let a = v.array else { return nil }
                let strs = a.compactMap(\.string)
                return strs.count == a.count ? strs : nil
            }
        }
        func combos(_ k: String) throws -> [KeyCombo] { try strings("keybinds", k).map(KeyCombo.init(parsing:)) }
        func color(_ k: String) throws -> RGBA { try RGBA(hex: try get("appearance", k, \.string)) }
        func num(_ k: String) throws -> Double { try get("appearance", k, \.double) }

        hotkey = try KeyCombo(parsing: try get(nil, "hotkey", \.string))
        launchAtLogin = try get(nil, "launch_at_login", \.bool)
        liveReload = try get(nil, "live_reload", \.bool)
        closeOnFocusLoss = try get(nil, "close_on_focus_loss", \.bool)
        let accent = try color("accent")
        let symbols = try get("appearance", "symbols", \.string)
        let eyeRecording = try get("appearance", "eye_recording", \.string)
        let eyeSending = try get("appearance", "eye_sending", \.string)
        search = Search(
            paths: try strings("search", "paths"),
            maxDepth: try get("search", "max_depth", \.int),
            expanded: try get("search", "expanded", \.bool),
            rankByUsage: try get("search", "rank_by_usage", \.bool),
            agentsLast: try get("search", "agents_last", \.bool),
            keepQuery: try get("search", "keep_query", \.bool),
            linkAliases: try get("search", "link_aliases", \.bool),
            fallbacks: try strings("search", "fallbacks")
        )
        appearance = Appearance(
            width: try num("width"),
            height: try num("height"),
            topOffset: try num("top_offset"),
            rowHeight: try num("row_height"),
            padding: try num("padding"),
            font: try get("appearance", "font", \.string),
            fontSize: try num("font_size"),
            background: try color("background"),
            foreground: try color("foreground"),
            dimmed: try color("dimmed"),
            accent: accent,
            symbols: symbols.isEmpty ? accent : try RGBA(hex: symbols),
            working: try color("working"),
            selfModify: try color("self_modify"),
            finishedAgent: try color("finished_agent"),
            blockedAgent: try color("blocked_agent"),
            selection: try color("selection"),
            border: try color("border"),
            borderWidth: try num("border_width"),
            cornerRadius: try num("corner_radius"),
            glass: try get("appearance", "glass", \.bool),
            showIcons: try get("appearance", "show_icons", \.bool),
            eye: try get("appearance", "eye", \.bool),
            eyeRecording: eyeRecording.isEmpty ? nil : try RGBA(hex: eyeRecording),
            eyeSending: eyeSending.isEmpty ? nil : try RGBA(hex: eyeSending),
            footer: try get("appearance", "footer", \.bool),
            terminalFit: try get("appearance", "terminal_fit", \.bool),
            actionsMenu: try { () throws -> String in
                let side = try get("appearance", "actions_menu", \.string)
                guard side == "left" || side == "right" else {
                    throw ConfigError("appearance.actions_menu must be left or right, not '\(side)'")
                }
                return side
            }(),
            placeholder: try get("appearance", "placeholder", \.string)
        )
        keybinds = Keybinds(
            next: try combos("next"),
            previous: try combos("previous"),
            launch: try combos("launch"),
            close: try combos("close"),
            clear: try combos("clear"),
            back: try combos("back"),
            actions: try combos("actions"),
            setHotkey: try combos("set_hotkey"),
            quit: try combos("quit"),
            forceQuit: try combos("force_quit"),
            restart: try combos("restart"),
            zoomIn: try combos("zoom_in"),
            zoomOut: try combos("zoom_out"),
            zoomReset: try combos("zoom_reset"),
            scrollUp: try combos("scroll_up"),
            scrollDown: try combos("scroll_down"),
            toggleAgents: try combos("toggle_agents"),
            openInApp: try combos("open_in_app"),
            closeAgent: try combos("close_agent"),
            saveLink: try combos("save_link"),
            setAlias: try combos("set_alias")
        )
        func hotkeys(_ key: String) throws -> [String: KeyCombo] {
            try stringTable("hotkeys", key).filter { !$0.value.isEmpty }.mapValues(KeyCombo.init(parsing:))
        }
        let colorHotkey = try get("color_picker", "hotkey", \.string)
        let formatName = try get("color_picker", "format", \.string)
        guard let format = ColorFormat(rawValue: formatName.lowercased()) else {
            throw ConfigError("color_picker.format must be hex, rgb or hsl, not '\(formatName)'")
        }
        colorPicker = ColorPicker(
            hotkey: colorHotkey.isEmpty ? nil : try KeyCombo(parsing: colorHotkey),
            format: format,
            maxItems: max(1, try get("color_picker", "max_items", \.int)),
            placeholder: try get("color_picker", "placeholder", \.string)
        )
        func iconColor(_ k: String, _ fallback: RGBA) throws -> RGBA {
            let hex = try get("icon", k, \.string)
            return hex.isEmpty ? fallback : try RGBA(hex: hex)
        }
        func choice<T: RawRepresentable & CaseIterable>(_ k: String, _: T.Type) throws -> T where T.RawValue == String {
            let name = try get("icon", k, \.string)
            guard let v = T(rawValue: name.lowercased()) else {
                throw ConfigError("icon.\(k) must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")), not '\(name)'")
            }
            return v
        }
        icon = Icon(
            style: try choice("style", Icon.Style.self),
            shape: try choice("shape", Icon.Shape.self),
            background: try iconColor("background", appearance.background),
            foreground: try iconColor("foreground", appearance.foreground),
            accent: try iconColor("accent", appearance.accent)
        )
        func stringTable(_ section: String, _ key: String) throws -> [String: String] {
            try get(section, key) { v -> [String: String]? in
                guard let t = v.table else { return nil }
                let strs = t.compactMapValues(\.string)
                return strs.count == t.count ? strs : nil
            }
        }
        commandSymbols = try stringTable("commands", "symbols")
        appHotkeys = try hotkeys("apps")
        commandHotkeys = try hotkeys("commands")
        launcherHotkeys = try hotkeys("launcher")
        shortcutImports = try strings("apps", "import")
        var exts: [String: ExtensionSettings] = [:]
        for (id, value) in root["extensions"]?.table ?? [:] {
            guard let table = value.table else { throw ConfigError("'extensions.\(id)' must be a table") }
            exts[id] = ExtensionSettings(id: id, table: table)
        }
        extensions = exts
        appShortcuts = Swift.Dictionary(try stringTable("apps", "shortcuts").map { ($0.key.lowercased(), $0.value) },
                                        uniquingKeysWith: { a, _ in a })
    }
}

public enum ConfigLocation {
    public static var url: URL {
        let env = ProcessInfo.processInfo.environment
        let base = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return base.appendingPathComponent("raymarch/config.toml")
    }

    /// Writes the default config if none exists yet.
    @discardableResult
    public static func ensureExists() throws -> URL {
        let url = self.url
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Config.defaultTOML.write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }
}
