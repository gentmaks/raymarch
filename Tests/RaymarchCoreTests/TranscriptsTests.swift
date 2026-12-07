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

    @Test func readsModels() throws {
        let e = try #require(Transcripts.event(Data(#"{"event":"models","models":[{"id":"speech","megabytes":460,"name":"Parakeet TDT 0.6B v3","needed":true,"percent":42,"state":"downloading"},{"id":"vocabulary","megabytes":100,"name":"Parakeet CTC 110M","needed":false,"state":"missing"}]}"#.utf8)))
        let models = try #require(e.models)
        #expect(models[0].busy && models[0].status == "downloading 42% of 460 MB")
        #expect(models[0].progressTitle == "Downloading Parakeet TDT 0.6B v3: 42% of 460 MB")
        #expect(!models[1].busy && models[1].status == "not needed: no vocabulary")
        #expect(Transcripts.progress(models) == "42%")
        var m = models[0]
        m.state = "preparing"
        #expect(m.busy && m.progressTitle == "Preparing Parakeet TDT 0.6B v3, first time only" && Transcripts.progress([m]) == "…")
        m.state = "installed"
        #expect(!m.busy && m.status == "installed" && Transcripts.progress([m]) == nil)
        m.state = "missing"
        #expect(m.status == "not installed 460 MB")
        // A model downloading that is not needed does not hold recording back.
        #expect(!Transcripts.Model(id: "v", name: "V", needed: false, state: "downloading").busy)
    }

    @Test func formatsDurations() {
        #expect(Transcripts.duration(4.4) == "4 s")
        #expect(Transcripts.duration(65) == "1 min 5 s")
    }

    @Test func defaultsDocumentTheExtension() throws {
        let t = try #require(Config.standard.extensions["transcribe"])
        #expect(!t.enabled)
        #expect(try t.string("cli") == "" && t.bool("paste") && t.bool("sounds") && t.string("device") == "builtin")
        #expect(try t.strings("vocabulary").isEmpty)
        #expect(try t.bool("remove_fillers") && t.bool("menu_bar_progress"))
        #expect(Config.standard.commandSymbols["transcribe:models"] == "arrow.down.circle")
        #expect(try KeyCombo(parsing: t.string("cancel_key")).keyCode == 53 && KeyCombo(parsing: t.string("copy_key")).keyCode == 8)
        #expect(Config.standard.commandSymbols["transcribe:record"] == "mic")
        #expect(Config.standard.commandHotkeys["transcribe:record"]?.isFunctionKey == true)
        #expect(Config.standard.commandHotkeys["transcribe:paste_last"]?.modifiers == [.command, .option])
    }
}
