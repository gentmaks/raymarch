import Foundation

/// Sorting what a Wi-Fi scan finds into the list wifi:join shows.
public enum WiFi {
    public struct Network: Equatable, Sendable {
        public let ssid: String
        /// Signal strength in dBm, e.g. -50 (strong) to -90 (weak).
        public let rssi: Int
        /// It takes a password.
        public let secure: Bool
        /// It takes a user name too (802.1X), which only System Settings asks for.
        public let enterprise: Bool
        /// macOS has joined it before and kept its password.
        public var known = false
        public var current = false

        public init(ssid: String, rssi: Int, secure: Bool, enterprise: Bool = false, known: Bool = false, current: Bool = false) {
            self.ssid = ssid
            self.rssi = rssi
            self.secure = secure
            self.enterprise = enterprise
            self.known = known
            self.current = current
        }

        /// Signal as 0 to 100: -100 dBm and below is 0, -50 dBm and above is 100.
        public var strength: Int { min(100, max(0, (rssi + 100) * 2)) }

        /// Shown on the right of its row, e.g. "Saved · 72%".
        public var label: String {
            if current { return "Connected · \(strength)%" }
            let what = known ? "Saved" : enterprise ? "Enterprise" : secure ? "Password" : "Open"
            return "\(what) · \(strength)%"
        }
    }

    /// One network for each name, its strongest access point; those with no name are dropped. The
    /// connected one comes first, then saved ones, then the rest. Each group is in order of signal in
    /// steps of 10 dBm, then of name, so the rows hold still from one scan to the next.
    public static func list(_ seen: [Network], known: Set<String>, current: String?) -> [Network] {
        var best: [String: Network] = [:]
        for n in seen where !n.ssid.isEmpty {
            if let have = best[n.ssid], have.rssi >= n.rssi { continue }
            best[n.ssid] = n
        }
        let all = best.values.map { n -> Network in
            var n = n
            n.known = known.contains(n.ssid)
            n.current = n.ssid == current
            return n
        }
        func rank(_ n: Network) -> (Int, Int, Int) { (n.current ? 0 : 1, n.known ? 0 : 1, -Int((Double(n.rssi) / 10).rounded(.down))) }
        return all.sorted {
            let a = rank($0), b = rank($1)
            if a != b { return a < b }
            return $0.ssid.localizedCaseInsensitiveCompare($1.ssid) == .orderedAscending
        }
    }
}
