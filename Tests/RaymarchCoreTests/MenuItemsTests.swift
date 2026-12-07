import Testing
@testable import RaymarchCore

@Suite struct MenuItemsTests {
    @Test func shortcutsBecomeKeyCaps() {
        #expect(MenuItems.shortcut(char: "s", modifiers: 0) == ["⌘", "S"])
        #expect(MenuItems.shortcut(char: "S", modifiers: 1) == ["⇧", "⌘", "S"])
        #expect(MenuItems.shortcut(char: "f", modifiers: 7) == ["⌃", "⌥", "⇧", "⌘", "F"])
        #expect(MenuItems.shortcut(char: "e", modifiers: 24) == ["fn", "E"])
        #expect(MenuItems.shortcut(char: "\t", modifiers: 12) == ["⌃", "⇥"])
        #expect(MenuItems.shortcut(char: nil, modifiers: 0, glyph: 0x17) == ["⌘", "⌫"])
        #expect(MenuItems.shortcut(char: "", modifiers: 8, virtualKey: 96) == ["F5"])
        #expect(MenuItems.shortcut(char: "\u{F705}", modifiers: 8) == ["F2"])
        #expect(MenuItems.shortcut(char: nil, modifiers: 0).isEmpty)
        #expect(MenuItems.shortcut(char: "", modifiers: 0).isEmpty)
    }

    let index = MenuItems.Index([
        MenuItems.Entry(title: "New Window", path: ["File"]),
        MenuItems.Entry(title: "Export as PDF…", path: ["File", "Export"]),
        MenuItems.Entry(title: "Paste", path: ["Edit"]),
        MenuItems.Entry(title: "Paste and Match Style", path: ["Edit"]),
        MenuItems.Entry(title: "Minimize", path: ["Window"]),
    ])

    private func titles(_ query: String) -> [String] { index.search(query).map { index.entries[$0].title } }

    @Test func searchRanksTitlesBeforeMenus() {
        #expect(titles("") == ["New Window", "Export as PDF…", "Paste", "Paste and Match Style", "Minimize"])
        #expect(titles("paste") == ["Paste", "Paste and Match Style"])
        #expect(titles("window") == ["New Window", "Minimize"])
        #expect(titles("file exp") == ["Export as PDF…"])
        #expect(titles("zzz").isEmpty)
        #expect(index.entries[1].location == "File › Export")
    }
}
