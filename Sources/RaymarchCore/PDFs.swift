import Foundation

/// The PDFs under a set of folders, for pdf:open.
public enum PDFs {
    public struct Doc: Equatable, Sendable {
        public let path: String
        public let modified: Date
        public init(path: String, modified: Date) {
            self.path = path
            self.modified = modified
        }
        /// The file name without ".pdf".
        public var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    public static func isPDF(_ path: String) -> Bool { (path as NSString).pathExtension.lowercased() == "pdf" }

    /// Every PDF under the folders, changed most recently first. Hidden files and folders are skipped,
    /// and so is what is inside a package. A PDF found under two folders is listed once.
    public static func list(in folders: [String]) -> [Doc] {
        var docs: [Doc] = [], seen: Set<String> = []
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        for folder in folders {
            guard let walk = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: keys,
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walk where isPDF(url.path) {
                let values = try? url.resourceValues(forKeys: Set(keys))
                guard values?.isRegularFile == true, seen.insert(url.path).inserted else { continue }
                docs.append(Doc(path: url.path, modified: values?.contentModificationDate ?? .distantPast))
            }
        }
        return docs.sorted { $0.modified != $1.modified ? $0.modified > $1.modified : $0.path < $1.path }
    }

    /// The PDFs matching what is typed, best first; all of them, in the order given, when nothing is typed.
    public static func search(_ docs: [Doc], _ query: String) -> [Doc] {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? docs : Fuzzy.rank(query, docs, limit: .max, name: \.name)
    }
}
