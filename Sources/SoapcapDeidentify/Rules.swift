import Foundation

/// Three fixed rules for things the model misses or only partly covers.
public enum Rules {
    // Case-sensitive on purpose: lowercase "may"/"march" are ordinary words; a
    // capitalized sentence-initial "May" is the one known false positive.
    private static let month = try! NSRegularExpression(
        pattern: #"\b(?:January|February|March|April|May|June|July|August|September|October|November|December)(?:\s+\d{1,2}(?:st|nd|rd|th)?)?\b"#)
    // Counts digits (7+) rather than matching a phone layout, because
    // speech-to-text groups digits inconsistently ("123-456789" for a spoken SSN).
    private static let longNumber = try! NSRegularExpression(
        pattern: #"(?<![\w-])(?=(?:-?\d){7})\d+(?:-\d+)*(?![\w-])"#)

    // Two capitals with periods: "J.D.", "J.D.'s", "J. D.", and "J.D" where the
    // last period was lost. Apple's recognizer writes only people's initials and
    // a few places so; "OCD", "ER" or "AA" come without. Three letters or more
    // are left alone: "O.C.D." is likelier than somebody's three initials.
    private static let twoCapitals = try! NSRegularExpression(
        pattern: #"(?<![\w.])[A-Z]\.(?:[A-Z]| [A-Z](?=\.))(?!\w|\.\w)"#)
    /// What is no person's, should it ever come with periods: a note is about
    /// some of these, and to lose one changes it.
    private static let notInitials: Set<String> = [
        "US", "UK", "EU", "UN", "DC", "LA", "NY", "AA", "NA", "ER", "IV", "TV", "HR", "ID", "MD", "RN", "GP", "PT", "OT", "OB", "MS", "TB", "GI", "ED",
        "OD", "IQ", "VA", "AM", "PM",
    ]

    /// Month names (with a day, if one follows) as DATE; numbers of seven or
    /// more digits as PHONE when there are exactly 7 or 10, otherwise ID_NUM;
    /// two initials as INITIALS, a label of their own, so that they never pass
    /// for a name found by a model that has stopped working.
    public static func spans(in text: String) -> [Span] {
        let months = matches(of: month, in: text).map { Span($0, "DATE") }
        let numbers = matches(of: longNumber, in: text).map { range -> Span in
            let digits = text[range].filter(\.isNumber).count
            return Span(range, digits == 7 || digits == 10 ? "PHONE" : "ID_NUM")
        }
        let people = matches(of: twoCapitals, in: text).filter { !notInitials.contains(text[$0].filter(\.isLetter)) }
        // Unsure, so that a name the model finds there keeps its label.
        return months + numbers + people.map { Span($0, "INITIALS", confidence: 0.5) }
    }

    static func matches(of regex: NSRegularExpression, in text: String) -> [Range<String.Index>] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }
}
