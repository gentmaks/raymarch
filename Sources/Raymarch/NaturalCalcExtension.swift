import AppKit
import RaymarchCore

/// Plain-language answers in the root search: dates, units and currencies (NaturalCalc). Choosing one copies it.
/// Exchange rates come from open.er-api.com (no account), cached on disk and refreshed twice a day.
@MainActor
final class NaturalCalcExtension: LauncherExtension {
    static let id = "natural_calc"
    private let host: ExtensionHost
    private var currencies = true
    private var rates: CurrencyRates?
    private var fetching = false
    /// When the rates were fetched (the cache file's date), and when a fetch was last tried.
    private var fetchedAt: Date?, lastTry: Date?

    private static let ratesURL = URL(string: "https://open.er-api.com/v6/latest/USD")!
    private static let maxAge: TimeInterval = 12 * 3600
    private static let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("raymarch/currency-rates.json")

    init(host: ExtensionHost) { self.host = host }

    func apply(_ s: ExtensionSettings) throws {
        currencies = try s.bool("currencies")
        if currencies, rates == nil, let data = try? Data(contentsOf: Self.cacheURL) {
            rates = try? JSONDecoder().decode(CurrencyRates.self, from: data)
            fetchedAt = (try? FileManager.default.attributesOfItem(atPath: Self.cacheURL.path))?[.modificationDate] as? Date
        }
    }

    func lead(for query: String) -> [PanelItem] {
        if currencies, NaturalCalc.wantsRates(query) { fetchRatesIfOld() }
        guard let answer = NaturalCalc.evaluate(query, rates: currencies ? rates : nil) else { return [] }
        let fallback = switch answer.kind {
        case .date: "calendar"
        case .duration: "hourglass"
        case .unit: "ruler"
        case .currency: "dollarsign.circle"
        }
        let text = answer.text
        return [PanelItem(title: text, iconPath: nil, symbol: host.symbol(Self.qualified(answer.kind.rawValue), fallback), kind: .calculator) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }]
    }

    /// Fetches rates when there are none or they are older than maxAge; a failed try waits a minute.
    private func fetchRatesIfOld() {
        let now = Date()
        if rates != nil, let fetchedAt, now.timeIntervalSince(fetchedAt) < Self.maxAge { return }
        guard !fetching, lastTry.map({ now.timeIntervalSince($0) > 60 }) ?? true else { return }
        fetching = true
        lastTry = Date()
        Task { [weak self] in
            let fetched = try? await URLSession.shared.data(from: Self.ratesURL)
            let parsed = fetched.flatMap { CurrencyRates.parse($0.0) }
            guard let self else { return }
            fetching = false
            guard let parsed else { NSLog("raymarch: natural_calc: could not fetch exchange rates"); return }
            rates = parsed
            fetchedAt = Date()
            if let data = try? JSONEncoder().encode(parsed) {
                try? FileManager.default.createDirectory(at: Self.cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: Self.cacheURL)
            }
            host.refresh("apps")
        }
    }
}
