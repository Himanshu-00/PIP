import Foundation

/// Dates in a document that something is due on ("valid until 9 Feb 2027",
/// "payment due 1 Dec 2026"): found with `NSDataDetector` when
/// `DocumentNotes` describes the file, named by the brain in that same call,
/// kept in content.db's `dates` table and shown by `ComingUp`.
/// Design notes: Docs/history/Search.md.
enum FileDates {

    /// A date the text gives, with the deadline word beside it.
    struct Found: Sendable {
        let date: Date
        /// The deadline word as written near it ("valid until", "due").
        let word: String
        /// A few words around it, for the brain to name it from.
        let context: String
    }

    /// A kept date, with its name ("Visa expires").
    struct Named: Sendable {
        let date: Date
        let label: String
    }

    /// Posted when a file's dates are saved, so `ComingUp` looks again.
    static let changed = Notification.Name("FileDates.changed")

    /// Words that make a date a deadline, whole words only ("due", not "during").
    private static let deadline = try? NSRegularExpression(
        pattern: #"\b(valid until|check[- ]in|appointment|departure|deadline|expir\w*|payment|submi\w*|renew\w*|due)\b"#)
    /// A date that names its day: a month, a year, or 9/12.
    private static let absolute = try? NSRegularExpression(
        pattern: #"\d{1,2}[/.\-]\d{1,2}|\b\d{4}\b|\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)"#,
        options: .caseInsensitive)
    /// How far from the date a deadline word may sit, in characters.
    private static let reach = 50
    /// The most dates kept from one file: the 9B names a few well, not ten.
    static let most = 3

    /// Future dates within about a year that sit next to a deadline word,
    /// one per day, nearest first.
    static func find(in text: String, now: Date = Date()) -> [Found] {
        let sample = String(text.prefix(20_000))
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let whole = sample as NSString
        let lowered = sample.lowercased() as NSString
        let latest = now.addingTimeInterval(366 * 86_400)
        let calendar = Calendar.current
        var found: [Found] = []
        for match in detector.matches(in: sample, range: NSRange(location: 0, length: whole.length)) {
            // "until 9 Dec" and "due 9 Dec" come back as a span from now:
            // the date is its end.
            guard let begins = match.date else { continue }
            let date = match.duration > 0 ? begins.addingTimeInterval(match.duration) : begins
            guard date > now, date < latest,
                  // Absolute dates only: "Friday" or "tomorrow at 5pm" in an
                  // old letter means a day long gone.
                  absolute?.firstMatch(in: whole.substring(with: match.range),
                                       range: NSRange(location: 0, length: match.range.length)) != nil,
                  !found.contains(where: { calendar.isDate($0.date, inSameDayAs: date) }) else { continue }
            let start = max(0, match.range.location - reach)
            let end = min(whole.length, match.range.location + match.range.length + reach)
            let around = lowered.substring(with: NSRange(location: start, length: end - start))
            guard let hit = deadline?.firstMatch(in: around, range: NSRange(location: 0, length: (around as NSString).length))
            else { continue }
            let word = (around as NSString).substring(with: hit.range)
            let context = whole.substring(with: NSRange(location: start, length: end - start))
                .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            found.append(Found(date: date, word: word, context: context))
        }
        return Array(found.sorted { $0.date < $1.date }.prefix(most))
    }

    /// The brain's name for a date, at most five words; nil if it gave none.
    static func cleanLabel(_ label: String?) -> String? {
        guard let label else { return nil }
        let text = label.replacingOccurrences(of: #"^\s*\d+[.)]\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .\"'*-"))
        let words = text.split(separator: " ")
        let letters = text.lowercased().filter(\.isLetter)
        guard !words.isEmpty, words.count <= 5, !["none", "na", "unknown", "nothing"].contains(letters) else { return nil }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// When the brain gives no name: the file's kind and the deadline word
    /// ("Visa letter expires", "Invoice payment due").
    static func fallbackLabel(word: String, kind: String?) -> String {
        let said: String = if word == "valid until" || word.hasPrefix("expir") { "expires" }
            else if word == "payment" { "payment due" }
            else if word.hasPrefix("submi") { "submission due" }
            else if word.hasPrefix("renew") { "renewal due" }
            else if word.hasPrefix("check") { "check-in" }
            else { word }
        let what = kind.flatMap { $0.isEmpty ? nil : $0 } ?? "document"
        let label = what + " " + said
        return label.prefix(1).uppercased() + label.dropFirst()
    }

    /// "today", "tomorrow", "in 58 days".
    static func when(_ date: Date, from now: Date = Date()) -> String {
        let days = daysLeft(until: date, from: now)
        return days <= 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days"
    }

    /// Whole calendar days from today to the date's day.
    static func daysLeft(until date: Date, from now: Date = Date()) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: date)).day ?? 0
    }
}
