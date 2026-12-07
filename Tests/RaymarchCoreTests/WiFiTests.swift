import Testing
@testable import RaymarchCore

@Suite struct WiFiTests {
    @Test func listsOneRowPerNameInOrder() {
        let seen = [
            WiFi.Network(ssid: "Cafe", rssi: -80, secure: false),
            WiFi.Network(ssid: "Home", rssi: -72, secure: true),
            WiFi.Network(ssid: "Home", rssi: -48, secure: true),
            WiFi.Network(ssid: "", rssi: -30, secure: true),
            WiFi.Network(ssid: "Office", rssi: -90, secure: true, enterprise: true),
            WiFi.Network(ssid: "Near", rssi: -41, secure: true),
            WiFi.Network(ssid: "Also Near", rssi: -45, secure: true),
            WiFi.Network(ssid: "Library", rssi: -85, secure: true),
        ]
        let l = WiFi.list(seen, known: ["Home", "Library", "Gone"], current: "Library")
        #expect(l.map(\.ssid) == ["Library", "Home", "Also Near", "Near", "Cafe", "Office"])
        #expect(l[0].current && l[0].known)
        #expect(l[1].rssi == -48 && l[1].known && !l[1].current)
        #expect(l.map(\.label) == ["Connected · 30%", "Saved · 100%", "Password · 100%", "Password · 100%", "Open · 40%", "Enterprise · 20%"])
        #expect(WiFi.list([], known: [], current: nil) == [])
    }

    @Test func settingsHaveDefaults() throws {
        let s = try #require(Config.standard.extensions["wifi"])
        #expect(s.enabled == false)
        #expect(try s.double("refresh") == 10)
        #expect(try s.string("placeholder") == "join a network")
    }
}
