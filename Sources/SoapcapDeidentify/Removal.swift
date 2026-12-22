/// Taking out by hand what de-identifying missed: what is picked or searched
/// for in a transcript, where it is found, and the removals so far. Nothing
/// else about the transcript can be changed.
public struct Removal: Equatable, Sendable {
    /// A piece of a turn. A turn's pieces, joined, are its words exactly.
    public struct Piece: Equatable, Sendable {
        /// Only a word can be picked. A token is a detail already replaced.
        public enum Kind: Equatable, Sendable { case word, token, between }
        public let text: String
        public let kind: Kind
    }

    /// Where a piece is: its turn, and its place among that turn's pieces.
    public struct Place: Hashable, Sendable {
        public var turn: Int
        public var piece: Int

        public init(turn: Int, piece: Int) {
            self.turn = turn
            self.piece = piece
        }
    }

    /// Pieces of one turn, first to last, that were found together.
    public struct Run: Hashable, Sendable {
        public let turn: Int
        public let pieces: ClosedRange<Int>
    }

    /// Something else that may be worth removing: a name of the phrase
    /// standing on its own, a word joined to the one asked for by a hyphen,
    /// slash, dot or @ ("Smith-Jones" for "Smith"), or, when nothing is the
    /// word typed, a word that has it inside.
    public struct Offer: Equatable, Identifiable, Sendable {
        public let word: String
        public let count: Int
        public let isTicked: Bool
        /// Whether it is one of the words asked for, standing by itself.
        public let isOnItsOwn: Bool
        public var id: String { word }
    }

    /// What is picked or searched for, and where it is.
    public struct Asked: Equatable, Sendable {
        /// As it was picked or typed.
        public let phrase: String
        /// How many times the word or phrase itself is found.
        public let found: Int
        /// All there are: the bar shows the first four and says how many more.
        public let offers: [Offer]
        /// What Remove would take out: every place found, and the ticked offers'.
        public let hits: [Run]
        /// What to look at, in order: the hits, and the offers not ticked.
        public let places: [Run]
        /// Which of the places is outlined.
        public let current: Int
    }

    /// One removal, and what taking it back needs.
    private struct Change: Equatable, Sendable {
        let lines: [DeidentifiedTranscript.Line]
        let phrase: String
        let count: Int
    }

    public private(set) var transcript: DeidentifiedTranscript
    /// The words picked in the transcript.
    public private(set) var picked: Run?
    /// What is in the search field. Forgotten once it is removed or canceled.
    public private(set) var typed = ""
    /// Nil while nothing is picked or typed.
    public private(set) var asked: Asked?
    /// Each turn cut into pieces.
    private var turns: [[Piece]]
    private var ticked: Set<String> = []
    private var current = 0
    private var history: [Change] = []

    public init(_ transcript: DeidentifiedTranscript) {
        self.transcript = transcript
        turns = transcript.lines.map { Self.cut($0.words) }
    }

    public func pieces(ofTurn turn: Int) -> [Piece] { turns.indices.contains(turn) ? turns[turn] : [] }

    /// How many places have been taken out by hand.
    public var removedCount: Int { history.reduce(0) { $0 + $1.count } }
    public var canUndo: Bool { !history.isEmpty }
    /// The latest removal that can be taken back: what was asked for, and in
    /// how many places.
    public var lastRemoval: (phrase: String, places: Int)? { history.last.map { ($0.phrase, $0.count) } }

    // MARK: asking

    /// A click on a piece of the transcript, with Shift held or not.
    public mutating func click(_ place: Place, shift: Bool = false) {
        let pieces = pieces(ofTurn: place.turn)
        guard pieces.indices.contains(place.piece), pieces[place.piece].kind == .word else { return }
        let found = picked == nil && !typed.isEmpty ? asked?.places.filter { $0.turn == place.turn } : nil
        var before = picked
        clear()
        let j = place.piece
        // From a search, a shift-click starts at the nearest word found: on
        // that word it picks it, and elsewhere it takes in all between them.
        if shift, let near = found?.min(by: { abs($0.pieces.lowerBound - j) < abs($1.pieces.lowerBound - j) }) {
            before = near
            if near.pieces.contains(j) {
                picked = near
                return look()
            }
        }
        if shift, let before, before.turn == place.turn {
            picked = extended(before, by: j)
        } else {
            picked = Run(turn: place.turn, pieces: j...j)
        }
        look()
    }

    /// `run` after a shift-click on the word at `j` of its turn: taken in if
    /// it is outside, and dropped if it is already picked.
    private func extended(_ run: Run, by j: Int) -> Run? {
        let pieces = turns[run.turn]
        var (a, b) = (run.pieces.lowerBound, run.pieces.upperBound)
        if j < a { a = j }
        else if j > b { b = j }
        // At the start, that word goes. Elsewhere what stands before it stays.
        else if j == a { a = pieces.indices.first { $0 > a && pieces[$0].kind == .word } ?? b + 1 }
        else { b = pieces.indices.last { $0 < j && pieces[$0].kind == .word } ?? a - 1 }
        guard a <= b else { return nil }
        // A detail already replaced can't be part of what is picked.
        return pieces[a...b].contains { $0.kind == .token } ? run : Run(turn: run.turn, pieces: a...b)
    }

    /// The search field now holds `text`.
    public mutating func type(_ text: String) {
        clear()
        typed = text
        look()
    }

    /// Ticks an offer, or takes the tick away.
    public mutating func tick(_ offer: Offer.ID, _ on: Bool) {
        if on { ticked.insert(Self.compared(offer)) } else { ticked.remove(Self.compared(offer)) }
        look()
    }

    /// Outlines the next place, or the one before; round again at the end.
    public mutating func step(by places: Int) {
        guard let count = asked?.places.count, count > 0 else { return }
        current = ((current + places) % count + count) % count
        look()
    }

    /// The Return key: in the search field it goes to the next place, and
    /// elsewhere it removes what is picked.
    public mutating func pressReturn(inSearchField: Bool) {
        if inSearchField { step(by: 1) } else if picked != nil { remove() }
    }

    public mutating func cancel() {
        clear()
        look()
    }

    private mutating func clear() {
        picked = nil
        typed = ""
        ticked = []
        current = 0
    }

    // MARK: removing

    public mutating func remove() {
        guard let asked, !asked.hits.isEmpty else { return }
        history.append(Change(lines: transcript.lines, phrase: asked.phrase, count: asked.hits.count))
        let token = "[REMOVED_\(history.count)]"
        // From the end of each turn, so that what comes before keeps its place.
        for run in asked.hits.reversed() {
            turns[run.turn].replaceSubrange(run.pieces, with: [Piece(text: token, kind: .token)])
            transcript.lines[run.turn].words = turns[run.turn].map(\.text).joined()
        }
        cancel()
    }

    /// Takes back the latest removal.
    public mutating func undo() {
        guard let change = history.popLast() else { return }
        transcript.lines = change.lines
        turns = change.lines.map { Self.cut($0.words) }
        cancel()
    }

    // MARK: finding

    /// Finds what is picked or typed.
    private mutating func look() {
        let source = picked.map { Array(turns[$0.turn][$0.pieces]) } ?? Self.cut(typed)
        let own = source.filter { $0.kind == .word }.map(\.text)
        guard !own.isEmpty else { asked = nil; return }
        let words = own.map(Self.compared)
        let main = turns.indices.flatMap { runs(of: words, inTurn: $0) }

        // What else may be worth removing, each word once, however written.
        var others: [(key: String, word: String, isOnItsOwn: Bool, places: [Run])] = []
        var index: [String: Int] = [:]
        // A phrase's names: capitalized, or anything when nothing typed is found.
        let names = words.count == 1 ? [] : own.filter { $0.count > 2 && ($0.first!.isUppercase || picked == nil && main.isEmpty) }.map(Self.compared)
        let joined = words.count == 1 ? [Self.parts(own[0])] : names.map { [$0] }
        // Nothing is the word typed, but some words may have it in them.
        let inside = picked == nil && words.count == 1 && main.isEmpty && own[0].count > 1 ? own[0].lowercased() : nil
        for (turn, pieces) in turns.enumerated() {
            for (i, piece) in pieces.enumerated() where piece.kind == .word {
                guard !main.contains(where: { $0.turn == turn && $0.pieces.contains(i) }) else { continue }
                let key = Self.compared(piece.text), parts = Self.parts(piece.text)
                let alone = names.contains(key)
                let isJoined = parts.count > 1 && joined.contains { Self.holds(parts, $0) }
                guard alone || isJoined || inside.map({ piece.text.lowercased().contains($0) }) == true else { continue }
                let place = Run(turn: turn, pieces: i...i)
                if let at = index[key] {
                    others[at].places.append(place)
                } else {
                    index[key] = others.count
                    others.append((key, piece.text, alone, [place]))
                }
            }
        }
        // The commonest first; among equals, the first to appear.
        others = others.enumerated().sorted { ($1.element.places.count, $0.offset) < ($0.element.places.count, $1.offset) }.map(\.element)

        func ordered(_ runs: [Run]) -> [Run] { runs.sorted { ($0.turn, $0.pieces.lowerBound) < ($1.turn, $1.pieces.lowerBound) } }
        let hits = ordered(main + others.filter { ticked.contains($0.key) }.flatMap(\.places))
        let places = ordered(main + others.flatMap(\.places))
        current = min(current, max(places.count - 1, 0))
        asked = Asked(phrase: picked == nil ? Self.trimmed(typed) : source.map(\.text).joined(),
                      found: main.count,
                      offers: others.map { Offer(word: $0.word, count: $0.places.count, isTicked: ticked.contains($0.key), isOnItsOwn: $0.isOnItsOwn) },
                      hits: hits, places: places, current: current)
    }

    /// Where `words` stand in a turn, one after the other. A detail already
    /// replaced between two of them breaks the run.
    private func runs(of words: [String], inTurn turn: Int) -> [Run] {
        let pieces = turns[turn]
        let at = pieces.indices.filter { pieces[$0].kind != .between }
        var found: [Run] = [], k = 0
        while k + words.count <= at.count {
            if words.indices.allSatisfy({ pieces[at[k + $0]].kind == .word && Self.compared(pieces[at[k + $0]].text) == words[$0] }) {
                found.append(Run(turn: turn, pieces: at[k]...at[k + words.count - 1]))
                k += words.count
            } else {
                k += 1
            }
        }
        return found
    }

    // MARK: words

    /// A word as it is compared: without capitals or a plural s, so that
    /// "Sunday" finds "Sundays" too, and the other way round.
    private static func compared(_ word: String) -> String {
        let w = word.lowercased().replacing("’", with: "'")
        return w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : w
    }

    /// What a word joined by hyphens, slashes, dots or @ is made of.
    private static func parts(_ word: String) -> [String] {
        word.split { joiners.contains($0) && $0 != "'" && $0 != "’" }.map { compared(String($0)) }
    }

    /// Whether `wanted` stands somewhere in `parts`, in order and together.
    private static func holds(_ parts: [String], _ wanted: [String]) -> Bool {
        parts.count >= wanted.count && (0...parts.count - wanted.count).contains { parts[$0..<$0 + wanted.count].elementsEqual(wanted) }
    }

    private static func trimmed(_ text: String) -> String {
        String(text.drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed())
    }

    private static let joiners: Set<Character> = ["-", "‐", "‑", "'", "’", ".", "/", "@", "_", "+"]

    private static func isLetterOrNumber(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    /// A turn's words cut into tokens, words and what stands between them. A
    /// word is taken without the punctuation around it, or a possessive 's.
    private static func cut(_ text: String) -> [Piece] {
        var pieces: [Piece] = [], between = ""
        func add(_ text: Substring, _ kind: Piece.Kind) {
            if !between.isEmpty { pieces.append(Piece(text: between, kind: .between)) }
            between = ""
            pieces.append(Piece(text: String(text), kind: kind))
        }
        var i = text.startIndex
        while i < text.endIndex {
            if let token = text[i...].prefixMatch(of: /\[[A-Z][A-Z0-9_]*_[0-9]+\]/) {
                add(token.output, .token)
                i = token.range.upperBound
                // Its possessive is no word.
                if let possessive = text[i...].prefixMatch(of: /['’]s\b/) {
                    between += possessive.output
                    i = possessive.range.upperBound
                }
            } else if isLetterOrNumber(text[i]) {
                var end = text.index(after: i)
                while end < text.endIndex {
                    if isLetterOrNumber(text[end]) {
                        end = text.index(after: end)
                    } else if joiners.contains(text[end]), case let next = text.index(after: end), next < text.endIndex, isLetterOrNumber(text[next]) {
                        end = next
                    } else {
                        break
                    }
                }
                var word = text[i..<end]
                if ["'s", "’s"].contains(word.suffix(2).lowercased()) { word = word.dropLast(2) }
                add(word, .word)
                between = String(text[word.endIndex..<end])
                i = end
            } else {
                between.append(text[i])
                i = text.index(after: i)
            }
        }
        if !between.isEmpty { pieces.append(Piece(text: between, kind: .between)) }
        return pieces
    }
}
