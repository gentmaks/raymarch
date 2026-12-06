import Testing
@testable import RaymarchCore

@Suite struct ExtensionTests {
    @Test func defaultsEnableOnlyTheCalculator() throws {
        let c = Config.standard
        #expect(c.extensions["calculator"]?.enabled == true)
        #expect(c.extensions["raymarch"]?.enabled == true)
        #expect(c.extensions["keepassxc"]?.enabled == false)
        #expect(c.extensions["spotify"]?.enabled == false)
        #expect(c.extensions["brew"]?.enabled == true)
        #expect(c.extensions["system_settings"]?.enabled == false)
        #expect(try c.extensions["system_settings"]?.int("max_results") == 3)
        #expect(c.extensions["screenshot"]?.enabled == true)
        #expect(c.extensions["files"]?.enabled == true)
        #expect(try c.extensions["files"]?.strings("exclude") == ["Library", "node_modules"])
        #expect(try c.extensions["keepassxc"]?.int("clear_after") == 30)
        #expect(c.commandSymbols["keepassxc:search"] == "key")
        #expect(c.extensions["pdf"]?.enabled == false)
        #expect(try c.extensions["pdf"]?.string("app") == "Preview")
    }

    @Test func userTablesMergeOverDefaults() throws {
        let c = try Config.parse("""
        [extensions.keepassxc]
        enabled = true
        database = "~/p.kdbx"
        """)
        let k = try #require(c.extensions["keepassxc"])
        #expect(k.enabled)
        #expect(try k.path("database").hasSuffix("/p.kdbx"))
        #expect(try !k.path("database").hasPrefix("~"))
        #expect(try k.bool("paste"))
        #expect(throws: ConfigError.self) { try k.bool("database") }
        #expect(throws: ConfigError.self) { try k.string("nope") }
    }

    @Test func qualifiedCommandHotkeysRoundTrip() throws {
        let text = ConfigWriter.set("[hotkeys.commands]\n", table: "hotkeys.commands", key: "keepassxc:search", value: "shift+cmd+k")
        #expect(text.contains("\"keepassxc:search\" = \"shift+cmd+k\""))
        #expect(try Config.parse(text).commandHotkeys["keepassxc:search"] != nil)
    }

    @Test func keepassListing() {
        let listing = "Top Entry\nWeb/\nWeb/git hub\nEmpty/\nEmpty/[empty]\nRecycle Bin/\nRecycle Bin/old\n"
        #expect(KeePassXC.entries(fromListing: listing) == ["Top Entry", "Web/git hub"])
        #expect(KeePassXC.attribute(fromShow: "s2\n") == "s2")
        #expect(KeePassXC.attribute(fromShow: "ends in newline\n\n") == "ends in newline\n")
        #expect(KeePassXC.isWrongPassword("Error while reading the database: Invalid credentials were provided, please try again."))
    }
}
