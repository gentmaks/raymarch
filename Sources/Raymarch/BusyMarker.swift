import Foundation

/// A file that says Raymarch is in the middle of something a restart would lose (a recording or its
/// transcription). It holds Raymarch's process ID; scripts/install.sh waits while it is there and
/// that process lives, so an agent's make install doesn't cut a recording off.
enum BusyMarker {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/dev.raymarch.Raymarch/busy")

    static func set(_ busy: Bool) {
        if busy {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? String(ProcessInfo.processInfo.processIdentifier).write(to: url, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
