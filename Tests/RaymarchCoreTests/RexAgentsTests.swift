import Foundation
import Testing
@testable import RaymarchCore

@Suite struct RexAgentsTests {
    let view = Data(#"{"session_id":"session:1","label":"StormySeas","windows":[{"window_id":"window:1","label":"zsh","layers":[{"blocks":[{"block_id":"block:1","creator_name":"com.superlogical.terminal"},{"block_id":"block:x","creator_name":"com.other.web"}]}]}]}"#.utf8)

    @Test func startingAgentHasTheTerminalRexMade() throws {
        let made = Data(#"{"session_id":"session:9","initial_windows":[{"window_id":"window:9","block_ids":["block:9"],"revision":1}]}"#.utf8)
        let t = try #require(RexAgents.terminal(new: made, label: "self-modify"))
        #expect(t.sessionID == "session:9" && t.windowID == "window:9" && t.blockID == "block:9" && t.sessionLabel == "self-modify")
        #expect(RexAgents.terminal(new: Data(#"{"session_id":"session:9","initial_windows":[]}"#.utf8), label: "") == nil)
        #expect(RexAgents.terminal(new: Data("no server".utf8), label: "") == nil)
        let a = RexAgents.starting(app: "claude", task: "fix it", cwd: "/Users/me/p", in: t, id: 3)
        #expect(a.terminal == t && a.state == "working" && a.title == "fix it" && a.cwd == "/Users/me/p" && a.app == "claude")
        let early = RexAgents.starting(app: "claude", task: "fix it", cwd: "", in: nil, id: 3)
        #expect(early.terminal.blockID == "starting:3" && early.cwd == nil)
        #expect(early.terminal != RexAgents.starting(app: "claude", task: "fix it", cwd: "", in: nil, id: 4).terminal)
    }

    @Test func findsTerminalsAndAgents() throws {
        let t = RexAgents.terminals(view: view)
        #expect(t.map(\.blockID) == ["block:1"] && t[0].sessionLabel == "StormySeas" && t[0].windowLabel == "zsh")
        let status = Data(#"{"records":[{"state":"idle","app":"codex","effective_app":"codex","updated_at":"2026-12-04T12:04:35Z"},{"state":"working","app":"claude","updated_at":"2026-12-04T12:05:00Z"}]}"#.utf8)
        let process = Data(#"{"foreground":{"name":"codex","cwd":"/Users/me/p"}}"#.utf8)
        let a = try #require(RexAgents.agent(in: t[0], status: status, process: process, known: []))
        #expect(a.app == "claude" && a.state == "working" && a.cwd == "/Users/me/p" && a.message == nil)
        let said = Data(#"{"records":[{"state":"done","app":"claude","msg":" Tests pass ","updated_at":"2026-12-04T12:06:00Z"},{"id":"x","state":"done","updated_at":"2026-12-04T12:07:00Z"}]}"#.utf8)
        #expect(RexAgents.agent(in: t[0], status: said, process: process, known: [])?.message == "Tests pass")
        let quiet = RexAgents.agent(in: t[0], status: Data(#"{"records":[]}"#.utf8), process: process, known: ["codex"])
        #expect(quiet?.state == "running" && quiet?.app == "codex")
        #expect(RexAgents.agent(in: t[0], status: nil, process: Data(#"{"foreground":{"name":"zsh"}}"#.utf8), known: ["codex"]) == nil)
        #expect(RexAgents.sessions(list: Data(#"{"sessions":[{"session_id":"session:1"}]}"#.utf8)) == ["session:1"])
        #expect(RexAgents.rank("blocked") < RexAgents.rank("working") && RexAgents.rank("working") < RexAgents.rank("idle"))
    }
}
