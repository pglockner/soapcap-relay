import Foundation

enum RepeatPlaces {
    /// The one label that is followed. The model's cities, states, counties
    /// and countries all come as it. A street address, a postcode or
    /// coordinates have labels of their own, and are hardly said twice.
    static let followed = "LOCATION"

    /// Words that begin a place and are none by themselves. The model often
    /// finds only them: "New" of "New Zealand", "Little" of "Little Rock". Two
    /// words are here only if they are no place either, so what is found as
    /// "Little Rock" or "Salt Lake" is whole.
    private static let beginnings: Set<Substring> = [
        "New", "Old", "North", "South", "East", "West", "Northern", "Southern", "Eastern", "Western", "Central", "Upper", "Lower",
        "Great", "Grand", "Big", "Little", "Long", "United",
        "San", "Santa", "Santo", "Saint", "St", "Los", "Las", "El", "La", "Des", "Le", "Fort", "Ft", "Port", "Mount", "Mt", "Cape", "Lake",
        "Salt", "Cedar", "Palm", "Oak", "Pine", "Rock", "Rocky", "Spring", "Silver", "Coral", "Red", "Blue", "Green", "White", "Black",
        "Puerto", "Costa", "Saudi", "Sri", "Hong", "Rhode", "Baton", "Staten", "Burkina", "Sierra", "Czech",
        "West Palm", "North Palm", "North Little", "South Lake", "South Salt", "New South", "New Port", "Port Saint", "Port St", "East St", "Mount St",
        "South San", "Old San", "North Las", "East Los", "South El", "West Des",
    ]
    /// What no place goes on with, though it has a capital.
    private static let notPlaces: Set<Substring> = [
        "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", "Mr", "Mrs", "Ms", "Dr",
    ]

    /// `found`, which is all that goes so far, with no overlaps, and with it
    /// each place wherever it stands again as a whole word, in the capitals
    /// it was found in ("Reading", but not "reading"). Nothing is added where
    /// something else goes, so a name stays a name.
    static func adding(to found: [Span], in text: String) -> [Span] {
        let others = found.filter { $0.label != followed }
        var places = found.filter { $0.label == followed }
        for i in places.indices {
            while beginnings.contains(text[places[i].range]), let next = nextWord(after: places[i].range, in: text),
                  !others.contains(where: { $0.range.overlaps(next) }) {
                places[i].range = places[i].range.lowerBound..<next.upperBound
            }
        }
        let names = Set(places.map { text[$0.range] }.filter { $0.first?.isUppercase == true && !beginnings.contains($0) }.map(straight))
        let repeats = names.flatMap { name in Rules.matches(of: pattern(for: name), in: text).map { Span($0, followed) } }
        return SpanFilter.mergingOverlaps(others + places + SpanFilter.apart(repeats, from: others)).map { span in
            var span = span
            // One number, however its apostrophe is written.
            if span.label == followed { span.name = straight(text[span.range]) }
            return span
        }
    }

    /// The word a space after `range` ("St." may have its period), if it can
    /// be more of a place: a capital and small letters, so neither "I" nor
    /// the beginning of "A.A.".
    private static func nextWord(after range: Range<String.Index>, in text: String) -> Range<String.Index>? {
        let rest = text[range.upperBound...]
        let short = ["St", "Ft", "Mt"].contains { text[range].hasSuffix($0) }
        guard let next = rest.prefixMatch(of: short ? /\.?\ (\p{Lu}\p{Ll}\w*)/ : /\ (\p{Lu}\p{Ll}\w*)/), !notPlaces.contains(next.1) else { return nil }
        return next.1.startIndex..<next.1.endIndex
    }

    /// `name` as a whole word, its apostrophes and accents written either way.
    /// One with periods is not looked for in a longer row of letters ("L.A" in
    /// "U.C.L.A."); any other may stand right before one ("Boston.I").
    private static func pattern(for name: String) -> NSRegularExpression {
        let letters = name.map { letter -> String in
            if letter == "'" { return "['’]" }
            let ways = Set([String(letter).precomposedStringWithCanonicalMapping, String(letter).decomposedStringWithCanonicalMapping].map { Array($0.unicodeScalars) })
            return "(?:" + ways.map { NSRegularExpression.escapedPattern(for: String(String.UnicodeScalarView($0))) }.joined(separator: "|") + ")"
        }
        let whole = #"(?<!\w)"# + letters.joined() + #"(?!\w)"#
        return try! NSRegularExpression(pattern: name.contains(".") ? #"(?<!\b\w\.)"# + whole + #"(?!\.\w\b)"# : whole)
    }

    private static func straight(_ name: Substring) -> String { String(name).replacing("’", with: "'") }
}
