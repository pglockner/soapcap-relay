import Foundation
import SoapcapDeidentify

/// The text as the model is given it. OpenMedKit finds where each token
/// stands by searching the text for it. What the tokenizer can't read comes
/// out as [UNK], which isn't there, and from then on the places are wrong
/// and names are missed. So the model reads a space for each such character,
/// one per Unicode scalar: a place in the copy is the same place in the text.
enum Legible {
    static func copy(of text: String, tokens: (String) -> [String]) -> String {
        /// Whether each piece the tokenizer cuts `s` into is found in it, in turn.
        func reads(_ s: String) -> Bool {
            var from = s.startIndex
            return tokens(s).allSatisfy { token in
                let piece = token.hasPrefix("##") ? String(token.dropFirst(2)) : token
                // OpenMedKit's own way of searching.
                guard let found = s[from...].range(of: piece, options: [.caseInsensitive, .diacriticInsensitive]) else { return false }
                from = found.upperBound
                return true
            }
        }

        var characters: [Unicode.Scalar: Bool] = [:]
        let scalars = text.unicodeScalars.map { scalar -> Unicode.Scalar in
            // By itself, and further into a word.
            let known = characters[scalar] ?? reads("\(scalar) 7\(scalar)")
            characters[scalar] = known
            return known ? scalar : " "
        }
        var known = String(String.UnicodeScalarView(scalars))
        // Typed in the text, these come out as tokens OpenMedKit gives no
        // place, so it looks for the next word inside them. Read without brackets.
        for token in ["[CLS]", "[SEP]", "[PAD]", "[MASK]"] {
            known = known.replacingOccurrences(of: token, with: " \(token.dropFirst().dropLast()) ", options: .literal)
        }

        // Known characters can still make a piece it can't read, one over 100
        // letters long. Only that piece is blanked: a name that punctuation
        // joins to it stays in the model's sight.
        var copy = "", done = known.startIndex
        for word in known.split(whereSeparator: \.isWhitespace) where !reads(String(word)) {
            // The tokenizer also cuts at punctuation and symbols.
            var unread = word.split { $0.isPunctuation || $0.isASCII && !$0.isLetter && !$0.isNumber }
                .filter { !reads(String($0)) }
            if unread.isEmpty { unread = [word] } // No one piece is at fault.
            for piece in unread {
                copy += known[done..<piece.startIndex]
                copy += String(repeating: " ", count: piece.unicodeScalars.count)
                done = piece.endIndex
            }
        }
        return copy + known[done...]
    }

    /// The patterns OpenMedKit finds web and email addresses with. A space
    /// cuts an address in two for them.
    private static let addressPatterns: [(label: String, confidence: Double, regex: NSRegularExpression)] = [
        ("EMAIL", 0.9, try! NSRegularExpression(pattern: #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#)),
        ("URL", 0.8, try! NSRegularExpression(pattern: #"\b(?:https?://)?(?:www\.)?[a-zA-Z0-9-]+\.[a-zA-Z]{2,}(?:/[^\s]*)?\b"#)),
    ]

    /// The addresses in those words of `text` that `copy` has blanked
    /// something in, matched as written.
    static func addresses(in text: String, copiedAs copy: String) -> [Span] {
        let shown = Array(copy.unicodeScalars)
        var spans: [Span] = []
        var offset = 0, done = text.startIndex
        for word in text.split(whereSeparator: \.isWhitespace) {
            offset += text.unicodeScalars.distance(from: done, to: word.startIndex)
            let count = word.unicodeScalars.count
            defer { offset += count; done = word.endIndex }
            guard !word.unicodeScalars.elementsEqual(shown[offset..<offset + count]) else { continue }
            let range = NSRange(word.startIndex..<word.endIndex, in: text)
            for (label, confidence, regex) in addressPatterns {
                spans += regex.matches(in: text, range: range).compactMap { match in
                    Range(match.range, in: text).map { Span($0, label, confidence: confidence) }
                }
            }
        }
        return spans
    }
}
