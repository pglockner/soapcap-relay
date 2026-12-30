import Foundation

enum RepeatPlaces {
    /// The one label that is followed. The model's cities, states, counties
    /// and countries all come as it. A street address, a postcode or
    /// coordinates have labels of their own, and are hardly said twice.
    static let followed = "LOCATION"

    /// What else is to go for the places among `found`, which is all that is
    /// to go so far, with no overlaps: each place wherever it stands again as
    /// a whole word, in the capitals it was found in ("Reading", but not
    /// "reading"). Nothing is replaced where something else already goes, so
    /// a name stays a name.
    ///
    /// The model often finds only the beginning of a place ("New" of "New
    /// Zealand"), which mustn't go by itself wherever it stands. It is taken
    /// for a beginning when every time it is found a capitalized word comes
    /// next. The place is then what is said more than once: "New Zealand",
    /// but not "Denver Monday".
    static func spans(in text: String, found: [Span]) -> [Span] {
        let places = found.filter { $0.label == followed }
        let others = found.filter { $0.label != followed }
        func isFree(_ range: Range<String.Index>) -> Bool { !others.contains { $0.range.overlaps(range) } }

        let whole = Set(places.filter { capitalized(after: $0.range, in: text) == nil }.map { text[$0.range] })
        return places.filter { text[$0.range].first?.isUppercase == true }.flatMap { place -> [Span] in
            var range = place.range
            if !whole.contains(text[range]) {
                while let next = capitalized(after: range, in: text),
                      repeats(of: text[range.lowerBound..<next.upperBound], in: text).count > 1 {
                    range = range.lowerBound..<next.upperBound
                }
                guard range != place.range else { return [] }
            }
            return repeats(of: text[range], in: text).filter(isFree).map { Span($0, followed, confidence: place.confidence) }
        }
    }

    private static func repeats(of place: Substring, in text: String) -> [Range<String.Index>] {
        let pattern = #"(?<!\w)"# + NSRegularExpression.escapedPattern(for: String(place)) + #"(?!\w)"#
        return (try? NSRegularExpression(pattern: pattern)).map { Rules.matches(of: $0, in: text) } ?? []
    }

    /// The word a space after `range`, if it has a capital and isn't "I".
    private static func capitalized(after range: Range<String.Index>, in text: String) -> Range<String.Index>? {
        guard let next = text[range.upperBound...].prefixMatch(of: /\ (\p{Lu}\w*)/), next.1 != "I" else { return nil }
        return next.1.startIndex..<next.1.endIndex
    }
}
