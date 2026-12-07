import AppKit
import RaymarchCore

/// Raymarch's own commands: raymarch:restart quits Raymarch and opens it again;
/// raymarch:settings and raymarch:keybinds list the settings, and the shortcuts (the launcher hotkey,
/// [keybinds] and [hotkeys.*]), to search, each one's documentation beside the list. Enter flips a
/// true/false one; a setting with fixed choices lists them, a list of text shows its entries to add to
/// and remove, and any other takes a typed value, checked as you type. Changes are written into the
/// config file, which keeps its comments and layout, and only when Raymarch would still load it.
/// raymarch:self_modify takes a change in words and starts a Claude Code agent that makes it in
/// Raymarch's source, in a new Rex session; Rex starts a headless server if none is running. Its row
/// shows in the self_modify color, and `SelfModifyWatch` tells you when it finished.
/// raymarch:close_self_modify ends the Rex sessions of every agent raymarch:self_modify started.
/// raymarch:home_agent does the same with any task, in the home directory (home_agent_dir), with the
/// self_modify_* agent settings and home_agent_context. Their launcher hotkeys, pressed with text
/// typed, start the agent on that text at once.
@MainActor
final class RaymarchExtension: LauncherExtension {
    static let id = "raymarch"
    private let host: ExtensionHost
    private let reload: () -> Void
    /// The list an edit returns to, and what was typed in it.
    private var list = List.settings
    private var listQuery = ""
    private var selfModify = SelfModify()
    /// Why the last agent didn't start, shown in the prompt until something is typed.
    private var selfModifyError: String?
    /// home_agent_dir and home_agent_context.
    private var homeDir = "", homeContext = ""
    private var homeError: String?
    /// Whether raymarch:settings and raymarch:keybinds are listed.
    private var showSettings = true, showKeybinds = true

    /// The self_modify_* settings.
    private struct SelfModify {
        var dir = "", rex = "", command = "claude", model = "", effort = "", permissionMode = "", context = ""
        var mute = false
    }

    /// Where this build's source was, three levels up from this file.
    private static let builtFrom = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().path

    private enum List: String {
        case settings, keybinds

        func contains(_ s: Setting) -> Bool {
            let shortcut = s.path == "hotkey" || s.table.first == "keybinds" || s.table.first == "hotkeys"
            return self == .keybinds ? shortcut : !shortcut
        }
    }

    init(host: ExtensionHost, reload: @escaping () -> Void) {
        self.host = host
        self.reload = reload
    }

    func apply(_ s: ExtensionSettings) throws {
        selfModify = SelfModify(dir: try s.path("self_modify_dir"), rex: try s.path("self_modify_rex"),
                                command: try s.string("self_modify_command"), model: try s.string("self_modify_model"),
                                effort: try s.string("self_modify_effort"),
                                permissionMode: try s.string("self_modify_permission_mode"),
                                context: try s.string("self_modify_context"),
                                mute: try s.bool("self_modify_mute"))
        homeDir = try s.path("home_agent_dir")
        homeContext = try s.string("home_agent_context")
        SelfModifyWatch.shared.notify = try s.bool("self_modify_notify")
        SelfModifyWatch.shared.opensAgent = try s.bool("self_modify_notify_opens_agent")
        showSettings = try s.bool("settings")
        showKeybinds = try s.bool("keybinds")
    }

    var commands: [Command] {
        var all = [Command(id: "self_modify", title: "self_modify", keepsOpen: true,
                           withText: { [unowned self] in startSelfModify($0) }) { [unowned self] in
            selfModifyError = nil
            host.present(selfModifyMode, "")
         },
         Command(id: "home_agent", title: "home_agent", keepsOpen: true,
                 withText: { [unowned self] in startHomeAgent($0) }) { [unowned self] in
            homeError = nil
            host.present(homeMode, "")
         },
         Command(id: "close_self_modify", title: "close_self_modify") { [unowned self] in closeSelfModify() },
         Command(id: "restart", title: "restart") { Self.restartApp() },
         Command(id: "settings", title: "settings", keepsOpen: true) { [unowned self] in host.present(listMode(.settings), "") },
         Command(id: "keybinds", title: "keybinds", keepsOpen: true) { [unowned self] in host.present(listMode(.keybinds), "") }]
        all.removeAll { ($0.id == "settings" && !showSettings) || ($0.id == "keybinds" && !showKeybinds) }
        return all
    }

    /// Quits, then opens Raymarch again once this process has exited.
    private static func restartApp() {
        let bundle = Bundle.main.bundlePath
        let target = bundle.hasSuffix(".app") ? bundle : Bundle.main.executablePath ?? bundle
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; open \"$2\"", "sh",
                       String(ProcessInfo.processInfo.processIdentifier), target]
        do { try p.run() } catch { NSLog("raymarch: restart: \(error)"); return }
        NSApp.terminate(nil)
    }

    // MARK: Self modify

    private var selfModifyMode: PanelMode {
        PanelMode(name: "self-modify", placeholder: "what should change in raymarch?", search: { [unowned self] q in
            let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
            var rows: [PanelItem] = []
            if let e = selfModifyError {
                if text.isEmpty { rows.append(message(e)) } else { selfModifyError = nil }
            }
            if text.isEmpty {
                rows.append(message("Type a change; Enter starts \(selfModify.model) in Rex to make it"))
            } else {
                rows.append(PanelItem(title: "Change Raymarch: \(text)", iconPath: nil, symbol: "wand.and.stars",
                                      kind: ItemKind(label: "Rex agent", standalone: true), keepsOpen: true) { [unowned self] in
                    startSelfModify(text)
                })
            }
            return PanelResults(rows)
        }, onClose: { [unowned self] in host.root("") })
    }

    /// Starts the agent in a new Rex session in Raymarch's source, then goes back to the root search,
    /// where the agent shows while it works if the rex extension is on.
    private func startSelfModify(_ task: String) {
        let s = selfModify
        let dir = s.dir.isEmpty ? Self.builtFrom : s.dir
        guard FileManager.default.fileExists(atPath: dir + "/Package.swift") else {
            return failSelfModify("Raymarch's source isn't at \(dir); set extensions.raymarch.self_modify_dir")
        }
        guard let rex = RexExtension.findCLI(s.rex) else {
            return failSelfModify("Rex's command-line tool wasn't found; set extensions.raymarch.self_modify_rex")
        }
        let context = s.context + "\nRaymarch's source: \(dir). The user's config file: \(ConfigLocation.url.path)."
        let waking = SelfModifyWatch.shared.starting(task, home: false)
        host.root("")
        Task { [weak self] in
            let r = await Subprocess.run(rex, ["new", "self-modify", "--cwd", dir, "--interactive", "--json", "--"]
                                         + Self.agent(s, context: context, task: task), errors: true)
            let pane = r.ok ? Self.pane(r.data) : nil
            SelfModifyWatch.shared.started(waking, pane: pane)
            // The watch follows the agent's pane, which keeps its ID if its tab moves to another session.
            if let pane { SelfModifyWatch.shared.add(pane: pane, task: task) }
            if r.ok, s.mute, let window = Self.window(r.data) { await RexExtension.mute(rex, window: window) }
            guard let self, !r.ok else { return }
            failSelfModify("Rex didn't start the agent: " + String(decoding: r.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// The first pane of a session `rex new --json` made.
    private static func pane(_ data: Data) -> String? {
        (firstWindow(data)?["block_ids"] as? [String])?.first
    }

    /// The first window of that session.
    private static func window(_ data: Data) -> String? { firstWindow(data)?["window_id"] as? String }

    private static func firstWindow(_ data: Data) -> [String: Any]? {
        let made = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (made?["initial_windows"] as? [[String: Any]])?.first
    }

    /// The agent's command line: the self_modify_* settings, the context, then the task.
    private static func agent(_ s: SelfModify, context: String, task: String) -> [String] {
        var agent = [s.command]
        if !s.model.isEmpty { agent += ["--model", s.model] }
        if !s.effort.isEmpty { agent += ["--effort", s.effort] }
        if !s.permissionMode.isEmpty { agent += ["--permission-mode", s.permissionMode] }
        if !context.isEmpty { agent += ["--append-system-prompt", context] }
        return agent + [task]
    }

    // MARK: Home agent

    private var homeMode: PanelMode {
        PanelMode(name: "home-agent", placeholder: "what should the agent do?", search: { [unowned self] q in
            let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
            var rows: [PanelItem] = []
            if let e = homeError {
                if text.isEmpty { rows.append(message(e)) } else { homeError = nil }
            }
            if text.isEmpty {
                rows.append(message("Type a task; Enter starts \(selfModify.model) in Rex in \(homePath)"))
            } else {
                rows.append(PanelItem(title: "Agent: \(text)", iconPath: nil, symbol: "house",
                                      kind: ItemKind(label: "Rex agent", standalone: true), keepsOpen: true) { [unowned self] in
                    startHomeAgent(text)
                })
            }
            return PanelResults(rows)
        }, onClose: { [unowned self] in host.root("") })
    }

    private var homePath: String { homeDir.isEmpty ? NSHomeDirectory() : homeDir }

    /// Starts the agent in a new Rex session in the home directory, then goes back to the root search.
    private func startHomeAgent(_ task: String) {
        let dir = homePath
        guard let rex = RexExtension.findCLI(selfModify.rex) else {
            return failHome("Rex's command-line tool wasn't found; set extensions.raymarch.self_modify_rex")
        }
        let args = ["new", "home", "--cwd", dir, "--interactive", "--json", "--"]
            + Self.agent(selfModify, context: homeContext, task: task)
        let waking = SelfModifyWatch.shared.starting(task, home: true)
        host.root("")
        Task { [weak self] in
            let r = await Subprocess.run(rex, args, errors: true)
            let pane = r.ok ? Self.pane(r.data) : nil
            SelfModifyWatch.shared.started(waking, pane: pane)
            if let pane { SelfModifyWatch.shared.add(pane: pane, task: task, kind: "home") }
            guard let self, !r.ok else { return }
            failHome("Rex didn't start the agent: " + String(decoding: r.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func failHome(_ why: String) {
        NSLog("raymarch: home_agent: \(why)")
        homeError = why
        host.present(homeMode, "")
    }

    /// Closes the Rex pane of every agent self_modify started (or the session, for ones saved by
    /// session), one at a time, since Rex closes none of a list when one is gone already.
    private func closeSelfModify() {
        let panes = SelfModifyWatch.shared.closeAll()
        guard !panes.isEmpty, let rex = RexExtension.findCLI(selfModify.rex) else { return }
        Task {
            for id in panes {
                // A full block ID names its session too.
                let args = id.hasPrefix("session:") ? ["session", "kill", id] : ["block", "close", "-s", id, id]
                let r = await Subprocess.run(rex, args, errors: true)
                if !r.ok { NSLog("raymarch: close_self_modify \(id): " + String(decoding: r.data, as: UTF8.self)) }
            }
        }
    }

    private func failSelfModify(_ why: String) {
        NSLog("raymarch: self_modify: \(why)")
        selfModifyError = why
        host.present(selfModifyMode, "")
    }

    private func settings() -> [Setting] {
        let text = (try? String(contentsOf: ConfigLocation.url, encoding: .utf8)) ?? ""
        do { return try SettingsCatalog.list(user: text) } catch {
            NSLog("raymarch: settings: \(error)")
            return (try? SettingsCatalog.list(user: "")) ?? []
        }
    }

    private func listMode(_ which: List) -> PanelMode {
        PanelMode(name: which.rawValue, placeholder: "search \(which.rawValue)", search: { [unowned self] q in
            list = which
            listQuery = q
            let all = settings().filter(which.contains)
            let shown = q.trimmingCharacters(in: .whitespaces).isEmpty ? all : Fuzzy.rank(q, all, limit: .max, name: \.path)
            return PanelResults(count: shown.count) { [unowned self] i in row(shown[i]) }
        }, onClose: { [unowned self] in
            host.root("")
        }, showsDetail: true)
    }

    /// A setting in the list: Enter flips a true/false one and opens the editor for any other.
    private func row(_ s: Setting) -> PanelItem {
        PanelItem(title: s.path, iconPath: nil, symbol: symbol(s), image: swatch(s),
                  kind: ItemKind(label: SettingsCatalog.display(s.value), standalone: true), keepsOpen: true,
                  detail: { [unowned self] in detail(s) }) { [unowned self] in
            if let on = s.value.bool {
                if let error = write(s, literal: on ? "false" : "true") { NSLog("raymarch: \(error)") }
            } else {
                edit(s)
            }
        }
    }

    private func symbol(_ s: Setting) -> String {
        if let on = s.value.bool { return on ? "checkmark.square" : "square" }
        if s.choices != nil { return "list.bullet.circle" }
        if s.value.array != nil { return "list.bullet" }
        if s.value.int != nil || s.value.double != nil { return "number" }
        return "textformat"
    }

    /// A color setting's color, drawn as a rounded square; nil for others or an empty color.
    private func swatch(_ s: Setting, _ text: String? = nil) -> NSImage? {
        guard s.isColor, let hex = text ?? s.value.string, let c = try? RGBA(hex: hex) else { return nil }
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4)
            NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a).setFill()
            path.fill()
            NSColor.gray.withAlphaComponent(0.6).setStroke()
            path.stroke()
            return true
        }
    }

    /// What the setting is for, beside the list: its documentation, then its value, default and type.
    private func detail(_ s: Setting) -> PanelDetail {
        var info: [(label: String, value: String, iconPath: String?)] = [
            ("Value", SettingsCatalog.display(s.value), nil),
            ("Default", s.defaultValue.map(SettingsCatalog.display) ?? "none", nil),
            ("Type", s.typeName, nil),
        ]
        if let c = s.choices { info.append(("Choices", c.joined(separator: ", "), nil)) }
        info.append(("Changed", s.isSet && s.value != s.defaultValue ? "yes" : "no", nil))
        let doc = s.doc.isEmpty ? "No description." : s.doc
        return PanelDetail(id: "\(s.path)=\(SettingsCatalog.literal(s.value))", preview: .text(doc), information: info)
    }

    /// Opens the editor that fits the value: a list of choices, a list's entries, or a typed value.
    private func edit(_ s: Setting, error: String? = nil) {
        if s.choices != nil { host.present(choiceMode(s, error: error), "") }
        else if s.items != nil { host.present(itemsMode(s, error: error), "") }
        else { host.present(valueMode(s, error: error), SettingsCatalog.editText(s.value)) }
    }

    /// Pick one of the allowed values; the current one is ticked.
    private func choiceMode(_ s: Setting, error: String?) -> PanelMode {
        editor(s, placeholder: "choose \(s.path)", error: error) { [unowned self] q in
            let options = s.choices ?? []
            let query = q.trimmingCharacters(in: .whitespaces).lowercased()
            let shown = query.isEmpty ? options : options.filter { $0.lowercased().contains(query) }
            if shown.isEmpty { return [message("No choice matches \u{201C}\(q)\u{201D}: pick \(options.joined(separator: ", "))")] }
            return shown.map { c in
                let current = s.value.string == c
                return PanelItem(title: c, iconPath: nil, symbol: current ? "checkmark.circle.fill" : "circle",
                                 kind: current ? ItemKind(label: "Current", standalone: true) : nil, keepsOpen: true,
                                 detail: { [unowned self] in detail(s) }) { [unowned self] in
                    current ? back() : commit(s, literal: SettingsCatalog.literal(.string(c)))
                }
            }
        }
    }

    /// A list of text, an entry a row: type to add one, Enter on an entry removes it. Typing a whole
    /// TOML list, starting with "[", replaces it instead.
    private func itemsMode(_ s: Setting, error: String?) -> PanelMode {
        editor(s, placeholder: "type to add to \(s.path); Enter on an entry removes it", error: error) { [unowned self] q in
            let items = s.items ?? []
            let typed = q.trimmingCharacters(in: .whitespaces)
            var rows: [PanelItem] = []
            if typed.hasPrefix("[") {
                if let v = SettingsCatalog.parse(typed, like: s.value) {
                    rows.append(setRow(s, v, title: "Replace with \(SettingsCatalog.display(v))"))
                } else {
                    rows.append(message("Not a list yet: \(typed)"))
                }
                return rows
            }
            if !typed.isEmpty && !items.contains(typed) {
                rows.append(setRow(s, .array((items + [typed]).map(TOMLValue.string)), title: "Add \u{201C}\(typed)\u{201D}",
                                   symbol: "plus.circle", label: "Add"))
            }
            let shown = typed.isEmpty ? items : items.filter { $0.localizedCaseInsensitiveContains(typed) }
            for item in shown {
                var rest = items
                rest.remove(at: rest.firstIndex(of: item)!)
                rows.append(setRow(s, .array(rest.map(TOMLValue.string)), title: item, symbol: "minus.circle", label: "Remove",
                                   stay: true))
            }
            if items.isEmpty && typed.isEmpty { rows.append(message("Empty: type an entry to add it")) }
            return rows
        }
    }

    /// Type a value; the first row says what Enter will do, or why it can't yet.
    private func valueMode(_ s: Setting, error: String?) -> PanelMode {
        editor(s, placeholder: "\(s.typeName) for \(s.path)", error: error) { [unowned self] q in
            guard let value = SettingsCatalog.parse(q, like: s.value) else {
                return [message(q.trimmingCharacters(in: .whitespaces).isEmpty ? "Type a \(s.typeName)" : "Not a \(s.typeName): \(q)")]
            }
            if value == s.value {
                return [PanelItem(title: "Keep \(SettingsCatalog.display(value))", iconPath: nil, symbol: "checkmark",
                                  image: swatch(s, value.string), kind: ItemKind(label: "Current", standalone: true),
                                  keepsOpen: true, detail: { [unowned self] in detail(s) }) { [unowned self] in back() }]
            }
            return [setRow(s, value, title: "Set to \(SettingsCatalog.display(value))")]
        }
    }

    /// An editing view: `rows` for what is typed, then a row resetting a changed setting to its default.
    /// A failed write's message comes first until something is typed.
    private func editor(_ s: Setting, placeholder: String, error: String?, rows: @escaping (String) -> [PanelItem]) -> PanelMode {
        var error = error
        return PanelMode(name: "settings-edit", placeholder: placeholder, search: { [unowned self] q in
            var out = rows(q)
            if let e = error { out.insert(message(e), at: 0) }
            if !q.isEmpty { error = nil }
            if s.isSet, s.value != s.defaultValue || s.defaultValue == nil {
                let title = s.defaultValue.map { "Reset to default: \(SettingsCatalog.display($0))" } ?? "Remove from your config"
                out.append(PanelItem(title: title, iconPath: nil, symbol: "arrow.uturn.backward", keepsOpen: true,
                                     detail: { [unowned self] in detail(s) }) { [unowned self] in commit(s, literal: nil) })
            }
            return PanelResults(out)
        }, onClose: { [unowned self] in back() }, showsDetail: true)
    }

    /// A row that sets the value, checked first: a value Raymarch wouldn't load shows why instead.
    /// `stay` keeps the editor open after, for changing several entries of a list.
    private func setRow(_ s: Setting, _ value: TOMLValue, title: String, symbol: String = "checkmark",
                        label: String = "Set", stay: Bool = false) -> PanelItem {
        let literal = SettingsCatalog.literal(value)
        let current = (try? String(contentsOf: ConfigLocation.url, encoding: .utf8)) ?? ""
        do { _ = try SettingsCatalog.apply(current, s, literal: literal) } catch {
            return message("\(title): \(error)")
        }
        return PanelItem(title: title, iconPath: nil, symbol: symbol, image: swatch(s, value.string),
                         kind: ItemKind(label: label, standalone: true), keepsOpen: true,
                         detail: { [unowned self] in detail(s) }) { [unowned self] in
            commit(s, literal: literal, stay: stay || s.items != nil)
        }
    }

    /// A row that only tells something; Enter does nothing.
    private func message(_ text: String) -> PanelItem {
        PanelItem(title: text, iconPath: nil, symbol: "exclamationmark.circle", keepsOpen: true) {}
    }

    /// Writes the change, then goes back to the list, or with `stay` reopens the editor on the new value.
    private func commit(_ s: Setting, literal: String?, stay: Bool = false) {
        if let error = write(s, literal: literal) { return edit(s, error: error) }
        guard stay, literal != nil, let fresh = settings().first(where: { $0.path == s.path }) else { return back() }
        edit(fresh)
    }

    private func back() { host.present(listMode(list), listQuery) }

    /// Writes the setting (nil removes it from the user's config), if the result still loads. Returns why not.
    private func write(_ s: Setting, literal: String?) -> String? {
        do {
            let url = try ConfigLocation.ensureExists()
            let text = try SettingsCatalog.apply(try String(contentsOf: url, encoding: .utf8), s, literal: literal)
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return "Couldn't set \(s.path): \(error)"
        }
        reload()
        return nil
    }
}
