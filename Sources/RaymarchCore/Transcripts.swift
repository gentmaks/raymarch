import Foundation

/// One transcription from raymarch-transcribe (github: raymarch-transcribe), which records the
/// microphone and transcribes it with NVIDIA Parakeet on device.
public struct Transcript: Codable, Equatable, Sendable {
    public let id: String
    public let date: Date
    /// Seconds of audio.
    public let duration: Double
    public let text: String
}

public enum Transcripts {
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// What `raymarch-transcribe history --json` prints: an array, newest first.
    public static func history(_ data: Data) -> [Transcript] {
        (try? decoder.decode([Transcript].self, from: data)) ?? []
    }

    /// What `raymarch-transcribe record` prints when stopped: one object on its last line.
    public static func recorded(_ data: Data) -> Transcript? {
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        guard let last = lines.last else { return nil }
        return try? decoder.decode(Transcript.self, from: Data(last.utf8))
    }

    /// A model raymarch-transcribe runs, as its "models" lines give it: the speech model, and the
    /// vocabulary model, needed only when there are vocabulary words.
    public struct Model: Decodable, Equatable, Sendable {
        public let id: String
        public let name: String
        /// Size of the download.
        public var megabytes: Int?
        public var needed = true
        /// installed, missing, downloading, preparing (built after a download, the first time only) or failed.
        public var state: String
        /// Of the download, while downloading.
        public var percent: Int?

        public init(id: String, name: String, megabytes: Int? = nil, needed: Bool = true, state: String, percent: Int? = nil) {
            self.id = id; self.name = name; self.megabytes = megabytes; self.needed = needed; self.state = state; self.percent = percent
        }

        /// Recording waits for it.
        public var busy: Bool { needed && (state == "downloading" || state == "preparing") }

        private var size: String { megabytes.map { "\($0) MB" } ?? "" }

        /// "downloading 42% of 460 MB", "installed", …
        public var status: String {
            switch state {
            case "installed": return "installed"
            case "downloading": return "downloading \(percent ?? 0)%" + (megabytes == nil ? "" : " of \(size)")
            case "preparing": return "preparing, first time only"
            case "failed": return "download failed"
            default: return needed ? ("not installed " + size).trimmingCharacters(in: .whitespaces) : "not needed: no vocabulary"
            }
        }

        /// The row at the top of the root search: "Downloading Parakeet TDT 0.6B v3: 42% of 460 MB".
        public var progressTitle: String {
            state == "preparing" ? "Preparing \(name), first time only"
                : "Downloading \(name): \(percent ?? 0)%" + (megabytes == nil ? "" : " of \(size)")
        }
    }

    /// What the menu bar shows while models are on their way: "42%" for the one downloading, "…" while it is prepared; nil = nothing to wait for.
    public static func progress(_ models: [Model]) -> String? {
        guard let m = models.first(where: { $0.busy && $0.state == "downloading" }) ?? models.first(where: \.busy) else { return nil }
        return m.state == "downloading" ? "\(m.percent ?? 0)%" : "…"
    }

    /// One line from `raymarch-transcribe serve`: models (which there are, and how far a download is),
    /// ready, live (the microphone is on), done or error.
    public struct ServerEvent: Decodable, Sendable {
        public let event: String
        public var models: [Model]?
        public var entry: Transcript?
        public var message: String?
        public var ms: Int?
    }

    public static func event(_ line: Data) -> ServerEvent? {
        try? decoder.decode(ServerEvent.self, from: line)
    }

    /// "4 s", "1 min 5 s".
    public static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s < 60 ? "\(s) s" : "\(s / 60) min \(s % 60) s"
    }
}
