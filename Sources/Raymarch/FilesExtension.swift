import AppKit
import CoreServices
import RaymarchCore
import UniformTypeIdentifiers
import os

/// Files from the Spotlight index, listed after apps and commands as you type. Each keystroke starts a
/// query on a background queue and stops the one before it; until the new answer arrives, the last
/// answer stays on screen, narrowed to what still matches, so the list never empties and refills.
@MainActor
final class FilesExtension: LauncherExtension {
    static let id = "files"
    private let host: ExtensionHost
    private var scopes: [String] = []
    private var excluded: Set<String> = []
    private var maxResults = 8
    private var minLength = 2

    /// The last answer and the text it was for.
    private var answered = ""
    private var hits: [FileSearch.Hit] = []
    /// The text the newest query is for.
    private var asked = ""
    private let runner = Runner()
    /// File icons by type, so a folder of PDFs loads one icon.
    private var icons: [String: NSImage] = [:]
    private let home = NSHomeDirectory()
    /// Opens a file some other way, e.g. a PDF in the pdf extension's app; false leaves it to the default app.
    private let opener: (String) -> Bool

    init(host: ExtensionHost, opener: @escaping (String) -> Bool = { _ in false }) {
        self.host = host
        self.opener = opener
    }

    func apply(_ s: ExtensionSettings) throws {
        scopes = try s.strings("paths").map { ($0 as NSString).expandingTildeInPath }
        excluded = Set(try s.strings("exclude"))
        maxResults = max(1, try s.int("max_results"))
        minLength = max(1, try s.int("min_length"))
        answered = ""
        asked = ""
        hits = []
    }

    func disable() { runner.cancel() }

    func panelDidClose() {
        runner.cancel()
        asked = ""
    }

    func trail(for query: String) -> [PanelItem] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= minLength, let spotlight = FileSearch.query(for: text) else { return [] }
        if text != asked { search(text, spotlight) }
        let shown = text == answered ? hits : hits.filter { FileSearch.matches($0.name, text) }
        return shown.prefix(maxResults).map(item)
    }

    private func search(_ text: String, _ spotlight: String) {
        asked = text
        let scopes = scopes, excluded = excluded, limit = maxResults
        runner.run(spotlight, scopes: scopes) { [weak self] found in
            // Off the main thread: drop the noise and rank, then hand over what will be shown.
            let kept = FileSearch.rank(found.filter { !FileSearch.isNoise($0.path, excluded: excluded) }, for: text)
            let top = Array(kept.prefix(limit * 2))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.asked == text else { return }
                    self.answered = text
                    if top != self.hits {
                        self.hits = top
                        self.host.refresh("apps")
                    }
                }
            }
        }
    }

    private func item(_ hit: FileSearch.Hit) -> PanelItem {
        PanelItem(title: hit.name, iconPath: nil, image: icon(hit.path),
                  kind: ItemKind(label: FileSearch.folder(of: hit.path, home: home), standalone: true),
                  restoresFocus: false) { [opener] in
            if !opener(hit.path) { NSWorkspace.shared.open(URL(fileURLWithPath: hit.path)) }
        }
    }

    private func icon(_ path: String) -> NSImage {
        let ext = (path as NSString).pathExtension.lowercased()
        var isDir: ObjCBool = false
        let folder = ext.isEmpty && FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        let key = folder ? "/folder" : ext
        if let hit = icons[key] { return hit }
        let type = folder ? UTType.folder : (UTType(filenameExtension: ext) ?? .data)
        let made = NSWorkspace.shared.icon(for: type)
        icons[key] = made
        return made
    }
}

/// Runs one Spotlight query at a time on its own queue; starting another stops the one running.
private final class Runner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "raymarch.files", qos: .userInitiated)
    private let state = OSAllocatedUnfairLock<(generation: Int, running: MDQuery?)>(uncheckedState: (0, nil))
    /// How many results Spotlight is asked for, before noise is dropped and the rest ranked.
    private let fetch = 300

    func cancel() {
        state.withLockUnchecked { s in
            s.generation += 1
            if let q = s.running { MDQueryStop(q) }
        }
    }

    func run(_ spotlight: String, scopes: [String], done: @escaping @Sendable ([FileSearch.Hit]) -> Void) {
        let generation = state.withLockUnchecked { s -> Int in
            s.generation += 1
            if let q = s.running { MDQueryStop(q) }
            return s.generation
        }
        queue.async { [self] in
            // A newer query was asked for while this one waited: skip it.
            guard state.withLockUnchecked({ $0.generation }) == generation,
                  let q = MDQueryCreate(kCFAllocatorDefault, spotlight as CFString, nil, nil) else { return }
            MDQuerySetSearchScope(q, scopes as CFArray, 0)
            MDQuerySetMaxCount(q, fetch)
            state.withLockUnchecked { $0.running = q }
            MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue))
            let current = state.withLockUnchecked { s -> Bool in
                if s.running === q { s.running = nil }
                return s.generation == generation
            }
            guard current else { return }
            var hits: [FileSearch.Hit] = []
            let n = MDQueryGetResultCount(q)
            hits.reserveCapacity(n)
            for i in 0..<n {
                guard let raw = MDQueryGetResultAtIndex(q, i) else { continue }
                let item = unsafeBitCast(raw, to: MDItem.self)
                guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { continue }
                hits.append(FileSearch.Hit(path: path, lastUsed: MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date,
                                           modified: MDItemCopyAttribute(item, kMDItemContentModificationDate) as? Date))
            }
            done(hits)
        }
    }
}
