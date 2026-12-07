import AppKit
import RaymarchCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var config = Config.standard {
        didSet {
            appHotkeyIndex = [String: KeyCombo](config.appHotkeys.map { ($0.key.lowercased(), $0.value) },
                                        uniquingKeysWith: { first, _ in first })
            catalogStore = nil
            applyExtensions()
        }
    }
    /// [hotkeys.apps] keyed by lowercased app name, so each result row looks its hotkey up directly.
    private var appHotkeyIndex: [String: KeyCombo] = [:]
    /// The app index is rebuilt only when this is set: by FSEvents under the search paths, a changed
    /// shortcut import file, or the index getting old. Opening the launcher otherwise does no scanning.
    private var appsDirty = true
    private var lastScan = Date.distantPast
    private var appWatcher: DirectoryWatcher?
    /// Modification dates of the shortcut import files as of the last scan.
    private var importStamps: [Date?] = []
    /// Usage stats and clipboard history are written here, off the main thread, in order.
    static let ioQueue = DispatchQueue(label: "raymarch.io", qos: .utility)
    private var configURL: URL?
    private var configModified: Date?
    /// Watches the config's directory while live_reload is on.
    private var configWatcher: DirectoryWatcher?
    private var hotKey: HotKey?
    private var panel: LauncherPanel!
    private var apps: [AppEntry] = [] {
        didSet { catalogStore = nil }
    }
    /// Reminder shortcuts per app path, imported from window manager configs plus [apps.shortcuts].
    private var appShortcuts: [String: SuggestedShortcut] = [:] {
        didSet { catalogStore = nil }
    }
    private let reminders = ReminderWatcher()
    private let colorPicker = ColorPicker()
    private var colorHotKey: HotKey?
    private var usage = UsageStats()
    private var links = (try? SavedLinks.load(from: SavedLinks.storeURL)) ?? SavedLinks()
    /// Global hotkeys set for individual apps and commands ([hotkeys.apps], [hotkeys.commands]).
    private var itemHotKeys: [HotKey] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = RunningApps.shared // start tracking running apps before the first open
        BusyMarker.set(false) // left by a copy that didn't exit cleanly
        reloadConfig()
        do { usage = try UsageStats.load(from: UsageStats.storeURL) }
        catch { NSLog("raymarch: could not read usage stats: \(error)") }
        usage.prune()
        panel = LauncherPanel(config: config)
        panel.onSetHotkey = { [unowned self] in setHotkey($1, for: $0) }
        panel.onRemoveHotkey = { [unowned self] in setHotkey(nil, for: $0) }
        panel.onLauncherHotkey = { [unowned self] combo in
            guard let id = config.launcherHotkeys.first(where: { $0.value == combo })?.key,
                  let command = commands.first(where: { $0.id == id }) else { return false }
            recordLaunch("command:" + id)
            if !runWithTyped(command) {
                if !command.keepsOpen { panel.dismiss() }
                command.run()
            }
            return true
        }
        panel.onToggleAgents = { [unowned self] in
            AgentRows.hidden.toggle()
            if panel.mode.name == AgentRows.rootMode { panel.updateResults() }
            return AgentRows.hidden ? "Agents hidden" : "Agents shown"
        }
        panel.hotkeyFor = { [unowned self] in hotkey(for: $0) }
        panel.onRecording = { [unowned self] recording in
            // Pause every global hotkey while recording so the keys reach the recorder.
            if recording { unregisterHotKeys() } else { registerHotKey() }
        }
        reminders.onHit = { [weak self] in
            guard let self, !panel.isRecordingHotkey, config.closeOnFocusLoss else { return }
            panel.dismiss(restoreFocus: false) // the shortcut's owner is moving focus
        }
        panel.onVisibilityChange = { [weak self] visible in
            guard let self else { return }
            if visible { reminders.combos = reminderCombos; reminders.start() } else {
                reminders.stop()
                activeExtensions.forEach { $0.panelDidClose() }
                // Once the close has settled, get the apps list drawn for the next opening.
                DispatchQueue.main.async { [weak self] in self?.prewarm() }
            }
        }
        // Talking to the login item service can take a while; it need not hold up the first open.
        let launchAtLogin = config.launchAtLogin
        DispatchQueue.main.async { LoginItem.sync(enabled: launchAtLogin) }
        colorPicker.apply(config.colorPicker)
        registerHotKey()
        watchConfig()
        rescan()
        if CommandLine.arguments.contains("--show") { panel.present(startMode) }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            snapshot(to: CommandLine.arguments[i + 1])
        }
        if CommandLine.arguments.contains("--bench") { bench() }
    }

    /// Builds the rows a search would show, as displaying its results does.
    private static func touch(_ results: PanelResults) {
        for i in 0..<min(12, results.count) { _ = results[i] }
    }

    /// Times the hot paths (searching, a keystroke through to a committed frame, moving the selection,
    /// opening) against the real app index, off screen and without taking focus, then quits. Times are
    /// this thread's CPU time, which is the work Raymarch does itself; committing a frame also waits on
    /// the window server, so wall time is shown beside it.
    private func bench() {
        Task { @MainActor in
            while apps.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: .milliseconds(1500)) // let the icon preload finish
            func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1000 }
            func wall() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1000 }
            @MainActor func time(_ label: String, rounds: Int = 400, before: @MainActor () async -> Void = {},
                                 _ body: @MainActor () -> Void) async {
                for _ in 0..<20 { await before(); body() }
                var cpus: [Double] = [], walls: [Double] = []
                for _ in 0..<rounds {
                    await before()
                    let c = cpu(), w = wall()
                    body()
                    cpus.append(cpu() - c)
                    walls.append(wall() - w)
                }
                cpus.sort()
                walls.sort()
                print(String(format: "%@ cpu %8.1f µs (p95 %8.1f)   wall %8.1f µs",
                             label.padding(toLength: 40, withPad: " ", startingAt: 0),
                             cpus[rounds / 2], cpus[rounds * 95 / 100], walls[rounds / 2]))
            }
            @MainActor func frame() { panel.displayIfNeeded(); CATransaction.flush() }
            let queries = ["s", "sa", "saf", "safa", "c", "ch", "chr", "term", "sys set", "actmon", "zzzz", "x", ""]
            print("apps indexed: \(apps.count), clipboard entries: \(clipboard.monitor.history.entries.count)")
            let mode = appsMode, clip = clipboard.mode
            var i = 0
            if let scenario = ProcessInfo.processInfo.environment["RAYMARCH_BENCH_LOOP"] {
                // Runs one scenario for a few seconds, to look at with a profiler.
                panel.preview(appsMode)
                let end = Date().addingTimeInterval(6)
                while Date() < end {
                    if scenario == "open" {
                        panel.dismiss(restoreFocus: false)
                        try? await Task.sleep(for: .milliseconds(1))
                        if reloadConfig() { applyConfig() }
                        rescanIfNeeded()
                        panel.preview(appsMode)
                        frame()
                        continue
                    }
                    for _ in 0..<50 {
                        if scenario == "move" { panel.moveSelection(1) }
                        else if scenario == "fresh" { panel.moveSelection(11) }
                        else { panel.setQuery(i % 2 == 0 ? "s" : "term"); i += 1 }
                        frame()
                    }
                }
                NSApp.terminate(nil)
                return
            }
            await time("search, 13 queries") { for q in queries { Self.touch(mode.search(q)) } }
            await time("search \"\" (the whole list)") { Self.touch(mode.search("")) }
            await time("search \"s\"") { Self.touch(mode.search("s")) }
            await time("search \"actmon\"") { Self.touch(mode.search("actmon")) }
            await time("clipboard search \"the\"") { Self.touch(clip.search("the")) }
            panel.preview(appsMode)
            await time("keystroke to frame, 13 queries in turn") {
                panel.setQuery(queries[i % queries.count]); i += 1
                frame()
            }
            await time("keystroke to frame, \"s\" <-> \"term\"") {
                panel.setQuery(i % 2 == 0 ? "s" : "term"); i += 1
                frame()
            }
            await time("keystroke to frame, same results") {
                panel.setQuery(i % 2 == 0 ? "saf" : "safa"); i += 1
                frame()
            }
            panel.setQuery("")
            await time("move selection to frame") {
                panel.moveSelection(1)
                frame()
            }
            await time("page down to frame (every row new)") {
                panel.moveSelection(11)
                frame()
            }
            await time("open after close", rounds: 200, before: {
                panel.dismiss(restoreFocus: false)
                try? await Task.sleep(for: .milliseconds(2)) // let what a close schedules happen
            }) {
                if reloadConfig() { applyConfig() }
                rescanIfNeeded()
                panel.preview(appsMode)
                frame()
            }
            await time("open after typing and close", rounds: 200, before: {
                panel.setQuery("term")
                frame()
                panel.dismiss(restoreFocus: false)
                try? await Task.sleep(for: .milliseconds(2))
            }) {
                if reloadConfig() { applyConfig() }
                rescanIfNeeded()
                panel.preview(appsMode)
                frame()
            }
            panel.setQuery("term")
            frame()
            panel.dismiss(restoreFocus: false)
            var drawn = LauncherPanel.rowsDrawn
            try? await Task.sleep(for: .milliseconds(10))
            print("rows drawn while hidden, after typing and closing: \(LauncherPanel.rowsDrawn - drawn)")
            drawn = LauncherPanel.rowsDrawn
            var t = cpu()
            panel.preview(appsMode)
            let t1 = cpu() - t
            t = cpu()
            panel.displayIfNeeded()
            let t2 = cpu() - t
            t = cpu()
            CATransaction.flush()
            print(String(format: "then opening draws \(LauncherPanel.rowsDrawn - drawn) rows: prepare %.0f, display %.0f, commit %.0f µs", t1, t2, cpu() - t))
            NSApp.terminate(nil)
        }
    }

    /// search.keep_query: the text the root search opens with.
    private var rootQuery: String { config.search.keepQuery ? panel.keptQuery : "" }

    /// Draws the apps list into the hidden panel, so the main hotkey has nothing left to do but show it.
    private func prewarm() {
        guard !panel.isVisible, !apps.isEmpty else { return }
        panel.prewarm(appsMode, query: rootQuery)
    }

    /// Renders the open launcher to a PNG and quits; for checking the look without screen recording.
    private func snapshot(to path: String) {
        Task { @MainActor in
            while apps.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
            let args = CommandLine.arguments
            let query = args.firstIndex(of: "--query").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? ""
            panel.preview(startMode, query: query, actions: CommandLine.arguments.contains("--actions"),
                          record: CommandLine.arguments.contains("--record"))
            // --scroll N moves the selection down N times first, to look at a scrolled list.
            if let n = args.firstIndex(of: "--scroll").flatMap({ $0 + 1 < args.count ? Int(args[$0 + 1]) : nil }) {
                for _ in 0..<n {
                    panel.moveSelection(1)
                    panel.displayIfNeeded()
                    CATransaction.flush()
                }
            }
            try? await Task.sleep(for: .milliseconds(300))
            if CommandLine.arguments.contains("--layers"), let view = panel.contentView, let layer = view.layer {
                // What the layers hold, which is what reaches the screen, rather than a fresh drawing of the views.
                panel.displayIfNeeded()
                CATransaction.flush()
                let scale = panel.backingScaleFactor
                let width = Int(view.bounds.width * scale), height = Int(view.bounds.height * scale)
                let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: panel.pixelSpace, bitmapInfo: IconCache.bitmapInfo)
                ctx?.translateBy(x: 0, y: CGFloat(height))
                ctx?.scaleBy(x: scale, y: -scale)
                if let ctx { layer.render(in: ctx) }
                let image = ctx?.makeImage()
                if let image, let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(out, image, nil)
                    CGImageDestinationFinalize(out)
                }
            } else if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: Modes

    /// `--clipboard` makes `--show` and `--snapshot` open clipboard history instead of apps.
    private var startMode: PanelMode {
        CommandLine.arguments.contains("--clipboard") ? clipboard.mode : appsMode
    }

    // MARK: Commands

    private var commands: [Command] {
        let list = [
            Command(id: "pick_color", title: "Pick Color") { [unowned self] in colorPicker.pick() },
            Command(id: "color_history", title: "Color History") { [unowned self] in
                toggle(colorMode, named: "colors")
            },
            Command(id: "macos:sleep", title: "macos:sleep") { Power.sleep() },
            Command(id: "macos:restart", title: "macos:restart") { Power.restart() },
            Command(id: "macos:shut_down", title: "macos:shut_down") { Power.shutDown() },
        ]
        return list + activeExtensions.flatMap { $0.qualifiedCommands }
    }

    // MARK: Extensions

    /// Every extension Raymarch has; each is used only while its [extensions.<id>] table enables it.
    private lazy var allExtensions: [LauncherExtension] = [
        RaymarchExtension(host: extensionHost) { [unowned self] in reloadNow() },
        clipboard, CalculatorExtension(host: extensionHost), NaturalCalcExtension(host: extensionHost), BrewExtension(host: extensionHost), ScreenshotExtension(),
        DictionaryExtension(host: extensionHost) { [unowned self] in panel.isVisible },
        KeePassXCExtension(host: extensionHost), SpotifyExtension(),
        pdf, FilesExtension(host: extensionHost) { [unowned self] in pdf.open($0) },
        RexExtension(host: extensionHost), TaildropExtension(host: extensionHost),
        AirDropExtension(host: extensionHost), HerdrExtension(host: extensionHost), TranscribeExtension(host: extensionHost),
        SystemSettingsExtension(host: extensionHost), MenuBarExtension(host: extensionHost), WiFiExtension(host: extensionHost),
    ]
    /// Kept by name for --bench and --clipboard.
    private lazy var clipboard = ClipboardExtension(host: extensionHost)
    /// Kept by name: the files extension opens PDFs through it.
    private lazy var pdf = PDFExtension(host: extensionHost)
    private lazy var extensionHost: ExtensionHost = {
        ExtensionHost(
            present: { [unowned self] mode, query in toggle(mode, named: mode.name, query: query) },
            show: { [unowned self] mode, query in panel.present(mode, query: query) },
            root: { [unowned self] query in
                if reloadConfig() { applyConfig() }
                panel.present(appsMode, query: query, selectQuery: query.isEmpty)
            },
            setQuery: { [unowned self] in panel.setQuery($0) },
            refresh: { [unowned self] name in if panel.mode.name == name { panel.updateResults() } },
            paste: { [unowned self] in pasteIntoFrontApp() },
            symbol: { [unowned self] id, fallback in config.commandSymbols[id] ?? fallback },
            iconPoints: { [unowned self] in LauncherPanel.iconPoints(config) })
    }()
    private var activeExtensions: [LauncherExtension] = []

    private func applyExtensions() {
        activeExtensions = allExtensions.filter { ext in
            let id = type(of: ext).id
            guard let settings = config.extensions[id], settings.enabled else { return false }
            do { try ext.apply(settings); return true }
            catch { NSLog("raymarch: extension \(id) is off: \(error)"); return false }
        }
        for ext in allExtensions where !activeExtensions.contains(where: { $0 === ext }) { ext.disable() }
    }

    /// Re-reads the config even if the file looks unchanged, and applies it.
    private func reloadNow() {
        configModified = nil
        if reloadConfig() { applyConfig() }
        rescan()
        if panel.isVisible { panel.reloadResults() }
    }

    private func applyConfig() {
        panel.apply(config: config)
        LoginItem.sync(enabled: config.launchAtLogin)
        AgentRows.typedLast = config.search.agentsLast
        colorPicker.apply(config.colorPicker)
        registerHotKey()
        watchConfig()
    }

    /// live_reload: applies the config as soon as it is saved, redrawing the launcher if it is open.
    /// Watches the directory, since editors often replace the file instead of writing into it.
    private func watchConfig() {
        guard config.liveReload, let dir = configURL?.resolvingSymlinksInPath().deletingLastPathComponent().path else {
            configWatcher = nil
            return
        }
        guard configWatcher?.paths != [dir] else { return }
        configWatcher = DirectoryWatcher(paths: [dir], latency: 0.1) { [weak self] in
            guard let self, reloadConfig() else { return }
            applyConfig()
            if panel.isVisible { panel.reloadResults() }
        }
    }

    /// Something the apps mode lists: an app or a built-in command.
    private enum Hit {
        case app(AppEntry)
        case command(Command)
    }

    /// Everything the apps mode searches, prepared once per change to the apps or the config rather
    /// than on every keystroke: the hits, their usage keys and a search index over their names.
    private struct Catalog {
        let hits: [Hit]
        /// Usage keys, "app:<path>" or "command:<id>".
        let keys: [String]
        let index: SearchIndex
        /// Usage bonus per hit, and the order of the list with nothing typed. Usage decays over days,
        /// so these are worked out again only after a launch or once they are a minute old.
        var boosts: [Int] = []
        var unfiltered: [Int] = []
        var rankedAt = Date.distantPast
        /// The row for each hit, made the first time it is shown and kept until the catalog is rebuilt.
        let rows = Rows()

        final class Rows {
            var made: [Int: PanelItem] = [:]
        }
    }
    private var catalogStore: Catalog?

    private func catalog(at now: Date) -> Catalog {
        var c = catalogStore ?? {
            let hits = commands.map(Hit.command) + apps.map(Hit.app)
            return Catalog(hits: hits,
                           keys: hits.map { switch $0 { case .app(let a): "app:" + a.path; case .command(let c): "command:" + c.id } },
                           index: SearchIndex(names: hits.map { switch $0 { case .app(let a): a.name; case .command(let c): c.title } }))
        }()
        if now.timeIntervalSince(c.rankedAt) > 60 || now < c.rankedAt {
            let ranked = config.search.rankByUsage
            c.boosts = ranked ? c.keys.map { usage.boost($0, at: now) } : []
            c.unfiltered = ranked ? usage.sorted(Array(c.hits.indices), at: now) { c.keys[$0] } : Array(c.hits.indices)
            c.rankedAt = now
            catalogStore = c
        }
        return c
    }

    /// Whether a query is only whitespace. Any visible ASCII character settles it without trimming.
    private static func isBlank(_ q: String) -> Bool {
        if q.utf8.contains(where: { $0 > 0x20 && $0 < 0x7F }) { return false }
        return q.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var appsMode: PanelMode {
        PanelMode(name: "apps", placeholder: config.appearance.placeholder) { [unowned self] q in
            let catalog = catalog(at: Date())
            let blank = Self.isBlank(q)
            let found = blank ? (config.search.expanded ? catalog.unfiltered : []) : catalog.index.rank(q, boost: catalog.boosts)
            var lead = activeExtensions.flatMap { $0.lead(for: q) }
            let useAliases = config.search.linkAliases
            // "alias address" gives the address an alias when it is saved.
            let aliased = lead.isEmpty && useAliases ? SavedLinks.aliased(from: q) : nil
            let typed = lead.isEmpty ? aliased?.url ?? WebAddress.url(from: q) : nil
            var first = typed?.absoluteString
            if let typed { lead = [urlItem(typed, alias: aliased?.alias)] }
            // The link with exactly the typed alias is first, so Enter opens it.
            else if lead.isEmpty, useAliases, let link = links.link(aliased: q), let url = URL(string: link) {
                lead = [urlItem(url, saved: true)]
                first = link
            }
            // Saved links matching the text come after the apps and commands; the typed address is already first.
            let saved = blank ? [] : links.matching(q, aliases: useAliases).filter { $0 != first }.compactMap { link in
                URL(string: link).map { urlItem($0, saved: true) }
            }
            let trail = blank ? [] : saved + activeExtensions.flatMap { $0.trail(for: q) } + activeExtensions.flatMap { $0.last(for: q) }
                + fallbackRows(catalog, typed: q, except: found)
            return PanelResults(count: lead.count + found.count + trail.count) { [unowned self] i in
                if i < lead.count { return lead[i] }
                if i >= lead.count + found.count { return trail[i - lead.count - found.count] }
                let hit = found[i - lead.count]
                if let row = catalog.rows.made[hit] { return row }
                let row = item(for: catalog.hits[hit], key: catalog.keys[hit])
                catalog.rows.made[hit] = row
                return row
            }
        }
    }

    /// search.fallbacks: the rows of its commands, for the end of the list. A command already in `found`
    /// (the text matches it) has its row there, so it gets none here.
    private func fallbackRows(_ catalog: Catalog, typed: String, except found: [Int]) -> [PanelItem] {
        var seen = Set<Int>()
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return config.search.fallbacks.compactMap { id in
            guard let hit = catalog.keys.firstIndex(of: "command:" + id), seen.insert(hit).inserted,
                  !found.contains(hit) else { return nil }
            return item(for: catalog.hits[hit], key: catalog.keys[hit], typed: text)
        }
    }

    /// Where the app that defines suggested shortcuts from `source` is installed, looked up once.
    private func badgePath(_ source: ShortcutSource) -> String? {
        guard let id = source.appBundleID else { return nil }
        if let hit = badgePaths[id] { return hit }
        let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path
        badgePaths[id] = path
        return path
    }
    private var badgePaths: [String: String?] = [:]

    /// The row for an app or a command; `key` is what a launch is counted under. With `typed` (a fallback
    /// row), a command that takes text gets that text, and closes the launcher itself if it should.
    private func item(for hit: Hit, key: String, typed: String? = nil) -> PanelItem {
        switch hit {
        case .app(let entry):
            return PanelItem(title: entry.name, iconPath: entry.path, kind: .application,
                             shortcut: hotkey(for: .app(entry.name))?.symbols ?? appShortcuts[entry.path]?.keys,
                             // A suggested shortcut is marked with the icon of the app that defines it.
                             shortcutBadge: hotkey(for: .app(entry.name)) == nil ? appShortcuts[entry.path].flatMap { badgePath($0.source) } : nil,
                             hotkeyTarget: .app(entry.name), restoresFocus: false,
                             quit: { Self.control(entry, $0) },
                             isRunning: { RunningApps.shared.isRunning(entry.path) }) { [unowned self] in
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: entry.path),
                                                   configuration: NSWorkspace.OpenConfiguration())
                recordLaunch(key)
            }
        case .command(let c):
            return PanelItem(title: c.title, iconPath: nil, symbol: config.commandSymbols[c.id] ?? "?",
                             kind: .command,
                             shortcut: (hotkey(for: .command(c.id)) ?? config.launcherHotkeys[c.id])?.symbols,
                             hotkeyTarget: .command(c.id),
                             keepsOpen: c.keepsOpen || (typed != nil && c.withText != nil)) { [unowned self] in
                recordLaunch(key)
                if let typed, let withText = c.withText { withText(typed) } else { c.run() }
            }
        }
    }

    /// A typed web address, or a saved link; choosing it opens the address in the default browser.
    /// The save_link keybind saves a typed address and removes a saved one; with `alias` (typed before
    /// the address) it saves the address with that alias, or gives a saved one the alias.
    private func urlItem(_ url: URL, saved: Bool = false, alias: String? = nil) -> PanelItem {
        let link = url.absoluteString
        let shown = alias ?? (config.search.linkAliases ? links.aliases[link] : nil)
        var item = PanelItem(title: shown.map { $0 + " — " + link } ?? link, iconPath: nil,
                             symbol: saved ? config.commandSymbols["link"] ?? "link" : config.commandSymbols["url"] ?? "globe",
                             kind: saved ? .link : .url, restoresFocus: false) {
            NSWorkspace.shared.open(url)
        }
        let known = links.contains(link)
        let remove = known && alias == nil
        item.saveLink = (remove ? "Remove Link" : known ? "Set Alias" : "Save Link", { [unowned self] in
            if remove { links.remove(link) } else { links.add(link, alias: alias) }
            do { try links.save(to: SavedLinks.storeURL) } catch {
                NSLog("raymarch: could not save links: \(error)")
                return "Could not save links"
            }
            return (remove ? "Removed " : "Saved ") + (alias.map { $0 + " — " } ?? "") + link
        })
        if known, config.search.linkAliases {
            item.setAlias = { [unowned self] in panel.present(aliasMode(link)) }
        }
        return item
    }

    /// Takes an alias for a saved link: Enter on the typed text sets it, and the root search opens with
    /// the alias typed, the link first. With nothing typed, Enter removes the alias the link has.
    private func aliasMode(_ link: String) -> PanelMode {
        PanelMode(name: "link-alias", placeholder: "alias for \(link)") { [unowned self] q in
            let alias = q.trimmingCharacters(in: .whitespaces)
            let current = links.aliases[link]
            if !alias.isEmpty { return PanelResults([aliasRow("Set alias: \(alias)", "checkmark", link, alias)]) }
            if let current { return PanelResults([aliasRow("Remove alias: \(current)", "xmark", link, nil)]) }
            return PanelResults([PanelItem(title: "Type an alias for \(link)", iconPath: nil, symbol: "link", keepsOpen: true) {}])
        } onClose: { [unowned self] in
            panel.present(appsMode)
        }
    }

    /// A row in the alias view: Enter sets or removes the link's alias and goes back to the root search.
    private func aliasRow(_ title: String, _ symbol: String, _ link: String, _ new: String?) -> PanelItem {
        PanelItem(title: title, iconPath: nil, symbol: symbol, kind: .link, keepsOpen: true) { [unowned self] in
            links.setAlias(new, for: link)
            do { try links.save(to: SavedLinks.storeURL) } catch {
                NSLog("raymarch: could not save links: \(error)")
            }
            panel.present(appsMode, query: new ?? SavedLinks.name(link))
        }
    }

    /// Picked colors, newest first, behind a "Pick Color" entry; choosing a color copies it again.
    private var colorMode: PanelMode {
        PanelMode(name: "colors", placeholder: config.colorPicker.placeholder) { [unowned self] q in
            let pick = PanelItem(title: "Pick Color", iconPath: nil,
                                 symbol: config.commandSymbols["pick_color"] ?? "eyedropper",
                                 kind: .command) { [unowned self] in colorPicker.pick() }
            let size = LauncherPanel.iconPoints(config)
            let border = NSColor(srgbRed: config.appearance.border.r, green: config.appearance.border.g,
                                 blue: config.appearance.border.b, alpha: config.appearance.border.a)
            let colors = colorPicker.history.entries.map { color in
                PanelItem(title: colorPicker.text(color), iconPath: nil,
                          image: colorPicker.swatch(color, size: size, border: border),
                          kind: .color) { [unowned self] in colorPicker.copy(color) }
            }
            let all = [pick] + colors
            return PanelResults(Self.isBlank(q) ? all : Fuzzy.rank(q, all, limit: .max, name: \.title))
        } onClose: { [unowned self] in
            panel.present(appsMode)
        }
    }

    /// Asks the app to quit (it may still prompt to save), kills it, or quits and reopens it.
    private static func control(_ app: AppEntry, _ how: AppControl) -> String {
        let instances = RunningApps.shared.instances(of: app.path)
        guard !instances.isEmpty else { return "\(app.name) isn't running" }
        let force = how == .forceQuit
        let ok = instances.map { force ? $0.forceTerminate() : $0.terminate() }.allSatisfy { $0 }
        switch how {
        case .forceQuit: return ok ? "Force quit \(app.name)" : "Couldn't force quit \(app.name)"
        case .quit: return ok ? "Quitting \(app.name)" : "Couldn't quit \(app.name)"
        case .restart:
            guard ok else { return "Couldn't quit \(app.name)" }
            reopen(app, after: instances, activate: instances.contains { $0.isActive })
            return "Restarting \(app.name)"
        }
    }

    /// Opens the app again once every old instance has exited; gives up after 15 s (say, a save prompt left open).
    private static func reopen(_ app: AppEntry, after old: [NSRunningApplication], activate: Bool) {
        Task { @MainActor in
            for _ in 0..<150 where old.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard old.allSatisfy(\.isTerminated) else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = activate
            _ = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: config)
        }
    }

    /// Counts a launch towards usage ranking and saves the stats.
    private func recordLaunch(_ key: String) {
        usage.record(key)
        catalogStore?.rankedAt = .distantPast
        let snapshot = usage
        Self.ioQueue.async {
            do { try snapshot.save(to: UsageStats.storeURL) }
            catch { NSLog("raymarch: could not save usage stats: \(error)") }
        }
    }

    /// Sends cmd+v to whichever app had focus; the panel never activates Raymarch, so that app is still frontmost.
    private func pasteIntoFrontApp() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else {
            NSLog("raymarch: grant Accessibility permission to paste; the entry was only copied")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let src = CGEventSource(stateID: .combinedSessionState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: down) // 'v'
                e?.flags = .maskCommand
                e?.post(tap: .cghidEventTap)
            }
        }
    }

    private func toggle(_ mode: @autoclosure () -> PanelMode, named name: String, query: @autoclosure () -> String = "") {
        if panel.lostFocus { panel.refocus(); return }
        if panel.isVisible && panel.mode.name == name { panel.dismiss(); return }
        if reloadConfig() { applyConfig() }
        if name == "apps" { rescanIfNeeded() }
        panel.present(mode(), query: query())
    }

    /// Reloads the config if the file changed; returns whether it did.
    @discardableResult
    private func reloadConfig() -> Bool {
        do {
            let url = try ConfigLocation.ensureExists()
            let modified = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
            guard url != configURL || modified != configModified else { return false }
            configURL = url
            configModified = modified
            config = try Config.load(from: url)
            return true
        } catch {
            NSLog("raymarch: config error, keeping previous config: \(error)")
            return false
        }
    }

    // MARK: Item hotkeys

    /// The hotkey set for an app (matched by name, ignoring case) or a command.
    private func hotkey(for target: HotkeyTarget) -> KeyCombo? {
        switch target {
        case .app(let name): appHotkeyIndex[name.lowercased()]
        case .command(let id): config.commandHotkeys[id]
        }
    }

    /// Writes a hotkey for an item into the config file (nil removes it), then reloads.
    /// Any other item using the same keys loses them. Returns a message for the footer.
    private func setHotkey(_ combo: KeyCombo?, for target: HotkeyTarget) -> String {
        let label: String
        switch target {
        case .app(let name): label = name
        case .command(let id): label = commands.first { $0.id == id }?.title ?? id
        }
        if let combo {
            let reserved = [config.hotkey] + [config.colorPicker.hotkey].compactMap { $0 }
            if reserved.contains(combo) { return "\(combo.symbols.joined()) is already a Raymarch shortcut" }
        }
        guard let url = configURL, var text = try? String(contentsOf: url, encoding: .utf8) else {
            return "Couldn't read the config"
        }
        func write(_ table: String, _ key: String, _ value: String?) {
            text = ConfigWriter.set(text, table: table, key: key, value: value)
        }
        if let combo {
            for (name, c) in config.appHotkeys where c == combo && target != .app(name) { write("hotkeys.apps", name, nil) }
            for (id, c) in config.commandHotkeys where c == combo && target != .command(id) { write("hotkeys.commands", id, nil) }
        }
        switch target {
        case .app(let name):
            // Reuse the key as already written, so "safari" and "Safari" don't both end up in the file.
            let key = config.appHotkeys.keys.first { $0.lowercased() == name.lowercased() } ?? name
            write("hotkeys.apps", key, combo?.configString)
        case .command(let id):
            // Removing a hotkey the defaults set writes "" over it, so the default doesn't come back.
            let fallback = Config.standard.commandHotkeys[id] == nil ? nil : ""
            write("hotkeys.commands", id, combo?.configString ?? fallback)
        }
        do {
            _ = try Config.parse(text)
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return "Couldn't save: \(error)"
        }
        reloadNow()
        return combo.map { "\(label): \($0.symbols.joined(separator: " "))" } ?? "Removed hotkey for \(label)"
    }

    /// A command's hotkey with text typed in the root search: the command takes that text, if it can.
    private func runWithTyped(_ command: Command) -> Bool {
        guard panel.isVisible, panel.mode.name == AgentRows.rootMode, let withText = command.withText else { return false }
        let typed = panel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return false }
        withText(typed)
        return true
    }

    private func unregisterHotKeys() {
        hotKey = nil
        colorHotKey = nil
        itemHotKeys = []
    }

    private func registerItemHotKeys() {
        itemHotKeys = []
        for (name, combo) in config.appHotkeys {
            let hk = HotKey(combo: combo) { [weak self] in
                guard let self else { return }
                if panel.isVisible { panel.dismiss(restoreFocus: false) }
                if let app = apps.first(where: { $0.name.lowercased() == name.lowercased() }) {
                    recordLaunch("app:" + app.path)
                    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path),
                                                       configuration: NSWorkspace.OpenConfiguration())
                } else {
                    NSLog("raymarch: no app named \(name) for hotkey \(combo)")
                }
            }
            if let hk { itemHotKeys.append(hk) } else { NSLog("raymarch: could not register hotkey \(combo) for \(name)") }
        }
        for (id, combo) in config.commandHotkeys {
            let release = commands.first(where: { $0.id == id })?.release
            let hk = HotKey(combo: combo, release: release) { [weak self] in
                guard let self, let command = commands.first(where: { $0.id == id }) else { return }
                recordLaunch("command:" + id)
                if runWithTyped(command) { return }
                if panel.isVisible && !command.keepsOpen { panel.dismiss() }
                command.run()
            }
            if let hk { itemHotKeys.append(hk) } else { NSLog("raymarch: could not register hotkey \(combo) for \(id)") }
        }
    }

    private func registerHotKey() {
        registerItemHotKeys()
        hotKey = nil
        hotKey = HotKey(combo: config.hotkey) { [weak self] in
            guard let self else { return }
            // The main shortcut always closes an open panel, whatever it is showing.
            // With close_on_focus_loss off, an open panel without focus gets it back first.
            if panel.lostFocus { panel.refocus() }
            else if panel.isVisible { panel.dismiss() } else { toggle(appsMode, named: "apps", query: rootQuery) }
        }
        if hotKey == nil { NSLog("raymarch: could not register hotkey \(config.hotkey)") }
        colorHotKey = nil
        if let combo = config.colorPicker.hotkey {
            colorHotKey = HotKey(combo: combo) { [weak self] in
                guard let self else { return }
                if panel.isVisible { panel.dismiss() }
                colorPicker.pick()
            }
            if colorHotKey == nil { NSLog("raymarch: could not register hotkey \(combo)") }
        }
    }

    /// Reminder shortcuts that should close the panel: ones with a modifier (so typing a query never
    /// matches) that aren't Raymarch's own hotkeys.
    private var reminderCombos: Set<KeyCombo> {
        let own: Set<KeyCombo> = [config.hotkey, config.colorPicker.hotkey].compactMap { $0 }.reduce(into: []) { $0.insert($1) }
        return Set(appShortcuts.values.compactMap { ShortcutImport.combo(forKeys: $0.keys) })
            .filter { !$0.modifiers.isEmpty && !own.contains($0) }
    }

    /// Rescans only when something the index depends on may have changed.
    private func rescanIfNeeded() {
        if appsDirty || Date().timeIntervalSince(lastScan) > 600 || currentImportStamps() != importStamps { rescan() }
    }

    private func currentImportStamps() -> [Date?] {
        config.shortcutImports.map {
            try? FileManager.default.attributesOfItem(atPath: ($0 as NSString).expandingTildeInPath)[.modificationDate] as? Date
        }
    }

    /// Watches the search paths, so adding, removing or moving an app marks the index for a rescan.
    private func watchSearchPaths() {
        let paths = config.search.paths.map { ($0 as NSString).expandingTildeInPath }
            .filter { FileManager.default.fileExists(atPath: $0) }
        guard appWatcher?.paths != paths else { return }
        appWatcher = DirectoryWatcher(paths: paths) { [weak self] in
            MainActor.assumeIsolated { self?.appsDirty = true }
        }
    }

    private func rescan() {
        appsDirty = false
        lastScan = Date()
        importStamps = currentImportStamps()
        watchSearchPaths()
        let search = config.search
        let imports = config.shortcutImports, manual = config.appShortcuts
        Task.detached(priority: .userInitiated) {
            let found = AppIndex.scan(paths: search.paths, maxDepth: search.maxDepth)
            let shortcuts = ShortcutImport.suggestions(ShortcutImport.load(paths: imports), manual: manual, apps: found) {
                Bundle(path: $0)?.bundleIdentifier
            }
            await MainActor.run {
                if shortcuts != self.appShortcuts {
                    self.appShortcuts = shortcuts
                    if found == self.apps {
                        if self.panel.isVisible { if self.panel.mode.name == "apps" { self.panel.requery() } } else { self.prewarm() }
                    }
                }
                guard found != self.apps else { return }
                let points = LauncherPanel.iconPoints(self.config)
                let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
                let paths = found.map(\.path)
                let space = self.panel.pixelSpace
                Task.detached(priority: .utility) { IconCache.shared.preload(paths, points: points, scale: scale, space: space) }
                self.apps = found
                if self.panel.isVisible { if self.panel.mode.name == "apps" { self.panel.requery() } } else { self.prewarm() }
            }
        }
    }
}
