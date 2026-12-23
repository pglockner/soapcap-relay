import Foundation
import Tokenizers

/// The text as the model is given it. OpenMedKit finds where each token
/// stands by searching the text for it. What the tokenizer can't read comes
/// out as [UNK], which isn't there, and from then on the places are wrong
/// and names are missed. So the model reads a space for each such character,
/// one per Unicode scalar: a place in the copy is the same place in the text.
enum Legible {
    static func copy(of text: String, by tokenizer: any Tokenizer) -> String {
        /// Whether each piece the tokenizer cuts `s` into is found in it, in turn.
        func reads(_ s: String) -> Bool {
            var from = s.startIndex
            return tokenizer.tokenize(text: s).allSatisfy { token in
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
        let known = String(String.UnicodeScalarView(scalars))

        // Known characters can still make a word it can't read, one over 100 letters long.
        var copy = "", done = known.startIndex
        for word in known.split(whereSeparator: \.isWhitespace) where !reads(String(word)) {
            copy += known[done..<word.startIndex]
            copy += String(repeating: " ", count: word.unicodeScalars.count)
            done = word.endIndex
        }
        return copy + known[done...]
    }
}
