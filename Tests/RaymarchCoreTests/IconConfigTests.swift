import Testing
@testable import RaymarchCore

@Suite struct IconConfigTests {
    @Test func defaultsFollowAppearance() throws {
        let c = Config.standard
        #expect(c.icon.style == .trace)
        #expect(c.icon.shape == .squircle)
        #expect(c.icon.background == c.appearance.background)
        #expect(c.icon.accent == c.appearance.accent)
    }

    @Test func parsesOverrides() throws {
        let c = try Config.parse("""
        [appearance]
        foreground = "#ffffff"
        [icon]
        style = "Orbit"
        shape = "circle"
        background = "#102030"
        """)
        #expect(c.icon.style == .orbit)
        #expect(c.icon.shape == .circle)
        #expect(c.icon.background == (try RGBA(hex: "#102030")))
        #expect(c.icon.foreground == (try RGBA(hex: "#ffffff")))
    }

    @Test func parsesPictureStyle() throws {
        #expect(try Config.parse("[icon]\nstyle = \"eye_dark\"").icon.style == .eyeDark)
    }

    @Test func eyeRecordingColor() throws {
        #expect(Config.standard.appearance.eyeRecording == (try RGBA(hex: "#66aaff")))
        #expect(Config.standard.appearance.eyeSending == (try RGBA(hex: "#ff3b30")))
        let c = try Config.parse("[appearance]\neye = false\neye_recording = \"\"\neye_sending = \"\"")
        #expect(!c.appearance.eye && c.appearance.eyeRecording == nil && c.appearance.eyeSending == nil)
    }

    @Test func rejectsUnknownStyle() {
        #expect(throws: ConfigError.self) { try Config.parse("[icon]\nstyle = \"blob\"") }
    }
}
