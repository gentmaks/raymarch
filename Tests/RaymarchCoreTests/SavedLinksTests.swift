import Foundation
import Testing
@testable import RaymarchCore

@Suite struct SavedLinksTests {
    @Test func addsNewestFirstWithoutDuplicates() {
        var links = SavedLinks()
        links.add("https://example.com")
        links.add("https://github.com/apple/swift")
        links.add("https://example.com")
        #expect(links.entries == ["https://example.com", "https://github.com/apple/swift"])
        #expect(links.contains("https://example.com"))
        links.remove("https://example.com")
        #expect(links.entries == ["https://github.com/apple/swift"])
    }

    @Test func matchesTypedText() {
        let links = SavedLinks(entries: ["https://www.example.com/docs", "https://github.com/apple/swift", "http://localhost:3000"])
        #expect(links.matching("git") == ["https://github.com/apple/swift"])
        #expect(links.matching("exam") == ["https://www.example.com/docs"])
        #expect(links.matching("swift") == ["https://github.com/apple/swift"])
        #expect(links.matching("").isEmpty)
        #expect(links.matching("zzzz").isEmpty)
    }

    @Test func savesAndLoads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("raymarch-links-\(UUID().uuidString)/links.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(try SavedLinks.load(from: url).entries.isEmpty)
        var links = SavedLinks()
        links.add("https://example.com")
        try links.save(to: url)
        #expect(try SavedLinks.load(from: url).entries == ["https://example.com"])
    }

    @Test func saveLinkKeybind() throws {
        #expect(Config.standard.keybinds.saveLink == [try KeyCombo(parsing: "cmd+d")])
    }
}
