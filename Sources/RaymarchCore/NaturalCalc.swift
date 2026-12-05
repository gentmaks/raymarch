import Foundation

/// Exchange rates against one base currency, as fetched from open.er-api.com.
public struct CurrencyRates: Codable, Equatable, Sendable {
    public var base: String
    /// Units of each currency for one unit of `base`, by ISO code.
    public var rates: [String: Double]
    public var updated: Date

    public init(base: String, rates: [String: Double], updated: Date) {
        self.base = base
        self.rates = rates
        self.updated = updated
    }

    public func convert(_ amount: Double, from: String, to: String) -> Double? {
        guard let f = rate(from), let t = rate(to), f > 0 else { return nil }
        return amount / f * t
    }

    private func rate(_ code: String) -> Double? { code == base ? 1 : rates[code] }

    /// The reply of https://open.er-api.com/v6/latest/<base>.
    public static func parse(_ data: Data) -> CurrencyRates? {
        struct Reply: Decodable {
            let result: String
            let base_code: String
            let rates: [String: Double]
            let time_last_update_unix: Double
        }
        guard let r = try? JSONDecoder().decode(Reply.self, from: data), r.result == "success" else { return nil }
        return CurrencyRates(base: r.base_code, rates: r.rates, updated: Date(timeIntervalSince1970: r.time_last_update_unix))
    }
}

/// Answers typed in plain language: dates ("3 days from now", "next friday", "days until dec 25"),
/// units ("5 km to mi", "350f in c") and currencies ("$100 to eur", "20 euros in yen").
/// Plain arithmetic is left to Calculator; anything else is nil, so app search goes on as usual.
public enum NaturalCalc {
    public enum Kind: String, Sendable { case date, duration, unit, currency }

    public struct Answer: Equatable, Sendable {
        public let text: String
        public let kind: Kind
    }

    public static func evaluate(_ query: String, now: Date = Date(), calendar: Calendar = .current,
                                locale: Locale = .current, rates: CurrencyRates? = nil) -> Answer? {
        let q = normalize(query)
        guard !q.isEmpty else { return nil }
        if let a = DateMath(now: now, calendar: calendar, locale: locale).answer(q) { return a }
        if let a = units(q) { return a }
        if let rates, let (amount, from, to) = currencyQuery(q, rates: rates),
           let value = rates.convert(amount, from: from, to: to) {
            return Answer(text: "\(money(value)) \(to)", kind: .currency)
        }
        return nil
    }

    /// Whether the text asks for a currency conversion, so rates are worth fetching.
    public static func wantsRates(_ query: String) -> Bool {
        let q = normalize(query)
        return units(q) == nil && currencyQuery(q, rates: nil) != nil
    }

    // MARK: Text

    static func normalize(_ s: String) -> String {
        var q = s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        while let last = q.last, "?.!=".contains(last) { q.removeLast() }
        q = q.trimmingCharacters(in: .whitespaces)
        for prefix in ["what is the date ", "what date is ", "what day is ", "what is ", "what's ", "whats ", "when is ", "convert ", "how many ", "how much is ", "how much "] where q.hasPrefix(prefix) {
            q = String(q.dropFirst(prefix.count))
            break
        }
        return q
    }

    /// Words, with a number stuck to a word split off: "5km" -> "5", "km"; "100°f" -> "100", "°f".
    static func words(_ s: String) -> [String] {
        s.split(separator: " ").flatMap { w -> [String] in
            let w = String(w)
            guard let first = w.first, first.isNumber || first == "." else { return [w] }
            guard let cut = w.firstIndex(where: { !($0.isNumber || ".,_".contains($0)) }), cut != w.startIndex else { return [w] }
            // Arithmetic like 3*4 stays one word.
            if "+-*/^x()%".contains(w[cut]) { return [w] }
            return [String(w[..<cut]), String(w[cut...])]
        }
    }

    /// A number: digits (1,000.5), arithmetic (3*4), or words ("three", "twenty one", "a").
    static func amount(_ words: [String]) -> Double? {
        guard !words.isEmpty else { return nil }
        let joined = words.joined(separator: " ")
        let plain = joined.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "_", with: "")
        if let v = Double(plain), v.isFinite { return v }
        if let v = Calculator.evaluate(plain) { return v }
        return numberWords(words.flatMap { $0.split(separator: "-").map(String.init) })
    }

    private static let small: [String: Double] = [
        "zero": 0, "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
        "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
        "half": 0.5, "a couple": 2, "couple": 2, "a few": 3, "dozen": 12, "a dozen": 12,
    ]

    private static func numberWords(_ w: [String]) -> Double? {
        if let v = small[w.joined(separator: " ")] { return v }
        var total = 0.0, current = 0.0, any = false
        for word in w where word != "and" {
            if let v = small[word], v >= 1 || v == 0 { current += v }
            else if word == "hundred" { current = max(current, 1) * 100 }
            else if let scale = ["thousand": 1e3, "million": 1e6, "billion": 1e9][word] { total += max(current, 1) * scale; current = 0 }
            else { return nil }
            any = true
        }
        return any ? total + current : nil
    }

    /// Six significant digits, without trailing zeros.
    static func number(_ v: Double) -> String {
        guard v != 0 else { return "0" }
        if abs(v) >= 1e15 || abs(v) < 1e-6 { return String(format: "%.6g", v) }
        let digits = max(0, min(12, 5 - Int(floor(log10(abs(v))))))
        let scale = pow(10, Double(digits))
        return Calculator.format((v * scale).rounded() / scale)
    }

    static func money(_ v: Double) -> String {
        abs(v) >= 1 ? String(format: "%.2f", v) : number(v)
    }

    /// Splits "<left> to <right>" at a connector; each split is tried until `f` accepts one.
    static func split<T>(_ q: String, _ f: (String, String) -> T?) -> T? {
        for c in [" to ", " into ", " in ", " as ", " -> ", " => ", " → ", " = "] {
            var from = q.startIndex
            while let r = q.range(of: c, range: from..<q.endIndex) {
                if let t = f(String(q[..<r.lowerBound]), String(q[r.upperBound...]).trimmingCharacters(in: .whitespaces)) { return t }
                from = r.upperBound
            }
        }
        return nil
    }

    // MARK: Units

    private struct UnitEntry { let unit: Dimension; let symbol: String; let kind: ObjectIdentifier }

    private static let unitTable: [String: UnitEntry] = {
        var t: [String: UnitEntry] = [:]
        func add<U: Dimension>(_ unit: U, _ symbol: String, _ names: String...) {
            // The first unit to claim a name keeps it; the symbol as written also matches exactly (Mb vs MB).
            for n in [symbol] + names + [symbol.lowercased()] where t[n] == nil { t[n] = UnitEntry(unit: unit, symbol: symbol, kind: ObjectIdentifier(U.self)) }
        }
        // Length
        add(UnitLength.millimeters, "mm", "millimeter", "millimetre", "millimeters", "millimetres")
        add(UnitLength.centimeters, "cm", "centimeter", "centimetre", "centimeters", "centimetres")
        add(UnitLength.meters, "m", "meter", "metre", "meters", "metres")
        add(UnitLength.kilometers, "km", "kilometer", "kilometre", "kilometers", "kilometres", "kms")
        add(UnitLength.micrometers, "µm", "micrometer", "micron", "microns", "um")
        add(UnitLength.nanometers, "nm", "nanometer", "nanometers")
        add(UnitLength.inches, "in", "inch", "inches", "\"", "''")
        add(UnitLength.feet, "ft", "foot", "feet", "'")
        add(UnitLength.yards, "yd", "yard", "yards", "yds")
        add(UnitLength.miles, "mi", "mile", "miles")
        add(UnitLength.nauticalMiles, "nmi", "nautical mile", "nautical miles")
        add(UnitLength.lightyears, "ly", "light year", "light years", "lightyear", "lightyears")
        // Mass
        add(UnitMass.milligrams, "mg", "milligram", "milligrams")
        add(UnitMass.grams, "g", "gram", "grams", "gramme", "grammes", "gr")
        add(UnitMass.kilograms, "kg", "kilogram", "kilograms", "kilo", "kilos", "kgs")
        add(UnitMass.metricTons, "t", "tonne", "tonnes", "metric ton", "metric tons")
        add(UnitMass.shortTons, "ton", "tons", "short ton", "short tons")
        add(UnitMass.ounces, "oz", "ounce", "ounces")
        add(UnitMass.pounds, "lb", "lbs", "pound", "pounds")
        add(UnitMass.stones, "st", "stone", "stones")
        // Volume
        add(UnitVolume.milliliters, "mL", "ml", "milliliter", "millilitre", "milliliters", "millilitres")
        add(UnitVolume.centiliters, "cL", "cl", "centiliter", "centiliters")
        add(UnitVolume.deciliters, "dL", "dl", "deciliter", "deciliters")
        add(UnitVolume.liters, "L", "l", "liter", "litre", "liters", "litres")
        add(UnitVolume.cubicMeters, "m³", "m3", "cubic meter", "cubic meters", "cubic metre", "cubic metres")
        add(UnitVolume.cubicCentimeters, "cm³", "cm3", "cc", "cubic centimeter", "cubic centimeters")
        add(UnitVolume.cubicFeet, "ft³", "ft3", "cubic foot", "cubic feet")
        add(UnitVolume.cubicInches, "in³", "in3", "cubic inch", "cubic inches")
        add(UnitVolume.teaspoons, "tsp", "teaspoon", "teaspoons")
        add(UnitVolume.tablespoons, "tbsp", "tablespoon", "tablespoons")
        add(UnitVolume.fluidOunces, "fl oz", "fluid ounce", "fluid ounces", "floz")
        add(UnitVolume.cups, "cup", "cups")
        add(UnitVolume.pints, "pt", "pint", "pints")
        add(UnitVolume.quarts, "qt", "quart", "quarts")
        add(UnitVolume.gallons, "gal", "gallon", "gallons")
        add(UnitVolume.imperialGallons, "imp gal", "imperial gallon", "imperial gallons")
        // Temperature
        add(UnitTemperature.celsius, "°C", "c", "celsius", "centigrade", "degrees c", "degrees celsius", "deg c")
        add(UnitTemperature.fahrenheit, "°F", "f", "fahrenheit", "degrees f", "degrees fahrenheit", "deg f")
        add(UnitTemperature.kelvin, "K", "kelvin", "kelvins")
        // Speed
        add(UnitSpeed.kilometersPerHour, "km/h", "kph", "kmh", "kmph", "kilometers per hour", "kilometres per hour")
        add(UnitSpeed.milesPerHour, "mph", "miles per hour", "mi/h")
        add(UnitSpeed.metersPerSecond, "m/s", "meters per second", "metres per second", "mps")
        add(UnitSpeed.knots, "kn", "knot", "knots", "kt", "kts")
        // Area
        add(UnitArea.squareMeters, "m²", "m2", "sq m", "square meter", "square meters", "square metre", "square metres", "sqm")
        add(UnitArea.squareKilometers, "km²", "km2", "sq km", "square kilometer", "square kilometers")
        add(UnitArea.squareCentimeters, "cm²", "cm2", "sq cm", "square centimeter", "square centimeters")
        add(UnitArea.squareFeet, "ft²", "ft2", "sq ft", "square foot", "square feet", "sqft")
        add(UnitArea.squareInches, "in²", "in2", "sq in", "square inch", "square inches")
        add(UnitArea.squareMiles, "mi²", "mi2", "sq mi", "square mile", "square miles")
        add(UnitArea.acres, "ac", "acre", "acres")
        add(UnitArea.hectares, "ha", "hectare", "hectares")
        // Duration
        add(UnitDuration.milliseconds, "ms", "millisecond", "milliseconds")
        add(UnitDuration.seconds, "s", "sec", "secs", "second", "seconds")
        add(UnitDuration.minutes, "min", "mins", "minute", "minutes")
        add(UnitDuration.hours, "h", "hr", "hrs", "hour", "hours")
        add(UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400)), "days", "day", "d")
        add(UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800)), "weeks", "week", "wk", "wks", "w")
        add(UnitDuration(symbol: "yr", converter: UnitConverterLinear(coefficient: 31_557_600)), "years", "year", "yr", "yrs")
        // Data
        add(UnitInformationStorage.bytes, "B", "bytes", "byte")
        add(UnitInformationStorage.bits, "bit", "bits")
        add(UnitInformationStorage.kilobytes, "kB", "KB", "kilobyte", "kilobytes")
        add(UnitInformationStorage.megabytes, "MB", "megabyte", "megabytes")
        add(UnitInformationStorage.gigabytes, "GB", "gigabyte", "gigabytes")
        add(UnitInformationStorage.terabytes, "TB", "terabyte", "terabytes")
        add(UnitInformationStorage.kibibytes, "KiB", "kibibyte", "kibibytes")
        add(UnitInformationStorage.mebibytes, "MiB", "mebibyte", "mebibytes")
        add(UnitInformationStorage.gibibytes, "GiB", "gibibyte", "gibibytes")
        add(UnitInformationStorage.megabits, "Mb", "megabit", "megabits", "mbit")
        add(UnitInformationStorage.gigabits, "Gb", "gigabit", "gigabits", "gbit")
        // Energy and power
        add(UnitEnergy.joules, "J", "joule", "joules")
        add(UnitEnergy.kilojoules, "kJ", "kilojoule", "kilojoules")
        add(UnitEnergy.calories, "cal", "calorie", "calories")
        add(UnitEnergy.kilocalories, "kcal", "kilocalorie", "kilocalories", "cals", "food calories")
        add(UnitEnergy.kilowattHours, "kWh", "kilowatt hour", "kilowatt hours")
        add(UnitPower.watts, "W", "watt", "watts")
        add(UnitPower.kilowatts, "kW", "kilowatt", "kilowatts")
        add(UnitPower.horsepower, "hp", "horsepower")
        // Pressure
        add(UnitPressure.bars, "bar", "bars")
        add(UnitPressure.kilopascals, "kPa", "kilopascal", "kilopascals")
        add(UnitPressure.hectopascals, "hPa", "hectopascal", "hectopascals", "mbar", "millibar")
        add(UnitPressure.poundsForcePerSquareInch, "psi")
        add(UnitPressure(symbol: "atm", converter: UnitConverterLinear(coefficient: 101_325)), "atm", "atmosphere", "atmospheres")
        add(UnitPressure.millimetersOfMercury, "mmHg")
        // Angle
        add(UnitAngle.degrees, "°", "deg", "degree", "degrees")
        add(UnitAngle.radians, "rad", "radian", "radians")
        add(UnitAngle.revolutions, "rev", "revolution", "revolutions", "turn", "turns")
        // Fuel
        add(UnitFuelEfficiency.milesPerGallon, "mpg", "miles per gallon")
        add(UnitFuelEfficiency.litersPer100Kilometers, "L/100km", "l/100 km", "liters per 100 km")
        return t
    }()

    private static func unit(_ name: String) -> UnitEntry? {
        let n = name.trimmingCharacters(in: .whitespaces)
        if let u = unitTable[n] { return u }
        // Symbols keep their case for data (Mb vs MB); the rest are lowercase.
        if let u = unitTable[n.lowercased()] { return u }
        return nil
    }

    static func units(_ q: String) -> Answer? {
        split(q) { left, right -> Answer? in
            guard let to = unit(right) else { return nil }
            let w = words(left)
            for j in stride(from: w.count - 1, through: 1, by: -1) {
                guard let from = unit(w[j...].joined(separator: " ")), let n = amount(Array(w[..<j])) else { continue }
                guard from.kind == to.kind else { return nil }
                let v = to.unit.converter.value(fromBaseUnitValue: from.unit.converter.baseUnitValue(fromValue: n))
                guard v.isFinite else { return nil }
                return Answer(text: "\(number(v)) \(to.symbol)", kind: .unit)
            }
            return nil
        }
    }

    // MARK: Currencies

    private static let currencyNames: [String: String] = [
        "$": "USD", "us$": "USD", "dollar": "USD", "dollars": "USD", "bucks": "USD",
        "€": "EUR", "euro": "EUR", "euros": "EUR",
        "£": "GBP", "pound": "GBP", "pounds": "GBP", "quid": "GBP", "sterling": "GBP",
        "¥": "JPY", "yen": "JPY", "yuan": "CNY", "rmb": "CNY", "renminbi": "CNY",
        "₹": "INR", "rupee": "INR", "rupees": "INR", "₩": "KRW", "won": "KRW",
        "franc": "CHF", "francs": "CHF", "peso": "MXN", "pesos": "MXN", "r$": "BRL", "real": "BRL", "reais": "BRL",
        "₽": "RUB", "ruble": "RUB", "rubles": "RUB", "rouble": "RUB", "roubles": "RUB", "₺": "TRY", "lira": "TRY",
        "₪": "ILS", "shekel": "ILS", "shekels": "ILS", "c$": "CAD", "a$": "AUD", "nz$": "NZD", "hk$": "HKD",
        "₱": "PHP", "₫": "VND", "zloty": "PLN", "złoty": "PLN", "krona": "SEK", "kronor": "SEK", "krone": "NOK",
        "baht": "THB", "rand": "ZAR", "dirham": "AED", "dirhams": "AED", "riyal": "SAR",
    ]
    private static let commonCodes: Set<String> = [
        "USD", "EUR", "GBP", "JPY", "CNY", "INR", "KRW", "CHF", "MXN", "BRL", "RUB", "TRY", "ILS", "CAD", "AUD",
        "NZD", "HKD", "SGD", "PHP", "VND", "PLN", "SEK", "NOK", "DKK", "THB", "ZAR", "AED", "SAR", "CZK", "HUF",
        "IDR", "MYR", "TWD", "ARS", "CLP", "COP", "EGP", "NGN", "ISK", "RON", "UAH",
    ]
    private static let symbolPrefixes = ["us$", "nz$", "hk$", "c$", "a$", "r$", "$", "€", "£", "¥", "₹", "₩", "₽", "₺", "₪", "₱", "₫"]

    private static func currency(_ name: String, _ rates: CurrencyRates?) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces)
        if let c = currencyNames[n] { return c }
        let code = n.uppercased()
        guard code.count == 3, code.allSatisfy(\.isLetter) else { return nil }
        if let rates { return rates.rates[code] != nil || rates.base == code ? code : nil }
        return commonCodes.contains(code) ? code : nil
    }

    static func currencyQuery(_ q: String, rates: CurrencyRates?) -> (Double, String, String)? {
        split(q) { left, right -> (Double, String, String)? in
            guard let to = currency(right, rates) else { return nil }
            let l = left.trimmingCharacters(in: .whitespaces)
            // "$100", "€20"
            for p in symbolPrefixes where l.hasPrefix(p) {
                if let n = amount(words(String(l.dropFirst(p.count)).trimmingCharacters(in: .whitespaces))), let from = currencyNames[p] { return (n, from, to) }
            }
            // "100 usd", "20 euros", "100$"
            let w = words(l)
            for j in stride(from: w.count - 1, through: 1, by: -1) {
                if let from = currency(w[j...].joined(separator: " "), rates), let n = amount(Array(w[..<j])) { return (n, from, to) }
            }
            if let last = l.last, let from = currencyNames[String(last)], let n = amount(words(String(l.dropLast()))) { return (n, from, to) }
            return nil
        }
    }
}

// MARK: Dates

/// Date arithmetic in plain words, against a fixed now and calendar.
struct DateMath {
    let now: Date
    let calendar: Calendar
    let locale: Locale

    private enum Step { case seconds(Double), component(Calendar.Component, Int) }

    private static let durations: [String: (Calendar.Component, Double)] = {
        var t: [String: (Calendar.Component, Double)] = [:]
        for (names, c, secs) in [
            (["second", "seconds", "sec", "secs", "s"], Calendar.Component.second, 1.0),
            (["minute", "minutes", "min", "mins"], .minute, 60),
            (["hour", "hours", "hr", "hrs", "h"], .hour, 3600),
            (["day", "days", "d"], .day, 86_400),
            (["week", "weeks", "wk", "wks", "w"], .weekOfYear, 604_800),
            (["fortnight", "fortnights"], .weekOfYear, 1_209_600),
            (["month", "months", "mo", "mos"], .month, 2_629_800),
            (["year", "years", "yr", "yrs", "y"], .year, 31_557_600),
            (["decade", "decades"], .year, 315_576_000),
        ] { for n in names { t[n] = (c, secs) } }
        return t
    }()

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    func answer(_ q: String) -> NaturalCalc.Answer? {
        if let a = span(q) { return a }
        guard let (date, time) = point(q) else { return nil }
        return NaturalCalc.Answer(text: format(date, time: time), kind: .date)
    }

    func format(_ d: Date, time: Bool) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateStyle = .full
        f.timeStyle = time ? .short : .none
        return f.string(from: d)
    }

    // "days until dec 25", "weeks since jan 1 2020", "days between X and Y", "hours from X to Y"
    private func span(_ q: String) -> NaturalCalc.Answer? {
        let w = q.split(separator: " ").map(String.init)
        guard w.count >= 3, let (component, secs) = Self.durations[w[0]], w[0].count > 2 else { return nil }
        let rest = w[2...].joined(separator: " ")
        var a: Date, b: Date, time = false
        switch w[1] {
        case "until", "till", "til", "to", "before":
            guard let (d, t) = point(rest) else { return nil }
            a = now; b = d; time = t
            // A date without a year that has passed means the next one.
            if b < calendar.startOfDay(for: now), rest.range(of: #"\d{4}"#, options: .regularExpression) == nil,
               let next = calendar.date(byAdding: .year, value: 1, to: b) { b = next }
        case "since", "after":
            guard let (d, t) = point(rest) else { return nil }
            a = d; b = now; time = t
        case "between", "from":
            let sep = w[1] == "between" ? " and " : " to "
            guard let r = rest.range(of: sep), let (d1, t1) = point(String(rest[..<r.lowerBound])),
                  let (d2, t2) = point(String(rest[r.upperBound...])) else { return nil }
            a = d1; b = d2; time = t1 || t2
        default: return nil
        }
        if !time && secs >= 86_400 { a = calendar.startOfDay(for: a); b = calendar.startOfDay(for: b) }
        let value: Double
        if component == .month || component == .year {
            // Calendar months and years; a decade is ten of them.
            let c = calendar.dateComponents([component], from: min(a, b), to: max(a, b))
            value = Double(c.value(for: component) ?? 0) / (secs > 100_000_000 ? 10 : 1)
        } else {
            value = abs(b.timeIntervalSince(a)) / secs
        }
        let name = w[0].hasSuffix("s") ? w[0] : w[0] + "s"
        return NaturalCalc.Answer(text: "\(NaturalCalc.number(value)) \(value == 1 ? String(name.dropLast()) : name)", kind: .duration)
    }

    /// A moment, and whether its time of day matters.
    func point(_ q: String) -> (Date, Bool)? {
        let w = NaturalCalc.words(q)
        guard !w.isEmpty else { return nil }
        let today = calendar.startOfDay(for: now)

        switch w.joined(separator: " ") {
        case "today": return (today, false)
        case "now", "right now": return (now, true)
        case "tomorrow": return (add(.component(.day, 1), to: today), false)
        case "yesterday": return (add(.component(.day, -1), to: today), false)
        case "day after tomorrow", "the day after tomorrow": return (add(.component(.day, 2), to: today), false)
        case "day before yesterday", "the day before yesterday": return (add(.component(.day, -2), to: today), false)
        case "christmas", "xmas": return nextDate(month: 12, day: 25)
        case "new year", "new years", "new year's", "new years day", "new year's day": return nextDate(month: 1, day: 1)
        case "halloween": return nextDate(month: 10, day: 31)
        default: break
        }

        // "next friday", "last monday", "this saturday", "next week", "next month", "last year"
        if w.count == 2, ["next", "last", "this", "coming"].contains(w[0]) {
            if let i = Self.weekday(w[1]) { return (weekday(i, w[0]), false) }
            if ["week", "month", "year"].contains(w[1]), let (c, _) = Self.durations[w[1]] {
                return (add(.component(c, w[0] == "last" ? -1 : w[0] == "this" ? 0 : 1), to: today), false)
            }
        }

        // "in 3 days", "in two weeks"
        if w[0] == "in", let (step, time) = offset(Array(w.dropFirst())) { return (add(step, to: time ? now : today), time) }

        // "3 days from now", "a week ago", "2 weeks from friday", "3 days before christmas", "5 days later"
        for (i, word) in w.enumerated() where i >= 1 {
            let tail = Array(w[(i + 1)...]).joined(separator: " ")
            let sign: Int
            var base: (Date, Bool)?
            switch word {
            case "ago", "earlier", "back": guard tail.isEmpty else { continue }; sign = -1; base = (now, true)
            case "later", "hence", "from now", "after now": guard tail.isEmpty else { continue }; sign = 1; base = (now, true)
            case "from", "after": sign = 1; base = tail == "now" ? (now, true) : tail == "today" ? (today, false) : point(tail)
            case "before": sign = -1; base = tail == "now" ? (now, true) : point(tail)
            default: continue
            }
            guard let (step, time) = offset(Array(w[..<i]), sign: sign), let (b, _) = base else { continue }
            // Whole days stay whole days: "3 days from now" is a date; "3 hours from now" a time.
            return time ? (add(step, to: b), true) : (add(step, to: calendar.startOfDay(for: b)), false)
        }

        // "today + 3 days", "dec 25 - 2 weeks", "tomorrow plus 1 week"
        for (i, word) in w.enumerated() where i >= 1 && ["+", "-", "plus", "minus"].contains(word) {
            guard let (b, bTime) = point(w[..<i].joined(separator: " ")),
                  let (step, time) = offset(Array(w[(i + 1)...]), sign: ["-", "minus"].contains(word) ? -1 : 1) else { continue }
            return (add(step, to: b), time || bTime)
        }

        return explicit(q)
    }

    /// "3 days", "a week", "two and a half hours" -> a step and whether it is finer than a day.
    private func offset(_ w: [String], sign: Int = 1) -> (Step, Bool)? {
        guard w.count >= 2, let (c, secs) = Self.durations[w[w.count - 1]], let n = NaturalCalc.amount(Array(w.dropLast())) else { return nil }
        let time = secs < 86_400
        let v = n * Double(sign)
        if c == .month || c == .year || c == .day || c == .weekOfYear, v == v.rounded() {
            let multiplier = secs == 1_209_600 ? 2 : secs == 315_576_000 ? 10 : 1
            return (.component(c, Int(v) * multiplier), time)
        }
        return (.seconds(v * secs), time || v != v.rounded())
    }

    private func add(_ step: Step, to d: Date) -> Date {
        switch step {
        case .seconds(let s): return d.addingTimeInterval(s)
        case .component(let c, let n): return calendar.date(byAdding: c, value: n, to: d) ?? d
        }
    }

    private static func weekday(_ s: String) -> Int? {
        weekdays.firstIndex { $0 == s || ($0.hasPrefix(s) && s.count >= 3) }.map { $0 + 1 }
    }

    /// next: the one after this week's; last: the one before today; this/coming: the next one from today.
    private func weekday(_ target: Int, _ which: String) -> Date {
        let today = calendar.startOfDay(for: now)
        let current = calendar.component(.weekday, from: today)
        var delta = (target - current + 7) % 7
        switch which {
        case "last": delta = delta == 0 ? -7 : delta - 7
        case "next": if delta == 0 { delta = 7 }
        default: break
        }
        return calendar.date(byAdding: .day, value: delta, to: today) ?? today
    }

    private func nextDate(month: Int, day: Int) -> (Date, Bool)? {
        let today = calendar.startOfDay(for: now)
        guard let d = calendar.nextDate(after: today.addingTimeInterval(-1), matching: DateComponents(month: month, day: day), matchingPolicy: .nextTime) else { return nil }
        return (d, false)
    }

    /// "dec 25", "12/25/2026", "march 3 2027 at 5pm": dates Foundation finds, if they fill the text.
    private func explicit(_ q: String) -> (Date, Bool)? {
        guard q.contains(where: \.isNumber), q.count >= 3 else { return nil }
        let hasMonth = Self.months.contains { q.contains($0) } || q.contains("/") || q.contains("-")
        guard hasMonth, let detector = Self.detector else { return nil }
        let ns = q as NSString
        guard let m = detector.firstMatch(in: q, range: NSRange(location: 0, length: ns.length)), let date = m.date,
              m.range.length >= ns.length - 3 else { return nil }
        let time = q.contains(":") || q.contains("am") || q.contains("pm") || q.contains(" at ")
        return (time ? date : calendar.startOfDay(for: date), time)
    }
}
