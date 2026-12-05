import Foundation
import Testing
@testable import RaymarchCore

@Suite struct NaturalCalcTests {
    // Saturday, December 5, 2026, 14:30 UTC
    let now = Date(timeIntervalSince1970: 1_796_481_000)
    var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    let locale = Locale(identifier: "en_US")

    func ask(_ q: String, rates: CurrencyRates? = nil) -> String? {
        NaturalCalc.evaluate(q, now: now, calendar: calendar, locale: locale, rates: rates)?.text
    }

    @Test func nowIsKnown() {
        #expect(ask("today") == "Saturday, December 5, 2026")
    }

    @Test func dates() {
        #expect(ask("3 days from now") == "Tuesday, December 8, 2026")
        #expect(ask("three days from now") == "Tuesday, December 8, 2026")
        #expect(ask("in two weeks") == "Saturday, December 19, 2026")
        #expect(ask("a week ago") == "Saturday, November 28, 2026")
        #expect(ask("tomorrow") == "Sunday, December 6, 2026")
        #expect(ask("next friday") == "Friday, December 11, 2026")
        #expect(ask("last monday") == "Monday, November 30, 2026")
        #expect(ask("next month") == "Tuesday, January 5, 2027")
        #expect(ask("today + 1 year") == "Sunday, December 5, 2027")
        #expect(ask("2 weeks after christmas") == "Friday, January 8, 2027")
        #expect(ask("what is 100 days from today?") == "Monday, March 15, 2027")
        #expect(ask("3 hours from now") == "Saturday, December 5, 2026 at 5:30\u{202F}PM")
    }

    @Test func spans() {
        #expect(ask("days until christmas") == "20 days")
        #expect(ask("how many days until christmas") == "20 days")
        #expect(ask("weeks until christmas") == "2.85714 weeks")
        #expect(ask("days since dec 1 2026") == "4 days")
        #expect(ask("days between jan 1 2026 and dec 25 2026") == "358 days")
    }

    @Test func units() {
        #expect(ask("5 km to mi") == "3.10686 mi")
        #expect(ask("5km in miles") == "3.10686 mi")
        #expect(ask("350f in c") == "176.667 °C")
        #expect(ask("100 °c to f") == "212 °F")
        #expect(ask("10 pounds to kg") == "4.53592 kg")
        #expect(ask("2 cups in ml") == "480 mL")
        #expect(ask("60 mph to km/h") == "96.5606 km/h")
        #expect(ask("1 gb to mb") == "1000 MB")
        #expect(ask("6 ft in cm") == "182.88 cm")
        #expect(ask("2 days in hours") == "48 h")
        #expect(ask("twenty one meters to feet") == "68.8976 ft")
        #expect(ask("5 km to kg") == nil)
    }

    @Test func currencies() {
        let rates = CurrencyRates(base: "USD", rates: ["EUR": 0.9, "GBP": 0.8, "JPY": 150], updated: now)
        #expect(ask("100 usd to eur", rates: rates) == "90.00 EUR")
        #expect(ask("$100 in eur", rates: rates) == "90.00 EUR")
        #expect(ask("20 euros to yen", rates: rates) == "3333.33 JPY")
        #expect(ask("10 pounds to dollars", rates: rates) == "12.50 USD")
        #expect(ask("100 usd to eur") == nil)
        #expect(NaturalCalc.wantsRates("100 usd to eur"))
        #expect(!NaturalCalc.wantsRates("5 km to mi"))
    }

    @Test func leavesOtherTextAlone() {
        for q in ["safari", "1 + 2", "notes to self", "", "42", "mail", "find my", "in", "monday"] {
            #expect(ask(q) == nil, "\(q)")
        }
    }

    @Test func parsesRates() {
        let json = #"{"result":"success","base_code":"USD","time_last_update_unix":1796428800,"rates":{"USD":1,"EUR":0.9}}"#
        #expect(CurrencyRates.parse(Data(json.utf8))?.rates["EUR"] == 0.9)
    }
}
