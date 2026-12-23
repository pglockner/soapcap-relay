import Foundation

public enum RepeatNames {
    /// The labels a whole-word repeat is replaced for: the names. USERNAME
    /// is among them because the model sometimes takes a lone first name
    /// for one: in a test session "It's Mary. Mary. Okay." came out with the
    /// first Mary a USERNAME and the second left in.
    static let followed = Deidentifier.nameLabels

    /// Everything to replace for the names found. The model misses an
    /// occasional repeat ("the Sam dinner"), and finds only a part of some
    /// names ("Smith" of "Smith-Jones"), and one missed piece undoes the
    /// rest. So a name takes in the whole of the word it is part of, and it
    /// and each capitalized part of it is replaced wherever it appears, in
    /// the plural too.
    public static func spans(in text: String, found: [Span]) -> [Span] {
        /// The names to look for, each with its label.
        var labels: [Substring: String] = [:]
        var toFind: [Substring] = []
        var hits: [Span] = []

        func follow(_ name: Substring, _ label: String) {
            guard labels[name] == nil else { return }
            labels[name] = label
            if name.count > 1 { toFind.append(name) }
        }
        func replace(_ range: Range<String.Index>, _ label: String) {
            let range = whole(range, in: text)
            hits.append(Span(range, label))
            for name in [text[range]] + parts(of: text[range]) where name.first?.isUppercase == true { follow(name, label) }
        }

        for span in found where followed.contains(span.label) {
            let range = bare(span.range, in: text)
            guard !range.isEmpty else { continue }
            follow(text[range], span.label)
            replace(range, span.label)
        }
        // Finding one may turn up further names, which are looked for in turn.
        var next = 0
        while next < toFind.count {
            let name = toFind[next]
            next += 1
            let pattern = #"(?<!\w)"# + NSRegularExpression.escapedPattern(for: String(name)) + #"(?:e?s)?(?!\w)"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for range in Rules.matches(of: regex, in: text) where Removal.same(String(name), String(text[range])) {
                replace(range, labels[name]!)
            }
        }

        return joined(hits).map { hit in
            // A plural gets its name's token, whatever it was taken for itself.
            let word = text[hit.range]
            let singular = labels.keys.filter { $0.count < word.count && Removal.same(String($0), String(word)) }.max { $0.count < $1.count }
            var span = Span(hit.range, labels[singular ?? word] ?? hit.label)
            span.name = singular.map(String.init)
            return span
        }
    }

    private static let apostrophes: Set<Character> = ["'", "’"]
    /// What makes one name of two words written with it between them.
    private static let joiners = apostrophes.union(["-", "‐", "‑"])

    private static func isLetterOrNumber(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    /// A name without the quotation marks or hyphens around it, or a
    /// possessive 's.
    private static func bare(_ range: Range<String.Index>, in text: String) -> Range<String.Index> {
        var name = text[range].drop { joiners.contains($0) || $0 == "‘" }
        while let last = name.last, joiners.contains(last) { name = name.dropLast() }
        if ["'s", "’s"].contains(name.suffix(2).lowercased()) { name = name.dropLast(2) }
        return name.startIndex..<name.endIndex
    }

    /// The whole of the word a name was found in: letters written straight
    /// onto it ("OBrien"), and capitalized words joined to it by a hyphen or
    /// an apostrophe ("Smith-Jones", "O'Brien"). A part in small letters
    /// ("Smith-like") stays.
    private static func whole(_ range: Range<String.Index>, in text: String) -> Range<String.Index> {
        var (a, b) = (range.lowerBound, range.upperBound)
        func isWord(at i: String.Index) -> Bool { i >= text.startIndex && i < text.endIndex && isLetterOrNumber(text[i]) }
        func start(from i: String.Index) -> String.Index {
            var i = i
            while i > text.startIndex, isWord(at: text.index(before: i)) { i = text.index(before: i) }
            return i
        }
        func end(from i: String.Index) -> String.Index {
            var i = i
            while isWord(at: i) { i = text.index(after: i) }
            return i
        }
        if isWord(at: a) { a = start(from: a) }
        if isWord(at: text.index(before: b)) { b = end(from: b) }
        while a > text.startIndex {
            let joiner = text.index(before: a)
            guard joiners.contains(text[joiner]), joiner > text.startIndex, isWord(at: text.index(before: joiner)) else { break }
            let part = start(from: joiner)
            guard text[part].isUppercase else { break }
            a = part
        }
        while b < text.endIndex, joiners.contains(text[b]) {
            let part = text.index(after: b)
            guard isWord(at: part), text[part].isUppercase else { break }
            let after = end(from: part)
            // A possessive, even written large.
            if apostrophes.contains(text[b]) && text[part..<after].lowercased() == "s" { break }
            b = after
        }
        return a..<b
    }

    /// The parts of the joined words in a name.
    private static func parts(of name: Substring) -> [Substring] {
        name.split(whereSeparator: \.isWhitespace).filter { $0.contains(where: joiners.contains) }
            .flatMap { $0.split(whereSeparator: joiners.contains) }
    }

    /// Spans that share any text, made one.
    private static func joined(_ spans: [Span]) -> [Span] {
        spans.sorted { $0.range.lowerBound < $1.range.lowerBound }.reduce(into: []) { all, span in
            if let last = all.last, span.range.lowerBound < last.range.upperBound {
                all[all.count - 1].range = last.range.lowerBound..<max(last.range.upperBound, span.range.upperBound)
            } else {
                all.append(span)
            }
        }
    }
}
