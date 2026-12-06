import Foundation

/// The agents raymarch:self_modify started, by their Rex pane (block ID): followed while they work, then
/// kept as finished until you open one. By pane, not session, since a pane keeps its ID when its tab moves
/// to another session. Codable, since the agent restarts Raymarch and the list must outlive it.
public struct SelfModifyRuns: Codable, Equatable, Sendable {
    public struct Run: Codable, Equatable, Sendable {
        /// The agent's pane, a Rex block ID; a session ID in runs saved before panes were kept.
        public let pane: String
        /// The change asked for.
        public let task: String
        /// It was seen at work; only after that does an idle agent count as finished.
        public var started = false
        public var finished = false
        /// When it was started; nil for runs saved before this was kept.
        public var since: Date? = nil
        /// "home" for an agent raymarch:home_agent started; nil for a self_modify one.
        public var kind: String? = nil

        // Saved under their old names, so lists from before keep loading.
        private enum CodingKeys: String, CodingKey { case pane = "session", task, started, finished, since, kind }
    }

    public private(set) var runs: [Run] = []
    /// Every pane started and not closed with `closeAll`, kept after its run is opened or dropped.
    public private(set) var panes: [String] = []

    public init() {}

    private enum CodingKeys: String, CodingKey { case runs, panes = "sessions" }

    /// Lists saved before `panes` existed take it from their runs.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        runs = try c.decode([Run].self, forKey: .runs)
        panes = try c.decodeIfPresent([String].self, forKey: .panes) ?? runs.map(\.pane)
    }

    public mutating func add(pane: String, task: String, kind: String? = nil, now: Date = Date()) {
        runs.removeAll { $0.pane == pane }
        runs.append(Run(pane: pane, task: task, since: now, kind: kind))
        if !panes.contains(pane) { panes.append(pane) }
    }

    /// Forgets every run and pane; returns the panes, to be closed.
    public mutating func closeAll() -> [String] {
        defer { runs = []; panes = [] }
        return panes
    }

    public mutating func remove(_ pane: String) { runs.removeAll { $0.pane == pane } }

    public func run(_ pane: String) -> Run? { runs.first { $0.pane == pane } }

    /// The notification for a finished run: marked as a self-modify run, whether it finished or failed
    /// (Rex's `error` state) and the agent's title (its terminal's title, `doing`, else its Rex session's
    /// label, `session`); the change asked for; then what the agent last reported (`message`) and how
    /// long it took.
    public static func notice(_ run: Run, state: String, message: String?, doing: String?, session: String? = nil,
                              now: Date = Date()) -> (title: String, subtitle: String, body: String) {
        let what = run.kind == "home" ? "Agent" : "Self-modify"
        let ended = what + (state == "error" ? " failed" : " done")
        let name = [doing, session.map(label)].lazy.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0 != run.task && $0.contains { $0.isLetter } }
        let title = name.map { ended + ": " + $0 } ?? ended
        var lines: [String] = []
        if let m = message, !m.isEmpty { lines.append(m) }
        var end = "Look at it?"
        if let since = run.since {
            let minutes = Int((now.timeIntervalSince(since) / 60).rounded())
            end = (minutes < 1 ? "Took under a minute" : "Took \(minutes) min") + ". " + end
        }
        lines.append(end)
        return (title, run.task, lines.joined(separator: "\n"))
    }

    /// A Rex session label such as "fix-login-bug" made readable: "Fix login bug".
    static func label(_ s: String) -> String {
        let words = s.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The panes of the runs not finished yet.
    public var watching: Set<String> { Set(runs.filter { !$0.finished }.map(\.pane)) }

    /// Takes the state of the agent in each watched pane, as `RexAgents.Agent.state`; a pane
    /// missing from `states` has no agent any more. Returns the runs that finished with this update.
    /// A run whose agent is gone after it started is dropped: its pane was closed.
    public mutating func update(_ states: [String: String]) -> [Run] {
        var done: [Run] = []
        runs = runs.compactMap { r in
            guard !r.finished else { return r }
            var r = r
            switch states[r.pane] {
            case nil:
                return r.started ? nil : r
            case "working", "running", "blocked":
                r.started = true
            case _ where r.started:
                r.finished = true
                done.append(r)
            default:
                break
            }
            return r
        }
        return done
    }
}
