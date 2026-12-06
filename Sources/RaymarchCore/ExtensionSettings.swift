import Foundation

/// One extension's table, [extensions.<id>], read with typed getters. Every key an extension reads has
/// a documented default in Config.defaultTOML, so a missing key is a bug and a wrong type is the user's.
public struct ExtensionSettings: Equatable {
    public let id: String
    let table: [String: TOMLValue]

    public init(id: String, table: [String: TOMLValue]) {
        self.id = id
        self.table = table
    }

    /// Extensions are off unless their table says otherwise.
    public var enabled: Bool { table["enabled"]?.bool ?? false }

    private func get<T>(_ key: String, _ type: String, _ f: (TOMLValue) -> T?) throws -> T {
        guard let node = table[key] else { throw ConfigError("missing 'extensions.\(id).\(key)'") }
        guard let v = f(node) else { throw ConfigError("'extensions.\(id).\(key)' must be a \(type)") }
        return v
    }

    public func string(_ key: String) throws -> String { try get(key, "string", \.string) }
    public func bool(_ key: String) throws -> Bool { try get(key, "boolean", \.bool) }
    public func int(_ key: String) throws -> Int { try get(key, "whole number", \.int) }
    public func double(_ key: String) throws -> Double { try get(key, "number", \.double) }

    public func strings(_ key: String) throws -> [String] {
        try get(key, "list of strings") { v -> [String]? in
            guard let a = v.array else { return nil }
            let s = a.compactMap(\.string)
            return s.count == a.count ? s : nil
        }
    }

    /// A file path with "~" expanded; empty stays empty.
    public func path(_ key: String) throws -> String { (try string(key) as NSString).expandingTildeInPath }
}
