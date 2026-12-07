import AppKit
import RaymarchCore

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

extension NSColor {
    convenience init(_ c: RGBA) { self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a) }
}

extension Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.shift) { insert(.shift) }
    }
}

/// A row of the actions menu.
final class MenuRow: FlippedView {
    let label = NSTextField(labelWithString: "")
    let shortcut = KeycapsView()
}

final class LauncherPanel: NSPanel, NSTextFieldDelegate, NSWindowDelegate {
    private(set) var mode = PanelMode(name: "", placeholder: "", search: { _ in .empty })

    /// The config as written; `config` is this with the zoom applied to sizes.
    private var baseConfig: Config
    private var config: Config
    /// Scale for text, rows and padding, changed with the zoom keybinds and remembered between launches.
    private var zoom: Double = {
        let z = UserDefaults.standard.double(forKey: "zoom")
        return z > 0 ? z : 1
    }()
    private var font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    private let field = NSTextField()
    /// The search field's editor with macOS's typing aids off: autocomplete, inline predictions, Writing
    /// Tools and AutoFill each pop a window of their own over the field, which in this borderless panel
    /// shows up as a large blank rectangle.
    private lazy var searchEditor: NSTextView = {
        let editor = NSTextView()
        editor.isFieldEditor = true
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.enabledTextCheckingTypes = 0
        if #available(macOS 14.0, *) { editor.inlinePredictionType = .no }
        if #available(macOS 15.0, *) { editor.writingToolsBehavior = .none }
        return editor
    }()

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        if let object = object as? NSTextField, object === field { return searchEditor }
        return super.fieldEditor(createFlag, for: object)
    }
    /// Drawn behind the empty field instead of its own placeholder, which AppKit lays out with the
    /// default font's line metrics and so clips the top of larger fonts.
    private let placeholder = NSTextField(labelWithString: "")
    /// At the right of the search bar with appearance.eye on.
    private let eye = EyeView()
    private var rows: [RowView] = []
    private var style: RowStyle!
    /// Sits behind the selected row. Moving the selection moves this and draws nothing.
    private let selectionView = NSView()
    private let detailView = DetailView()
    private var results = PanelResults.empty
    /// The search text as last searched for. Asking the field for it makes it check with its editor each
    /// time, so everything but the search itself reads this.
    private(set) var query = ""
    /// The root search text when the panel last closed, for search.keep_query.
    private(set) var keptQuery = ""
    /// True when the user changed the search text since the panel opened; the clear keybind clears only then.
    private var queryEdited = false
    private var selected = 0
    /// Index of the first result shown; the visible rows are a window onto `results`.
    private var offset = 0
    private var keyMonitor: Any?
    /// Trackpad scroll distance not yet turned into whole rows.
    private var scrollRemainder: CGFloat = 0
    /// Symbols and ready-made images (color swatches) as pixels at icon size, made once each.
    private var symbolCache: [String: CGImage] = [:]
    private var readyImages: [ObjectIdentifier: (source: NSImage, pixels: CGImage)] = [:]
    /// Text metrics measured once per build rather than on every keystroke: the search field's and a
    /// row label's height, and the footer's.
    private var fieldHeight: CGFloat = 0
    private var rowLabelHeight: CGFloat = 0
    private var footerHeight: CGFloat = 0
    /// What the footer was last laid out for; while it holds, the footer is left alone.
    private struct FooterState: Equatable {
        struct Hint: Equatable {
            let title: String
            let keys: [String]
        }
        let height: CGFloat
        let status: String
        let hints: [Hint]
        let back: Bool
    }
    private var footerState: FooterState?
    /// The message in the footer.
    private var statusText = "" {
        didSet { if statusText != oldValue { status.stringValue = statusText } }
    }

    /// Hotkey plumbing, provided by the app delegate. Setting and removing return a message for the footer.
    var onSetHotkey: (HotkeyTarget, KeyCombo) -> String = { _, _ in "" }
    var onRemoveHotkey: (HotkeyTarget) -> String = { _ in "" }
    /// The toggle_agents keybind: shows or hides coding agents in the root search; returns a footer message.
    var onToggleAgents: () -> String = { "" }
    var hotkeyFor: (HotkeyTarget) -> KeyCombo? = { _ in nil }
    /// [hotkeys.launcher]: runs the command bound to the keys, if any; returns whether one ran.
    var onLauncherHotkey: (KeyCombo) -> Bool = { _ in false }
    /// Called with true when recording starts, so global hotkeys can be paused, and false when it ends.
    var onRecording: (Bool) -> Void = { _ in }

    private enum Overlay: Equatable {
        case none
        case actions
        case recording(HotkeyTarget, title: String)
    }
    private var overlay = Overlay.none
    private var menuSelected = 0
    /// Second line of the recorder popup: the prompt, or why the last keys were refused.
    private var recordingHint = "Press a shortcut"
    private let footer = FlippedView()
    private let footerLine = NSView()
    private let status = NSTextField(labelWithString: "")
    private let actionsLabel = NSTextField(labelWithString: "Actions")
    /// Shown at the footer's left in sub-views such as clipboard history: the close key goes back up.
    private let backKeys = KeycapsView()
    private let backLabel = NSTextField(labelWithString: "Back")
    private let actionsKeys = KeycapsView()
    /// Commands from the actions menu shown in the footer, left of "Actions", as many as fit.
    private var footerHints: [(label: NSTextField, keys: KeycapsView, run: () -> Void)] = []
    /// Every hint the footer has shown since it was built, by title and keys.
    private var hintViews: [String: (label: NSTextField, keys: KeycapsView)] = [:]
    private let actionsMenuView = FlippedView()
    private var menuRows: [MenuRow] = []
    private var statusClear: DispatchWorkItem?

    private struct MenuEntry {
        let title: String
        let keys: [String]
        /// Also offered in the footer; false for ones too obvious to hint, like Open.
        var inFooter = true
        let run: () -> Void
    }

    init(config: Config) {
        self.config = config
        self.baseConfig = config
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        delegate = self
        field.delegate = self
        apply(config: config)
    }

    override var canBecomeKey: Bool { true }

    /// Raymarch has no main menu, so the standard Edit menu key equivalents (⌘V, ⌘C, ⌘X, ⌘A, ⌘Z, ⇧⌘Z)
    /// reach nothing. Send their actions to the first responder here. Dictation apps such as Hex paste with ⌘V.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let action: Selector?
        switch (mods, key) {
        case (.command, "v"): action = #selector(NSText.paste(_:))
        case (.command, "c"): action = #selector(NSText.copy(_:))
        case (.command, "x"): action = #selector(NSText.cut(_:))
        case (.command, "a"): action = #selector(NSText.selectAll(_:))
        case (.command, "z"): action = Selector(("undo:"))
        case ([.command, .shift], "z"): action = Selector(("redo:"))
        default: action = nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Building

    func apply(config: Config) {
        baseConfig = config
        build(Self.zoomed(config, by: zoom))
        if isVisible { refocusAfterBuild() }
    }

    /// Rebuilding swaps the content view, which drops keyboard focus from the search field.
    private func refocusAfterBuild() {
        if selected >= offset + rows.count { offset = selected - rows.count + 1; refresh() }
        makeFirstResponder(field)
        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = NSColor(config.appearance.foreground)
            editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        }
    }

    /// Sizes scaled by the zoom; the window keeps its configured width and height, so more or fewer rows fit.
    private static func zoomed(_ config: Config, by zoom: Double) -> Config {
        var c = config
        c.appearance.fontSize = (c.appearance.fontSize * zoom).rounded()
        c.appearance.rowHeight = (c.appearance.rowHeight * zoom).rounded()
        c.appearance.padding = (c.appearance.padding * zoom).rounded()
        return c
    }

    /// Changes the zoom by steps of 10% (0 resets it), rebuilding the panel in place.
    private func setZoom(_ step: Int) {
        let z = step == 0 ? 1 : min(2.5, max(0.5, ((zoom + Double(step) * 0.1) * 10).rounded() / 10))
        guard z != zoom else { return }
        zoom = z
        UserDefaults.standard.set(z, forKey: "zoom")
        build(Self.zoomed(baseConfig, by: zoom))
        refocusAfterBuild()
        showStatus("Zoom \(Int((z * 100).rounded()))%")
    }

    private func build(_ config: Config) {
        self.config = config
        symbolCache = [:]
        readyImages = [:]
        let a = config.appearance
        font = a.font.isEmpty ? NSFont.systemFont(ofSize: a.fontSize)
            : NSFont(name: a.font, size: a.fontSize) ?? NSFont.systemFont(ofSize: a.fontSize)

        let root = FlippedView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(a.background).cgColor
        root.layer?.cornerRadius = a.cornerRadius
        root.layer?.masksToBounds = true
        root.layer?.borderWidth = a.borderWidth
        root.layer?.borderColor = NSColor(a.border).cgColor
        if a.glass { addGlass(to: root, a) }

        field.removeFromSuperview()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.isAutomaticTextCompletionEnabled = false
        field.contentType = nil
        if #available(macOS 15.2, *) { field.allowsWritingTools = false }
        let searchFont = NSFont(descriptor: font.fontDescriptor, size: (a.fontSize * 1.15).rounded()) ?? font
        field.font = searchFont
        placeholder.removeFromSuperview()
        placeholder.font = searchFont
        placeholder.textColor = NSColor(a.dimmed)
        placeholder.lineBreakMode = .byTruncatingTail
        root.addSubview(placeholder)
        field.textColor = NSColor(a.foreground)
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        fieldHeight = ceil(field.intrinsicContentSize.height)
        rowLabelHeight = Self.lineHeight(font)
        setPlaceholder()
        root.addSubview(field)
        let pad = a.padding
        var fieldWidth = a.width - pad * 3
        eye.removeFromSuperview()
        if a.eye {
            let eh = (fieldHeight * 0.9).rounded(), ew = (eh * EyeView.aspect).rounded()
            // In line with the text: the eye's middle is at the middle of the lowercase letters.
            let mid = headerInset + searchFont.ascender - searchFont.xHeight / 2
            eye.frame = NSRect(x: a.width - pad * 2 - ew, y: (mid - eh / 2).rounded(), width: ew, height: eh)
            eye.style(color: NSColor(a.dimmed), hole: NSColor(a.background).withAlphaComponent(1),
                      recording: a.eyeRecording.map { NSColor($0) }, sending: a.eyeSending.map { NSColor($0) })
            root.addSubview(eye)
            fieldWidth -= ew + pad
        }
        eye.setActive(a.eye && isVisible)
        field.frame = NSRect(x: pad * 1.5, y: headerInset, width: fieldWidth, height: fieldHeight)
        placeholder.frame = field.frame.insetBy(dx: 2, dy: 0)

        // The footer's height decides how many rows fit, so it is measured first.
        buildFooter(in: root, font: font)

        selectionView.removeFromSuperview()
        selectionView.wantsLayer = true
        selectionView.layer?.backgroundColor = NSColor(a.selection).cgColor
        selectionView.layer?.cornerRadius = min(8, a.cornerRadius)
        selectionView.isHidden = true
        root.addSubview(selectionView)

        // One view per row that fits. They are shuffled between these slots as the list changes (see place).
        let style = RowStyle(a, font: font, titleHeight: rowLabelHeight)
        self.style = style
        rows = (0..<rowCapacity).map { i in
            let row = RowView(style: style)
            row.frame = NSRect(x: pad, y: headerHeight + Double(i) * a.rowHeight, width: a.width - pad * 2, height: a.rowHeight)
            row.isHidden = true
            root.addSubview(row)
            return row
        }
        detailView.removeFromSuperview()
        detailView.style(a, font: font)
        detailView.isHidden = true
        root.addSubview(detailView)
        buildMenu(in: root, font: font)
        contentView = root
        refresh()
    }

    /// Puts liquid glass (an NSVisualEffectView blur before macOS 26) behind every other view of `root`,
    /// tinted with background at half its alpha, in place of the flat background.
    private func addGlass(to root: NSView, _ a: Config.Appearance) {
        let bg = a.background
        root.layer?.backgroundColor = NSColor.clear.cgColor
        root.appearance = NSAppearance(named: 0.299 * bg.r + 0.587 * bg.g + 0.114 * bg.b < 0.5 ? .darkAqua : .aqua)
        let glass: NSView
        if #available(macOS 26, *) {
            let g = NSGlassEffectView()
            g.cornerRadius = a.cornerRadius
            g.tintColor = NSColor(bg).withAlphaComponent(bg.a * 0.5)
            glass = g
        } else {
            let v = NSVisualEffectView()
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            glass = v
        }
        glass.frame = root.bounds
        glass.autoresizingMask = [.width, .height]
        root.addSubview(glass, positioned: .below, relativeTo: nil)
    }

    /// Height of one line of text in `font`, as a label lays it out.
    static func lineHeight(_ font: NSFont) -> CGFloat {
        let probe = NSTextField(labelWithString: "Ag")
        probe.font = font
        return ceil(probe.intrinsicContentSize.height)
    }

    private func smallFont(_ scale: CGFloat) -> NSFont {
        NSFont(descriptor: font.fontDescriptor, size: config.appearance.fontSize * scale) ?? font
    }

    private func buildFooter(in root: NSView, font: NSFont) {
        let a = config.appearance
        footer.subviews.forEach { $0.removeFromSuperview() }
        footerHints = []
        hintViews = [:]
        footerState = nil
        footerLine.wantsLayer = true
        footerLine.layer?.backgroundColor = NSColor(a.border).cgColor
        status.font = smallFont(0.8)
        status.textColor = NSColor(a.dimmed)
        status.lineBreakMode = .byTruncatingTail
        actionsLabel.font = smallFont(0.8)
        actionsLabel.textColor = NSColor(a.foreground)
        actionsKeys.font = smallFont(0.7)
        actionsKeys.textColor = NSColor(a.foreground)
        actionsKeys.borderColor = NSColor(a.dimmed)
        actionsKeys.keys = config.keybinds.actions.first?.symbols ?? []
        backLabel.font = smallFont(0.8)
        backLabel.textColor = NSColor(a.dimmed)
        backKeys.font = smallFont(0.7)
        backKeys.textColor = NSColor(a.dimmed)
        backKeys.borderColor = NSColor(a.dimmed)
        backKeys.keys = config.keybinds.close.first?.symbols ?? ["esc"]
        for v in [footerLine, status, actionsLabel, actionsKeys, backKeys, backLabel] { footer.addSubview(v) }
        footer.isHidden = !a.footer
        root.addSubview(footer)
        footerHeight = !a.footer ? 0
            : max(ceil(actionsKeys.intrinsicContentSize.height), ceil(actionsLabel.intrinsicContentSize.height)) + headerInset * 2
    }

    private func buildMenu(in root: NSView, font: NSFont) {
        let a = config.appearance
        actionsMenuView.subviews.forEach { $0.removeFromSuperview() }
        actionsMenuView.wantsLayer = true
        actionsMenuView.layer?.backgroundColor = NSColor(a.background).cgColor
        actionsMenuView.layer?.borderColor = NSColor(a.border).cgColor
        actionsMenuView.layer?.borderWidth = max(1, a.borderWidth)
        actionsMenuView.layer?.cornerRadius = min(10, a.cornerRadius)
        menuRows = (0..<7).map { _ in
            let row = MenuRow()
            row.wantsLayer = true
            row.layer?.cornerRadius = min(6, a.cornerRadius)
            row.label.font = smallFont(0.9)
            row.label.textColor = NSColor(a.foreground)
            row.shortcut.font = smallFont(0.7)
            row.shortcut.textColor = NSColor(a.foreground)
            row.shortcut.borderColor = NSColor(a.dimmed)
            row.addSubview(row.label)
            row.addSubview(row.shortcut)
            actionsMenuView.addSubview(row)
            return row
        }
        actionsMenuView.isHidden = true
        root.addSubview(actionsMenuView)
    }

    /// Space above and below the search field; the footer uses the same around its contents.
    private var headerInset: CGFloat {
        ((headerHeight - fieldHeight) / 2).rounded()
    }

    /// The search field's band: at least a row tall, with a padding's worth of room above and below.
    private var headerHeight: CGFloat {
        let a = config.appearance
        return max(a.rowHeight, fieldHeight) + a.padding * 2
    }

    private func layoutFooter(height: CGFloat) {
        let a = config.appearance, pad = a.padding, fh = footerHeight
        guard a.footer else { return }
        // Menu commands are offered right to left before "Actions" in menu order, while they fit. Moving
        // the selection mostly leaves the same ones: then the footer stays as it is and takes the new actions.
        let shownEntries = overlay == .none ? menuEntries.filter(\.inFooter) : []
        let state = FooterState(height: height, status: statusText,
                                hints: shownEntries.map { FooterState.Hint(title: $0.title, keys: $0.keys) },
                                back: mode.onClose != nil)
        if state == footerState {
            for i in footerHints.indices { footerHints[i].run = shownEntries[i].run }
            return
        }
        footerState = state
        footer.frame = NSRect(x: 0, y: height - fh, width: a.width, height: fh)
        footerLine.frame = NSRect(x: 0, y: 0, width: a.width, height: 1)
        let keys = actionsKeys.intrinsicContentSize
        actionsKeys.frame = NSRect(x: a.width - pad * 1.5 - ceil(keys.width), y: ((fh - keys.height) / 2).rounded(),
                                   width: ceil(keys.width), height: ceil(keys.height))
        let label = actionsLabel.intrinsicContentSize
        actionsLabel.frame = NSRect(x: actionsKeys.frame.minX - pad - ceil(label.width), y: ((fh - label.height) / 2).rounded(),
                                    width: ceil(label.width), height: ceil(label.height))
        // In a sub-view the close key's caps and "Back" lead on the left.
        var left = pad * 1.5
        backKeys.isHidden = !state.back
        backLabel.isHidden = !state.back
        if state.back {
            let ks = backKeys.intrinsicContentSize, ls = backLabel.intrinsicContentSize
            backKeys.frame = NSRect(x: left, y: ((fh - ks.height) / 2).rounded(), width: ceil(ks.width), height: ceil(ks.height))
            backLabel.frame = NSRect(x: backKeys.frame.maxX + pad, y: ((fh - ls.height) / 2).rounded(),
                                     width: ceil(ls.width) + 2, height: ceil(ls.height))
            left = backLabel.frame.maxX + pad * 2
        }
        // A status message keeps the room it needs (up to half the footer); it truncates past that.
        let statusWidth = statusText.isEmpty ? 0 : min(ceil(status.intrinsicContentSize.width), a.width / 2)
        let leftLimit = left + (statusWidth > 0 ? statusWidth + pad * 2 : 0)
        let available = actionsLabel.frame.minX - pad * 2 - leftLimit
        footerHints.forEach { $0.label.isHidden = true; $0.keys.isHidden = true }
        footerHints = []
        var groups: [(NSTextField, KeycapsView, CGFloat, () -> Void)] = []
        var used: CGFloat = 0
        for entry in shownEntries {
            // A hint's views are made once and kept in the footer, hidden while it isn't offered.
            let name = entry.title + "\u{1}" + entry.keys.joined(separator: "\u{1}")
            let (label, caps) = hintViews[name] ?? {
                let label = NSTextField(labelWithString: entry.title)
                label.font = actionsLabel.font
                label.textColor = NSColor(a.foreground)
                label.sizeToFit()
                label.frame.size.width = ceil(label.frame.width) + 2 // labels clip their last glyph at the exact width
                let caps = KeycapsView()
                caps.font = actionsKeys.font
                caps.textColor = actionsKeys.textColor
                caps.borderColor = actionsKeys.borderColor
                caps.keys = entry.keys
                label.isHidden = true
                caps.isHidden = true
                footer.addSubview(label)
                footer.addSubview(caps)
                hintViews[name] = (label, caps)
                return (label, caps)
            }()
            let w = label.frame.width + (entry.keys.isEmpty ? 0 : pad + ceil(caps.intrinsicContentSize.width))
            guard used + w + (groups.isEmpty ? 0 : pad * 2) <= available else { break }
            used += w + (groups.isEmpty ? 0 : pad * 2)
            groups.append((label, caps, w, entry.run))
        }
        var right = actionsLabel.frame.minX - pad * 2
        for (label, caps, w, run) in groups.reversed() {
            let x = right - w
            let ls = label.frame.size, ks = caps.intrinsicContentSize
            label.frame = NSRect(x: x, y: ((fh - ls.height) / 2).rounded(), width: ls.width, height: ceil(ls.height))
            caps.frame = NSRect(x: label.frame.maxX + pad, y: ((fh - ks.height) / 2).rounded(),
                                width: ceil(ks.width), height: ceil(ks.height))
            caps.isHidden = caps.keys.isEmpty
            label.isHidden = false
            footerHints.insert((label, caps, run), at: 0)
            right = x - pad * 2
        }
        let sh = ceil(status.intrinsicContentSize.height)
        status.frame = NSRect(x: left, y: ((fh - sh) / 2).rounded(),
                              width: max(0, right - left), height: sh)
    }

    private func layoutMenu(height: CGFloat) {
        if overlay == .none {
            if !actionsMenuView.isHidden { actionsMenuView.isHidden = true }
            return
        }
        let a = config.appearance, pad = a.padding
        // The same popup shows the actions, or the recorder while a hotkey is being set.
        let entries: [MenuEntry]
        var recording = false
        switch overlay {
        case .actions: entries = menuEntries
        case .recording(_, let title):
            recording = true
            entries = [MenuEntry(title: "Hotkey for \(title)", keys: []) {},
                       MenuEntry(title: recordingHint, keys: config.keybinds.close.first?.symbols ?? []) {}]
        case .none: entries = []
        }
        actionsMenuView.isHidden = entries.isEmpty
        guard !entries.isEmpty else { return }
        menuSelected = min(menuSelected, entries.count - 1)
        let rowH = a.rowHeight, width = min(320, a.width - pad * 2)
        let menuH = CGFloat(entries.count) * rowH + pad
        let x = a.actionsMenu == "right" ? a.width - pad - width : pad
        actionsMenuView.frame = NSRect(x: x, y: height - footerHeight - pad / 2 - menuH, width: width, height: menuH)
        for (i, row) in menuRows.enumerated() {
            row.isHidden = i >= entries.count
            guard i < entries.count else { continue }
            row.frame = NSRect(x: pad / 2, y: pad / 2 + CGFloat(i) * rowH, width: width - pad, height: rowH)
            row.label.stringValue = entries[i].title
            row.label.textColor = NSColor(recording && i == 1 ? a.accent : a.foreground)
            row.shortcut.keys = entries[i].keys
            row.shortcut.isHidden = entries[i].keys.isEmpty
            let keys = row.shortcut.intrinsicContentSize
            row.shortcut.frame = NSRect(x: row.frame.width - pad - ceil(keys.width), y: ((rowH - keys.height) / 2).rounded(),
                                        width: ceil(keys.width), height: ceil(keys.height))
            let lh = ceil(row.label.intrinsicContentSize.height)
            row.label.frame = NSRect(x: pad, y: ((rowH - lh) / 2).rounded(),
                                     width: max(0, row.shortcut.frame.minX - pad * 2), height: lh)
            row.layer?.backgroundColor = !recording && i == menuSelected ? NSColor(a.selection).cgColor : NSColor.clear.cgColor
        }
    }

    /// What the actions menu offers for the selected item.
    private var menuEntries: [MenuEntry] {
        guard selected < results.count else { return [] }
        let item = results[selected]
        var entries = [MenuEntry(title: "Open", keys: config.keybinds.launch.first?.symbols ?? [], inFooter: false) {
            [unowned self] in
            overlay = .none
            launchSelected()
        }]
        if let target = item.hotkeyTarget {
            // An app's footer shows only Actions; its actions are all in the menu.
            entries.append(MenuEntry(title: "Set Hotkey", keys: config.keybinds.setHotkey.first?.symbols ?? [],
                                     inFooter: item.quit == nil) {
                [unowned self] in startRecording(target, title: item.title)
            })
            if hotkeyFor(target) != nil {
                entries.append(MenuEntry(title: "Remove Hotkey", keys: [], inFooter: false) { [unowned self] in
                    overlay = .none
                    showStatus(onRemoveHotkey(target))
                })
            }
        }
        if let close = item.closeAgent {
            entries.append(MenuEntry(title: close.title, keys: config.keybinds.closeAgent.first?.symbols ?? [], inFooter: false) {
                [unowned self] in
                overlay = .none
                close.run()
            })
        }
        if let save = item.saveLink {
            entries.append(MenuEntry(title: save.title, keys: config.keybinds.saveLink.first?.symbols ?? []) {
                [unowned self] in saveLinkSelected()
            })
        }
        if let alias = item.setAlias {
            entries.append(MenuEntry(title: "Set Alias", keys: config.keybinds.setAlias.first?.symbols ?? []) {
                [unowned self] in
                overlay = .none
                alias()
            })
        }
        if let open = item.openInApp {
            entries.append(MenuEntry(title: open.title, keys: config.keybinds.openInApp.first?.symbols ?? [], inFooter: false) {
                [unowned self] in
                overlay = .none
                dismiss(restoreFocus: false)
                open.run()
            })
        }
        if item.quit != nil, item.isRunning() {
            entries.append(MenuEntry(title: "Quit", keys: config.keybinds.quit.first?.symbols ?? [], inFooter: false) {
                [unowned self] in control(.quit)
            })
            entries.append(MenuEntry(title: "Force Quit", keys: config.keybinds.forceQuit.first?.symbols ?? [], inFooter: false) {
                [unowned self] in control(.forceQuit)
            })
            entries.append(MenuEntry(title: "Restart", keys: config.keybinds.restart.first?.symbols ?? [], inFooter: false) {
                [unowned self] in control(.restart)
            })
        }
        return entries
    }

    /// Saves or removes the selected web address, then searches again so the list shows the change.
    private func saveLinkSelected() {
        overlay = .none
        guard selected < results.count, let save = results[selected].saveLink else { return }
        let message = save.run()
        let (keptSelected, keptOffset) = (selected, offset)
        requery()
        if results.count > 0 {
            selected = min(keptSelected, results.count - 1)
            offset = min(keptOffset, selected)
            refresh()
        }
        showStatus(message)
    }

    /// Quits or restarts the selected app, keeping the panel open to show the result.
    private func control(_ how: AppControl) {
        overlay = .none
        guard selected < results.count, let quit = results[selected].quit else { return }
        showStatus(quit(how))
        refresh()
    }

    private func appControl(for combo: KeyCombo) -> AppControl? {
        let k = config.keybinds
        if k.forceQuit.contains(combo) { return .forceQuit }
        if k.quit.contains(combo) { return .quit }
        if k.restart.contains(combo) { return .restart }
        return nil
    }

    // MARK: Hotkeys and messages

    /// Gets the hidden panel ready for its next opening: searches, lays out and draws `mode` with nothing
    /// typed. Opening it then finds every row already drawn and only has to put the window on screen.
    func prewarm(_ mode: PanelMode, query: String = "") {
        guard !isVisible else { return }
        self.mode = mode
        setPlaceholder()
        if self.query != query || field.stringValue != query { field.stringValue = query }
        self.query = query
        results = mode.search(query)
        selected = 0
        offset = 0
        scrollRemainder = 0
        overlay = .none
        statusText = ""
        refresh()
        // A hidden window lays out and draws nothing by itself, so it is told to.
        contentView?.layoutSubtreeIfNeeded()
        for row in rows where !row.isHidden { row.drawIfStale() }
    }

    /// Lays the panel out off screen without taking keyboard focus, for --snapshot: rendering it
    /// must never steal what the user is typing elsewhere.
    func preview(_ mode: PanelMode, query: String = "", actions: Bool = false, record: Bool = false) {
        self.mode = mode
        setPlaceholder()
        field.stringValue = query
        self.query = query
        results = mode.search(query)
        selected = 0
        offset = 0
        overlay = .none
        // As when presenting, a panel already this size keeps it, along with what is drawn in it.
        let target = NSRect(x: -20000, y: -20000, width: config.appearance.width, height: max(1, frame.height))
        if target != frame { setFrame(target, display: false) }
        if actions && !results.isEmpty { overlay = .actions }
        if record, let item = results.first, let target = item.hotkeyTarget {
            overlay = .recording(target, title: item.title)
            recordingHint = "Press a shortcut"
        }
        refresh()
        orderFrontRegardless()
    }

    /// Starts recording a hotkey for the selected item, as the set_hotkey keybind does.
    func recordHotkeyForSelected() { recordSelected() }

    /// Opens the actions menu for the selected item, as the actions keybind does.
    func openActions() {
        guard !results.isEmpty else { return }
        overlay = .actions
        menuSelected = 0
        refresh()
    }

    private func startRecording(_ target: HotkeyTarget, title: String) {
        overlay = .recording(target, title: title)
        onRecording(true)
        recordingHint = "Press a shortcut"
        showStatus("")
        refresh()
    }

    private func recordSelected() {
        guard selected < results.count else { return }
        let item = results[selected]
        guard let target = item.hotkeyTarget else { showStatus("\(item.title) can't have a hotkey"); return }
        startRecording(target, title: item.title)
    }

    private func finishRecording(_ message: String) {
        overlay = .none
        onRecording(false)
        showStatus(message)
        refresh()
    }

    /// Shows a message in the footer; it clears itself after a few seconds unless sticky.
    private func showStatus(_ text: String, sticky: Bool = false, accent: Bool = false) {
        statusClear?.cancel()
        statusText = text
        status.textColor = NSColor(accent ? config.appearance.accent : config.appearance.dimmed)
        layoutFooter(height: frame.height)
        guard !sticky, !text.isEmpty else { return }
        let clear = DispatchWorkItem { [weak self] in self?.statusText = "" }
        statusClear = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: clear)
    }

    /// Places everything that moves when the results change: the footer, the menu and the window's height.
    private func layoutContents(shown: Int) {
        let a = config.appearance
        let typed = !query.isEmpty
        if placeholder.isHidden != typed { placeholder.isHidden = typed }
        // An expanded launcher keeps its full height so it doesn't jump while typing.
        let height = config.search.expanded || mode.showsDetail ? a.height
            : headerHeight + (shown > 0 ? Double(shown) * a.rowHeight + a.padding : 0) + footerHeight
        layoutFooter(height: height)
        layoutMenu(height: height)

        // Keep the top edge fixed while the panel grows and shrinks.
        let top = frame.maxY
        let target = NSRect(x: frame.minX, y: top - height, width: a.width, height: height)
        if target != frame {
            setFrame(target, display: true)
            invalidateShadow()
        }
    }

    private func refresh() {
        let a = config.appearance
        let shown = mode.showsDetail && mode.detailOnly ? 0 : visibleCount
        let scale = backingScaleFactor, points = Self.iconPoints(config), space = pixelSpace
        // One column for the kind labels, as wide as the widest one showing, so key caps line up.
        var kindColumn: CGFloat = 0
        for i in 0..<shown {
            if let kind = results[offset + i].kind, !kind.standalone { kindColumn = max(kindColumn, style.kindWidth(kind.label)) }
        }
        var wanted: [RowContent] = []
        wanted.reserveCapacity(shown)
        let ownKindLimit = ((a.width - a.padding * 2) * 0.55).rounded()
        // A long folder of an agent does not take the row from the titles.
        kindColumn = min(kindColumn, ownKindLimit)
        for i in 0..<shown {
            let item = results[offset + i]
            var content = RowContent(title: item.title, keys: item.shortcut ?? [], busy: item.busy)
            content.working = item.working
            content.selfModify = item.selfModify
            content.finishedAgent = item.finishedAgent
            content.blockedAgent = item.blockedAgent
            if a.showIcons, let badge = item.shortcutBadge, content.keys.count > 0 {
                content.badge = IconCache.shared.icon(for: badge, points: style.caps.capHeight, scale: scale, space: space)
            }
            if let kind = item.kind {
                content.kind = kind.label
                content.kindAccent = item.quit != nil && item.isRunning()
                content.kindWidth = kind.standalone ? min(style.kindWidth(kind.label), ownKindLimit) : kindColumn
            }
            if !a.showIcons {
                content.image = nil
            } else if let path = item.iconPath {
                content.image = IconCache.shared.icon(for: path, points: points, scale: scale, space: space)
            } else if let ready = item.image {
                content.image = pixels(of: ready)
            } else {
                content.image = item.symbol.flatMap(symbolImage(_:))
            }
            wanted.append(content)
        }
        if (0..<shown).contains(where: { rows[$0].content != wanted[$0] || rows[$0].frame.width != listWidth }) { place(wanted) }
        for (i, row) in rows.enumerated() where row.isHidden != (i >= shown) { row.isHidden = i >= shown }
        let selectedRow = selected - offset
        if selectedRow >= 0 && selectedRow < shown {
            let frame = rows[selectedRow].frame
            if selectionView.frame != frame { selectionView.frame = frame }
            if selectionView.isHidden { selectionView.isHidden = false }
        } else if !selectionView.isHidden {
            selectionView.isHidden = true
        }
        layoutContents(shown: shown)
        layoutDetail()
    }

    /// Puts the wanted contents on screen drawing as little as possible. A row already showing what a
    /// slot wants is moved there as it is, so scrolling by a row, or typing a letter that keeps most of
    /// the list, slides drawn rows about and draws only the new ones.
    private func place(_ wanted: [RowContent]) {
        var slots = [RowView?](repeating: nil, count: rows.count)
        var taken = [Bool](repeating: false, count: rows.count)
        for i in wanted.indices where rows[i].content == wanted[i] {
            slots[i] = rows[i]
            taken[i] = true
        }
        for i in wanted.indices where slots[i] == nil {
            guard let j = rows.indices.first(where: { !taken[$0] && rows[$0].content == wanted[i] }) else { continue }
            slots[i] = rows[j]
            taken[j] = true
        }
        // Whatever is left is drawn afresh, on the rows nothing claimed.
        var spare = rows.indices.lazy.filter { !taken[$0] }.makeIterator()
        for i in slots.indices where slots[i] == nil {
            guard let j = spare.next() else { break }
            slots[i] = rows[j]
            taken[j] = true
        }
        rows = slots.compactMap { $0 }
        let a = config.appearance
        for (i, row) in rows.enumerated() {
            let y = headerHeight + Double(i) * a.rowHeight
            if row.frame.minY != y { row.setFrameOrigin(NSPoint(x: a.padding, y: y)) }
            if row.frame.width != listWidth { row.setFrameSize(NSSize(width: listWidth, height: a.rowHeight)) }
            if i < wanted.count { row.show(wanted[i]) }
        }
    }

    private var visibleCount: Int { min(rows.count, max(0, results.count - offset)) }

    /// Width of the result rows: the whole panel, or the left part beside a detail pane.
    private var listWidth: CGFloat {
        let a = config.appearance
        return mode.showsDetail ? (a.width * 0.4).rounded() : a.width - a.padding * 2
    }

    /// Shows the selected item's detail beside the list, in modes that have one.
    private func layoutDetail() {
        guard mode.showsDetail, overlay == .none || overlay == .actions else { detailView.show(nil); return }
        let a = config.appearance
        let x = mode.detailOnly ? 0 : a.padding * 1.5 + listWidth
        let frame = NSRect(x: x, y: headerHeight, width: a.width - x, height: a.height - headerHeight - footerHeight)
        if detailView.frame != frame { detailView.frame = frame; detailView.show(nil) }
        detailView.show(selected < results.count ? results[selected].detail?() : nil)
    }

    /// How many rows fit below the search field within the configured height.
    private var rowCapacity: Int {
        let a = config.appearance
        return max(1, Int((a.height - headerHeight - footerHeight) / a.rowHeight))
    }

    /// Icon edge length in points, shared with the app delegate's preloading.
    static func iconPoints(_ config: Config) -> CGFloat { config.appearance.rowHeight * 0.75 }

    /// The color space rows are drawn in: the window's, so what they draw reaches the screen unconverted.
    var pixelSpace: CGColorSpace { colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)! }

    /// Raymarch's own logo (`[icon]`) for "raymarch", an SF Symbol if the text names one, otherwise the
    /// text itself drawn centered. Either is drawn once
    /// into pixels at the icon's size, so a row showing it copies them instead of filling the symbol's
    /// outline again.
    private func symbolImage(_ symbol: String) -> CGImage? {
        if let cached = symbolCache[symbol] { return cached }
        let size = Self.iconPoints(config)
        let color = NSColor(config.appearance.symbols)
        let source: NSImage
        if symbol == "raymarch" {
            source = NSImage(cgImage: AppIcon.image(config.icon, pixels: 256), size: NSSize(width: size, height: size))
        } else if let sf = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size * 0.7, weight: .regular)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))) {
            source = sf
        } else {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont(descriptor: font.fontDescriptor, size: size * 0.75) ?? font, .foregroundColor: color,
            ]
            let text = NSAttributedString(string: symbol, attributes: attrs)
            source = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
                let t = text.size()
                text.draw(at: NSPoint(x: rect.midX - t.width / 2, y: rect.midY - t.height / 2))
                return true
            }
        }
        let image = rasterized(source, points: size)
        symbolCache[symbol] = image
        return image
    }

    /// A ready-made image as pixels; the image is kept with them so the same one is found again.
    private func pixels(of image: NSImage) -> CGImage? {
        if let hit = readyImages[ObjectIdentifier(image)] { return hit.pixels }
        guard let made = rasterized(image, points: Self.iconPoints(config)) else { return nil }
        if readyImages.count >= 256 { readyImages = [:] }
        readyImages[ObjectIdentifier(image)] = (image, made)
        return made
    }

    /// The image fitted to a square of `points`, keeping its proportions, as pixels for this window.
    private func rasterized(_ source: NSImage, points: CGFloat) -> CGImage? {
        let scale = backingScaleFactor, s = source.size
        guard s.width > 0, s.height > 0 else { return nil }
        return IconCache.bitmap(px: Int((points * scale).rounded()), space: pixelSpace) { ctx in
            ctx.scaleBy(x: scale, y: scale)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            let k = min(points / s.width, points / s.height)
            source.draw(in: NSRect(x: (points - s.width * k) / 2, y: (points - s.height * k) / 2, width: s.width * k, height: s.height * k))
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Another screen has another scale and color space: what was drawn for the last one is made again.
    func windowDidChangeBackingProperties(_ notification: Notification) {
        symbolCache = [:]
        readyImages = [:]
        if contentView != nil { refresh() }
    }

    private func setPlaceholder() {
        let text = mode.placeholder.isEmpty ? config.appearance.placeholder : mode.placeholder
        if placeholder.stringValue != text { placeholder.stringValue = text }
    }

    // MARK: Showing

    /// Shows the panel in `mode`, starting with `query` typed (and selected, so typing replaces it).
    /// `selectQuery` false leaves the caret after a prefilled query instead, e.g. "brew install ".
    func present(_ mode: PanelMode, query: String = "", selectQuery: Bool = true) {
        self.mode = mode
        setPlaceholder()
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        // A panel got ready while hidden already has this text, and its editor is left alone.
        if self.query != query { field.stringValue = query }
        self.query = query
        queryEdited = false
        results = mode.search(query)
        selected = 0
        offset = 0
        scrollRemainder = 0
        overlay = .none
        statusText = ""
        if let f = screen?.frame {
            // Same spot as Raycast: centered horizontally, top edge a fixed distance below the screen top.
            // Opening where it last was moves nothing, so the window keeps its size and its drawn contents.
            let top = f.maxY - config.appearance.topOffset, width = config.appearance.width
            let x = (f.midX - width / 2).rounded(), height = max(1, frame.height)
            let target = NSRect(x: x, y: top - height, width: width, height: height)
            if target != frame { setFrame(target, display: false) }
        }
        refresh()
        if !isVisible {
            let front = NSWorkspace.shared.frontmostApplication
            previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
            onVisibilityChange(true)
            watchApps(true)
        }
        makeKeyAndOrderFront(nil)
        eye.setActive(config.appearance.eye)
        // Raymarch becomes the frontmost app while the panel is open. Dictation apps such as Hex send
        // their paste (⌘V) to the frontmost app, which would otherwise be the one behind the panel.
        // Closing hands focus back to that app.
        // macOS lets an app take activation only cooperatively, which a hotkey doesn't count as, so
        // Accessibility makes Raymarch frontmost when plain activation is refused.
        if !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
            if AXIsProcessTrusted() {
                let me = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
                AXUIElementSetAttributeValue(me, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                let front = NSWorkspace.shared.frontmostApplication
                NSLog("raymarch: frontmost after opening: \(front?.localizedName ?? "none")")
            }
        }
        makeFirstResponder(field)
        if selectQuery { field.currentEditor()?.selectAll(nil) }
        else { (field.currentEditor() as? NSTextView)?.selectedRange = NSRange(location: (query as NSString).length, length: 0) }
        (field.currentEditor() as? NSTextView)?.insertionPointColor = NSColor(config.appearance.foreground)
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self else { return e }
                return self.handle(e)
            }
        }
    }

    /// How many result rows have been drawn since launch, for --bench.
    static var rowsDrawn: Int { RowView.draws }

    /// Told when the panel opens (true) and closes (false).
    var onVisibilityChange: (Bool) -> Void = { _ in }

    /// Redraws while open when apps launch or quit, keeping running-app colors and Quit actions current.
    private func watchApps(_ on: Bool) {
        RunningApps.shared.onChange = on ? { [weak self] in if self?.isVisible == true { self?.refresh() } } : {}
    }

    /// True while a hotkey is being recorded, when every key press belongs to the recorder.
    var isRecordingHotkey: Bool { if case .recording = overlay { return true }; return false }

    /// The app that was in front when the panel opened; it gets keyboard focus back on close.
    private var previousApp: NSRunningApplication?

    /// Closes the panel. `restoreFocus` hands keyboard focus back to the app that was in front, so typing
    /// (or dictation) continues there; pass false when focus is deliberately moving elsewhere.
    func dismiss(restoreFocus: Bool = true) {
        let wasVisible = isVisible
        if wasVisible && mode.name == "apps" { keptQuery = query }
        if isVisible { onVisibilityChange(false); watchApps(false) }
        if case .recording = overlay { onRecording(false) }
        overlay = .none
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        eye.setActive(false)
        orderOut(nil)
        if wasVisible && restoreFocus, let app = previousApp { refocus(app) }
        previousApp = nil
    }

    /// Re-activates the app and makes its focused window key again. The panel made Raymarch the active
    /// app; Accessibility is what reliably gives the window key status back, with plain activation as
    /// the fallback.
    private func refocus(_ app: NSRunningApplication) {
        DispatchQueue.main.async { [weak self] in
            // The panel reopened (e.g. switching modes) or the app quit: leave focus alone.
            guard self?.isVisible != true, !app.isTerminated else { return }
            app.activate(options: [])
            guard AXIsProcessTrusted() else { return }
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetAttributeValue(ax, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            var window: CFTypeRef?
            if AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &window) == .success,
               let window, CFGetTypeID(window) == AXUIElementGetTypeID() {
                let w = window as! AXUIElement
                AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            }
        }
    }

    // Another window took key (a click elsewhere, a window manager switch): focus is already moving.
    func windowDidResignKey(_ notification: Notification) {
        if config.closeOnFocusLoss { dismiss(restoreFocus: false) }
    }

    /// Open but another window has focus: only with close_on_focus_loss off.
    var lostFocus: Bool { isVisible && !(isKeyWindow && NSApp.isActive) }

    /// Gives focus back to the open panel.
    func refocus() {
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if AXIsProcessTrusted() {
            let me = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
            AXUIElementSetAttributeValue(me, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }

    // MARK: Input

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard isKeyWindow else { return event }
        let combo = KeyCombo(keyCode: event.keyCode, modifiers: Modifiers(event.modifierFlags))
        let k = config.keybinds
        switch overlay {
        case .actions:
            let entries = menuEntries
            if k.next.contains(combo) { menuSelected = (menuSelected + 1) % max(1, entries.count); refresh() }
            else if k.previous.contains(combo) { menuSelected = (menuSelected - 1 + entries.count) % max(1, entries.count); refresh() }
            else if k.launch.contains(combo), menuSelected < entries.count { entries[menuSelected].run() }
            else if k.setHotkey.contains(combo) { recordSelected() }
            else if k.saveLink.contains(combo) { saveLinkSelected() }
            else if k.setAlias.contains(combo), selected < results.count, let alias = results[selected].setAlias { overlay = .none; alias() }
            else if let how = appControl(for: combo) { control(how) }
            else if k.close.contains(combo) || k.actions.contains(combo) { overlay = .none; refresh() }
            return nil
        case .recording(let target, let title):
            if k.close.contains(combo) { finishRecording("Cancelled") }
            else if combo.modifiers.isEmpty && !combo.isFunctionKey { recordingHint = "Add a modifier: ⌃ ⌥ ⇧ ⌘"; _ = title; refresh() }
            else if combo.configString == nil { recordingHint = "That key can't be used"; refresh() }
            else { finishRecording(onSetHotkey(target, combo)) }
            return nil
        case .none:
            break
        }
        if onLauncherHotkey(combo) { return nil }
        if k.clear.contains(combo), queryEdited, !query.isEmpty { queryEdited = false; setQuery("") }
        else if k.actions.contains(combo) {
            guard !results.isEmpty else { return nil }
            overlay = .actions
            menuSelected = 0
            refresh()
        }
        else if k.setHotkey.contains(combo) { recordSelected() }
        else if let how = appControl(for: combo), selected < results.count, results[selected].quit != nil {
            control(how)
        }
        else if k.zoomIn.contains(combo) { setZoom(1) }
        else if k.zoomOut.contains(combo) { setZoom(-1) }
        else if k.zoomReset.contains(combo) { setZoom(0) }
        else if k.toggleAgents.contains(combo) { showStatus(onToggleAgents()) }
        else if k.scrollUp.contains(combo) { if !scrollTerminalPage(1) { scrollThird(-1) } }
        else if k.scrollDown.contains(combo) { if !scrollTerminalPage(-1) { scrollThird(1) } }
        else if k.next.contains(combo) { move(1) }
        else if k.previous.contains(combo) { move(-1) }
        else if k.saveLink.contains(combo), selected < results.count, results[selected].saveLink != nil { saveLinkSelected() }
        else if k.setAlias.contains(combo), selected < results.count, let alias = results[selected].setAlias { alias() }
        else if k.closeAgent.contains(combo), selected < results.count, let close = results[selected].closeAgent {
            close.run()
        }
        else if k.openInApp.contains(combo), selected < results.count, let open = results[selected].openInApp {
            dismiss(restoreFocus: false)
            open.run()
        }
        else if k.launch.contains(combo) { launchSelected() }
        else if k.close.contains(combo) { if let back = mode.onClose { back() } else { dismiss() } }
        else if let n = Self.digits[combo.keyCode], combo.modifiers == .command { launchRow(n - 1) }
        else { return event }
        return nil
    }

    /// Key codes of the digits 1 to 9, to the digit.
    private static let digits: [UInt16: Int] = Swift.Dictionary(uniqueKeysWithValues: (1...9).map { (KeyCombo.keyCodes["\($0)"]!, $0) })

    /// Opens the row at `index` among those on screen, as ⌘1 to ⌘9 do.
    private func launchRow(_ index: Int) {
        guard index < visibleCount else { return }
        selected = offset + index
        launchSelected()
    }

    /// Moves the selection as the next and previous keybinds do.
    func moveSelection(_ delta: Int) { move(delta) }

    private func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selected = (selected + delta + results.count) % results.count
        if selected < offset { offset = selected }
        if selected >= offset + rows.count { offset = selected - rows.count + 1 }
        refresh()
    }

    /// Moves the list and the selection together by a third of the rows on screen, like vim's ctrl-u and
    /// ctrl-d; stops at the first and last entries instead of wrapping.
    private func scrollThird(_ direction: Int) {
        guard !results.isEmpty else { return }
        let step = max(1, rows.count / 3) * direction
        offset = min(max(0, results.count - rows.count), max(0, offset + step))
        selected = min(results.count - 1, max(0, selected + step))
        if selected < offset { offset = selected }
        if selected >= offset + rows.count { offset = selected - rows.count + 1 }
        refresh()
    }

    /// Where the panel is all an agent's terminal, scroll_up and scroll_down move it back or forward by half
    /// of what shows; false elsewhere.
    private func scrollTerminalPage(_ direction: Int) -> Bool {
        mode.detailOnly && detailView.scrollTerminal(direction * max(1, detailView.terminalRows / 2))
    }

    /// Scrolls the list by whole rows, stopping at the first and last entries.
    /// The selection stays on screen, so scrolling past it drags it along.
    /// Over a terminal preview, scrolls the terminal by whole lines instead.
    override func scrollWheel(with event: NSEvent) {
        if detailView.showsTerminal, let root = contentView,
           detailView.frame.contains(root.convert(event.locationInWindow, from: nil)) {
            let lines: Int
            if event.hasPreciseScrollingDeltas {
                scrollRemainder += event.scrollingDeltaY
                let step = detailView.terminalLineHeight
                lines = Int(scrollRemainder / step)
                scrollRemainder -= CGFloat(lines) * step
            } else {
                lines = event.scrollingDeltaY > 0 ? 3 : event.scrollingDeltaY < 0 ? -3 : 0
            }
            if lines != 0 { detailView.scrollTerminal(lines) }
            return
        }
        let maxOffset = max(0, results.count - rows.count)
        guard maxOffset > 0 else { return }
        let rowsMoved: Int
        if event.hasPreciseScrollingDeltas {
            scrollRemainder -= event.scrollingDeltaY
            let step = config.appearance.rowHeight
            rowsMoved = Int(scrollRemainder / step)
            scrollRemainder -= CGFloat(rowsMoved) * step
        } else {
            rowsMoved = event.scrollingDeltaY > 0 ? -1 : event.scrollingDeltaY < 0 ? 1 : 0
        }
        guard rowsMoved != 0 else { return }
        let newOffset = min(maxOffset, max(0, offset + rowsMoved))
        if newOffset == offset { scrollRemainder = 0; return }
        offset = newOffset
        selected = min(max(selected, offset), offset + rows.count - 1)
        refresh()
    }

    /// Clicking a row runs it.
    override func mouseDown(with event: NSEvent) {
        guard let root = contentView else { return super.mouseDown(with: event) }
        let point = root.convert(event.locationInWindow, from: nil)
        if overlay == .actions {
            let inMenu = actionsMenuView.convert(event.locationInWindow, from: nil)
            if let i = menuRows.indices.first(where: { !menuRows[$0].isHidden && menuRows[$0].frame.contains(inMenu) }) {
                let entries = menuEntries
                if i < entries.count { entries[i].run() }
            } else {
                overlay = .none
                refresh()
            }
            return
        }
        if case .recording = overlay { return }
        if footer.frame.contains(point) {
            let p = footer.convert(event.locationInWindow, from: nil)
            if !backLabel.isHidden, backKeys.frame.union(backLabel.frame).contains(p), let back = mode.onClose {
                back()
                return
            }
            if let hint = footerHints.first(where: { $0.label.frame.union($0.keys.frame).contains(p) }) {
                hint.run()
                return
            }
        }
        if footer.frame.contains(point), actionsLabel.frame.union(actionsKeys.frame).contains(footer.convert(event.locationInWindow, from: nil)) {
            guard !results.isEmpty else { return }
            overlay = .actions
            menuSelected = 0
            refresh()
            return
        }
        guard let i = rows.indices.first(where: { !rows[$0].isHidden && rows[$0].frame.contains(point) }) else {
            return super.mouseDown(with: event)
        }
        selected = offset + i
        launchSelected()
    }

    private func launchSelected() {
        guard selected < results.count else { return }
        let item = results[selected]
        if item.keepsOpen { item.action(); return }
        dismiss(restoreFocus: item.restoresFocus)
        item.action()
    }

    /// Re-runs the search for the current text in place, keeping the selection, e.g. when a status changes.
    func updateResults() {
        guard isVisible, overlay == .none else { return }
        let keep = selected
        query = field.stringValue
        results = mode.search(query)
        selected = min(keep, max(0, results.count - 1))
        refresh()
    }

    /// Re-runs the search for the current text keeping the selection where possible, e.g. after a config reload.
    func reloadResults() {
        let keep = selected
        query = field.stringValue
        results = mode.search(query)
        selected = min(keep, max(0, results.count - 1))
        offset = min(offset, selected)
        refresh()
        makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertionPointColor = NSColor(config.appearance.foreground)
    }

    func controlTextDidChange(_ obj: Notification) { queryEdited = true; requery() }

    /// Re-runs the search for the current text, e.g. after typing or a rescan.
    /// Replaces the search text and searches again, e.g. clearing a brew command once it starts.
    func setQuery(_ query: String) {
        field.stringValue = query
        requery()
    }

    func requery() {
        query = field.stringValue
        results = mode.search(query)
        selected = 0
        offset = 0
        refresh()
    }
}
