import Foundation
import Testing
@testable import RaymarchCore

struct SelfModifyRunsTests {
    @Test func finishesWhenIdleAfterWork() {
        var runs = SelfModifyRuns()
        runs.add(pane: "s1", task: "make it blue")
        // Idle before it was seen at work: still starting.
        #expect(runs.update(["s1": "idle"]).isEmpty)
        #expect(runs.update(["s1": "working"]).isEmpty)
        #expect(runs.update(["s1": "blocked"]).isEmpty)
        let done = runs.update(["s1": "idle"])
        #expect(done.map(\.task) == ["make it blue"])
        #expect(runs.run("s1")?.finished == true && runs.watching.isEmpty)
        // Finished runs stay until removed, and finish only once.
        #expect(runs.update([:]).isEmpty && runs.run("s1") != nil)
        runs.remove("s1")
        #expect(runs.runs.isEmpty)
    }

    @Test func dropsClosedSessions() {
        var runs = SelfModifyRuns()
        runs.add(pane: "s1", task: "a")
        #expect(runs.update([:]).isEmpty && runs.run("s1") != nil)
        _ = runs.update(["s1": "working"])
        _ = runs.update([:])
        #expect(runs.run("s1") == nil)
    }

    @Test func closeAllReturnsEverySessionStarted() throws {
        var runs = SelfModifyRuns()
        runs.add(pane: "s1", task: "a")
        runs.add(pane: "s2", task: "b")
        _ = runs.update(["s1": "working", "s2": "working"])
        _ = runs.update(["s1": "idle"])
        runs.remove("s1")
        #expect(runs.closeAll() == ["s1", "s2"])
        #expect(runs.runs.isEmpty && runs.panes.isEmpty)
        // Saved before panes were kept: taken from the runs.
        let old = Data(#"{"runs":[{"session":"s3","task":"c","started":true,"finished":false}]}"#.utf8)
        #expect(try JSONDecoder().decode(SelfModifyRuns.self, from: old).panes == ["s3"])
    }

    @Test func noticeSaysHowItEnded() {
        var runs = SelfModifyRuns()
        let start = Date(timeIntervalSince1970: 0)
        runs.add(pane: "s1", task: "make it blue", now: start)
        let run = runs.runs[0]
        let done = SelfModifyRuns.notice(run, state: "idle", message: "Committed 1a2b", doing: "Editing RowView",
                                         now: start.addingTimeInterval(300))
        #expect(done.title == "Self-modify done: Editing RowView" && done.subtitle == "make it blue")
        #expect(done.body == "Committed 1a2b\nTook 5 min. Look at it?")
        let failed = SelfModifyRuns.notice(run, state: "error", message: nil, doing: nil, session: "row-colors", now: start)
        #expect(failed.title == "Self-modify failed: Row colors" && failed.body == "Took under a minute. Look at it?")
        let old = SelfModifyRuns.Run(pane: "s2", task: "a")
        let bare = SelfModifyRuns.notice(old, state: "done", message: nil, doing: "a", session: "12")
        #expect(bare.title == "Self-modify done" && bare.body == "Look at it?")
    }

    @Test func survivesEncoding() throws {
        var runs = SelfModifyRuns()
        runs.add(pane: "s1", task: "a")
        _ = runs.update(["s1": "working"])
        let back = try JSONDecoder().decode(SelfModifyRuns.self, from: JSONEncoder().encode(runs))
        #expect(back == runs)
    }

    @Test func homeRunsKeepTheirKindAndSaySo() throws {
        var runs = SelfModifyRuns()
        runs.add(pane: "p1", task: "tidy downloads", kind: "home")
        let back = try JSONDecoder().decode(SelfModifyRuns.self, from: JSONEncoder().encode(runs))
        let run = try #require(back.run("p1"))
        #expect(run.kind == "home")
        #expect(SelfModifyRuns.notice(run, state: "idle", message: nil, doing: nil).title == "Agent done")
        #expect(SelfModifyRuns.notice(run, state: "error", message: nil, doing: nil).title == "Agent failed")
    }
}
