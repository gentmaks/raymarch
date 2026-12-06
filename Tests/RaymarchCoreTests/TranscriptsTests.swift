import Foundation
import Testing
@testable import RaymarchCore

@Suite struct TranscriptsTests {
    @Test func readsHistory() throws {
        let data = Data(#"[{"date":"2026-12-05T18:10:45Z","duration":4.2,"id":"a","text":"Hello there."},{"date":"2026-12-04T09:00:00Z","duration":61,"id":"b","text":"Older"}]"#.utf8)
        let h = Transcripts.history(data)
        #expect(h.map(\.text) == ["Hello there.", "Older"])
        #expect(h[0].date == Date(timeIntervalSince1970: 1796494245))
        #expect(Transcripts.history(Data("nope".utf8)).isEmpty)
    }

    @Test func readsRecordedEntryFromLastLine() {
        let data = Data("noise\n{\"date\":\"2026-12-05T18:13:21Z\",\"duration\":3.5,\"id\":\"x\",\"text\":\"hi\"}\n".utf8)
        #expect(Transcripts.recorded(data)?.text == "hi")
        #expect(Transcripts.recorded(Data()) == nil)
    }

    @Test func readsServerEvents() {
        let done = Transcripts.event(Data(#"{"entry":{"date":"2026-12-05T18:49:39Z","duration":2.1,"id":"x","text":"hi"},"event":"done"}"#.utf8))
        #expect(done?.event == "done" && done?.entry?.text == "hi")
        #expect(Transcripts.event(Data(#"{"event":"live","ms":38}"#.utf8))?.ms == 38)
        #expect(Transcripts.event(Data(#"{"event":"error","message":"no"}"#.utf8))?.message == "no")
        #expect(Transcripts.event(Data("junk".utf8)) == nil)
    }

    @Test func formatsDurations() {
        #expect(Transcripts.duration(4.4) == "4 s")
        #expect(Transcripts.duration(65) == "1 min 5 s")
    }

    @Test func defaultsDocumentTheExtension() throws {
        let t = try #require(Config.standard.extensions["transcribe"])
        #expect(!t.enabled)
        #expect(try t.string("cli") == "" && t.bool("paste") && t.bool("sounds") && t.string("device") == "builtin")
        #expect(try t.strings("vocabulary").isEmpty && t.stringLists("replacements").isEmpty)
        let user = ExtensionSettings(id: "transcribe", table: ["replacements": .table(["Sylvan": .array([.string("silvan")]), "TOML": .string("tommel")])])
        #expect(try user.stringLists("replacements") == ["Sylvan": ["silvan"], "TOML": ["tommel"]])
        #expect(Config.standard.commandSymbols["transcribe:record"] == "mic")
        #expect(Config.standard.commandHotkeys["transcribe:record"]?.isFunctionKey == true)
        #expect(Config.standard.commandHotkeys["transcribe:paste_last"]?.modifiers == [.command, .option])
    }
}
