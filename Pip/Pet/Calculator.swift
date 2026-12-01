import Foundation

/// Pip's `calculate` tool: everything counted rather than guessed — the time
/// now, how long until or since a date, a date some days or weeks away, sums,
/// and unit conversions. The brain is a language model: asked "how long till
/// then" about a date six weeks away, it said "11 months and 1 day".
/// Currency isn't here: rates change, so it stays a web search.
enum Calculator {

    /// One request: `kind` says which, `expression` is what to work out.
    static func run(kind: String, expression: String, now: Date = .now) -> String {
        let text = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind.lowercased() {
        case "now", "time":
            return "It's \(format(now, time: true))."
        case "date":
            return date(text, now: now)
        case "convert":
            return convert(text) ?? "I can't convert \"\(text)\" — for money, search the web for today's rate."
        case "math":
            if let value = math(text) { return "\(text) = \(show(value))" }
            if let converted = convert(text) { return converted }
            return "I couldn't work out \"\(text)\" — a sum needs numbers and + - * / ^ % (and nothing divided by 0)."
        default:
            // The brain's own word for it: a sum, else a conversion, else a date.
            if let value = math(text) { return "\(text) = \(show(value))" }
            if let converted = convert(text) { return converted }
            return date(text, now: now)
        }
    }

    // MARK: - Dates

    /// "20 Mar 2027" → how long until/since it; "90 days after 1 Dec 2026",
    /// "3 weeks from now", "in 10 days" → that date.
    static func date(_ text: String, now: Date = .now) -> String {
        let lowered = text.lowercased()
        let calendar = Calendar.current
        // An offset: "<n> <unit> (from|after|before) <date or now>", "in <n> <unit>", "<n> <unit> ago".
        let pattern = #"(?:^|\bin )(\d+(?:\.\d+)?)\s*(day|week|month|year)s?\s*(from|after|before|ago|later)?\s*(.*)$"#
        if let match = lowered.range(of: pattern, options: .regularExpression) {
            let parts = captures(String(lowered[match]), pattern)
            if parts.count == 4, let amount = Double(parts[0]) {
                let direction = parts[2], rest = parts[3].trimmingCharacters(in: .whitespaces)
                let base = rest.isEmpty || rest == "now" || rest == "today" ? now : detectDate(rest)
                if let base {
                    let sign = direction == "before" || direction == "ago" ? -1 : 1
                    let unit: Calendar.Component = ["day": .day, "week": .weekOfYear, "month": .month, "year": .year][parts[1]] ?? .day
                    if let result = calendar.date(byAdding: unit, value: sign * Int(amount.rounded()), to: base) {
                        let from = base == now ? "today" : format(base, time: false)
                        return "\(parts[0]) \(parts[1])\(amount == 1 ? "" : "s") \(sign < 0 ? "before" : "after") \(from) is "
                            + "\(format(result, time: false))."
                    }
                }
            }
        }
        // Two dates: the gap between them ("20 Mar 2027 - 1 Dec 2026", "from
        // 1 Mar to 15 Jul 2026"). Read apart: together, the detector read the
        // pair as one range and gave 20 Mar *2026*.
        let pair = text.replacingOccurrences(of: #"^\s*(?:between|from)\s+"#, with: "",
                                             options: [.regularExpression, .caseInsensitive])
            .components(separatedBy: #"\s+(?:-|–|to|and|until|till)\s+"#, regex: true)
        if pair.count == 2 {
            let ends = pair.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            let read = ends.map { $0 == "now" || $0 == "today" ? now : detectDate($0) }
            if let first = read[0], let second = read[1] {
                let days = abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: first),
                                                       to: calendar.startOfDay(for: second)).day ?? 0)
                let weeks = days >= 14 ? " (\(days / 7) weeks" + (days % 7 > 0 ? " and \(days % 7) days" : "") + ")" : ""
                return "\(days) day\(days == 1 ? "" : "s")\(weeks) between \(format(min(first, second), time: false)) "
                    + "and \(format(max(first, second), time: false))."
            }
        }
        guard let date = detectDate(text) else { return "I couldn't read \"\(text)\" as a date." }
        let hasTime = text.range(of: #"\d{1,2}[:.]\d{2}|\b\d{1,2}\s?(am|pm)\b"#,
                                 options: [.regularExpression, .caseInsensitive]) != nil
        let when = format(date, time: hasTime)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        if days == 0 { return "That's today: \(when)." }
        let count = abs(days)
        var span = "\(count) day\(count == 1 ? "" : "s")"
        if count >= 14 {
            let weeks = count / 7, rest = count % 7
            span += " (\(weeks) weeks" + (rest > 0 ? " and \(rest) day\(rest == 1 ? "" : "s")" : "") + ")"
        }
        if count >= 60 {
            let parts = calendar.dateComponents([.month, .day], from: calendar.startOfDay(for: min(now, date)),
                                                to: calendar.startOfDay(for: max(now, date)))
            span += ", about \(parts.month ?? 0) month\(parts.month == 1 ? "" : "s")"
                + ((parts.day ?? 0) > 0 ? " and \(parts.day ?? 0) days" : "")
        }
        return days > 0 ? "\(span) from now: \(when)." : "\(span) ago: \(when)."
    }

    private static func detectDate(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        return detector?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.date
    }

    private static func format(_ date: Date, time: Bool) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = time ? .short : .none
        return formatter.string(from: date)
    }

    private static func captures(_ text: String, _ pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return [] }
        return (1 ..< match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    // MARK: - Sums

    /// "1250*12 + 300", "15% of 2400", "(3+4)^2", "2,500 / 4": the value, or
    /// nil if it isn't a sum. A small parser of its own — NSExpression
    /// throws an Objective-C exception (a crash) on input it can't read.
    static func math(_ text: String) -> Double? {
        var source = text.lowercased()
            .replacingOccurrences(of: #"^(?:what is|what's|whats|calculate|how much is)\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: #"(?<=\d),(?=\d{3}\b)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d)\s*x\s*(?=[\d(])"#, with: "*", options: .regularExpression)
            .replacingOccurrences(of: "?", with: "").trimmingCharacters(in: .whitespaces)
        // "15% of 2400" → 15/100*2400
        source = source.replacingOccurrences(of: #"([\d.]+)\s*%\s*of\s*"#, with: "($1/100)*", options: .regularExpression)
        guard !source.isEmpty, source.range(of: #"^[\d\s.+\-*/^%()]+$"#, options: .regularExpression) != nil,
              source.contains(where: \.isNumber) else { return nil }
        var parser = Parser(Array(source.filter { !$0.isWhitespace }))
        guard let value = parser.expression(), parser.atEnd, value.isFinite else { return nil }
        return value
    }

    private struct Parser {
        let chars: [Character]
        var index = 0
        init(_ chars: [Character]) { self.chars = chars }
        var atEnd: Bool { index == chars.count }
        private var peek: Character? { index < chars.count ? chars[index] : nil }

        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while let op = peek, op == "+" || op == "-" {
                index += 1
                guard let next = term() else { return nil }
                value = op == "+" ? value + next : value - next
            }
            return value
        }
        mutating func term() -> Double? {
            guard var value = power() else { return nil }
            while let op = peek, op == "*" || op == "/" {
                index += 1
                guard let next = power() else { return nil }
                if op == "/" { guard next != 0 else { return nil }; value /= next } else { value *= next }
            }
            return value
        }
        mutating func power() -> Double? {
            guard let base = unary() else { return nil }
            if peek == "^" {
                index += 1
                guard let exponent = power() else { return nil }
                return pow(base, exponent)
            }
            return base
        }
        mutating func unary() -> Double? {
            if peek == "-" { index += 1; return unary().map { -$0 } }
            if peek == "+" { index += 1; return unary() }
            return primary()
        }
        mutating func primary() -> Double? {
            if peek == "(" {
                index += 1
                guard let value = expression(), peek == ")" else { return nil }
                index += 1
                return percent(value)
            }
            let start = index
            while let c = peek, c.isNumber || c == "." { index += 1 }
            guard index > start, let value = Double(String(chars[start ..< index])) else { return nil }
            return percent(value)
        }
        /// "50%" alone is 0.5.
        mutating func percent(_ value: Double) -> Double {
            guard peek == "%" else { return value }
            index += 1
            return value / 100
        }
    }

    private static func show(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
        let formatter = NumberFormatter()
        formatter.maximumFractionDigits = 6
        formatter.minimumFractionDigits = 0
        formatter.usesGroupingSeparator = false
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    // MARK: - Units

    /// "5 km to miles", "180 lb in kg", "30 c to f": exact, from Foundation's
    /// units. Nil when either unit isn't known (money is a web search).
    static func convert(_ text: String) -> String? {
        let lowered = text.lowercased().replacingOccurrences(of: "°", with: "")
        let parts = captures(lowered, #"(-?[\d.,]+)\s*([a-z/ ]+?)\s+(?:to|in|into|as)\s+([a-z/ ]+?)\s*\??$"#)
        guard parts.count == 3, let amount = Double(parts[0].replacingOccurrences(of: ",", with: "")),
              let from = unit(parts[1]), let to = unit(parts[2]), type(of: from) == type(of: to) else { return nil }
        let result = Measurement(value: amount, unit: from).converted(to: to)
        return "\(show(amount)) \(parts[1].trimmingCharacters(in: .whitespaces)) = \(show((result.value * 10_000).rounded() / 10_000)) "
            + parts[2].trimmingCharacters(in: .whitespaces)
    }

    /// The units people say, by the names they say them. A vocabulary,
    /// not a ranking rule: Foundation does the converting.
    private static func unit(_ name: String) -> Dimension? {
        let key = name.trimmingCharacters(in: .whitespaces)
        let singular = key.hasSuffix("s") && key.count > 3 && !key.hasSuffix("ss") ? String(key.dropLast()) : key
        let units: [String: Dimension] = [
            "km": UnitLength.kilometers, "kilometer": UnitLength.kilometers, "kilometre": UnitLength.kilometers,
            "m": UnitLength.meters, "meter": UnitLength.meters, "metre": UnitLength.meters,
            "cm": UnitLength.centimeters, "centimeter": UnitLength.centimeters, "centimetre": UnitLength.centimeters,
            "mm": UnitLength.millimeters, "mi": UnitLength.miles, "mile": UnitLength.miles,
            "ft": UnitLength.feet, "foot": UnitLength.feet, "feet": UnitLength.feet,
            "in": UnitLength.inches, "inch": UnitLength.inches, "inche": UnitLength.inches,
            "yd": UnitLength.yards, "yard": UnitLength.yards,
            "kg": UnitMass.kilograms, "kilo": UnitMass.kilograms, "kilogram": UnitMass.kilograms,
            "g": UnitMass.grams, "gram": UnitMass.grams, "lb": UnitMass.pounds, "lbs": UnitMass.pounds,
            "pound": UnitMass.pounds, "oz": UnitMass.ounces, "ounce": UnitMass.ounces, "stone": UnitMass.stones,
            "c": UnitTemperature.celsius, "celsius": UnitTemperature.celsius,
            "f": UnitTemperature.fahrenheit, "fahrenheit": UnitTemperature.fahrenheit, "k": UnitTemperature.kelvin,
            "kelvin": UnitTemperature.kelvin,
            "l": UnitVolume.liters, "liter": UnitVolume.liters, "litre": UnitVolume.liters,
            "ml": UnitVolume.milliliters, "milliliter": UnitVolume.milliliters, "millilitre": UnitVolume.milliliters,
            "gallon": UnitVolume.gallons, "gal": UnitVolume.gallons, "cup": UnitVolume.cups,
            "km/h": UnitSpeed.kilometersPerHour, "kmh": UnitSpeed.kilometersPerHour, "kph": UnitSpeed.kilometersPerHour,
            "mph": UnitSpeed.milesPerHour, "m/s": UnitSpeed.metersPerSecond,
            "hour": UnitDuration.hours, "hr": UnitDuration.hours, "minute": UnitDuration.minutes,
            "min": UnitDuration.minutes, "second": UnitDuration.seconds, "sec": UnitDuration.seconds,
            "gb": UnitInformationStorage.gigabytes, "mb": UnitInformationStorage.megabytes,
            "tb": UnitInformationStorage.terabytes, "kb": UnitInformationStorage.kilobytes,
        ]
        return units[key] ?? units[singular]
    }
}

private extension String {
    /// Split on a regular expression.
    func components(separatedBy pattern: String, regex: Bool) -> [String] {
        guard regex, let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return components(separatedBy: pattern)
        }
        var parts: [String] = []
        var start = startIndex
        for match in expression.matches(in: self, range: NSRange(startIndex..., in: self)) {
            guard let range = Range(match.range, in: self) else { continue }
            parts.append(String(self[start ..< range.lowerBound]))
            start = range.upperBound
        }
        parts.append(String(self[start...]))
        return parts
    }
}
