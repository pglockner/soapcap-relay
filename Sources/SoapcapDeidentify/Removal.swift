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
        /// Of a word: it as compared, its letters and figures alone, and
        /// those of each part where hyphens, dots and the like join it.
        let key: String
        let letters: String
        let parts: [String]

        init(text: String, kind: Kind) {
            self.text = text
            self.kind = kind
            key = kind == .word ? Removal.compared(text) : ""
            letters = key.filter(Removal.isLetterOrNumber)
            parts = key.split { $0 != "'" && Removal.joiners.contains($0) }.map { $0.filter(Removal.isLetterOrNumber) }
        }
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

    /// Something else that may be worth removing: the same letters written
    /// another way ("Mc Donald" for "McDonald"), a name of the phrase standing
    /// on its own, a word joined to the one asked for by a hyphen, slash, dot
    /// or @ ("Smith-Jones" for "Smith"), or, when nothing is the word typed, a
    /// word that has it inside.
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
    /// What was taken out before this began, which can't be taken back.
    private let earlier: Earlier

    private struct Earlier: Equatable, Sendable {
        let places: Int
        /// The highest number a token of it has.
        let highest: Int
    }

    /// A transcript that was kept has its earlier removals in it, as tokens.
    public init(_ transcript: DeidentifiedTranscript) {
        self.transcript = transcript
        turns = transcript.lines.map { Self.cut($0.words) }
        let numbers = turns.joined().compactMap { $0.kind == .token ? $0.text.wholeMatch(of: /\[REMOVED_([0-9]+)\]/).flatMap { Int($0.1) } : nil }
        earlier = Earlier(places: numbers.count, highest: numbers.max() ?? 0)
    }

    public func pieces(ofTurn turn: Int) -> [Piece] { turns.indices.contains(turn) ? turns[turn] : [] }

    /// How many places have been taken out by hand.
    public var removedCount: Int { history.reduce(earlier.places) { $0 + $1.count } }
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
        // It starts at the first place found, and only without one at an offer.
        if let asked, let first = asked.hits.first, let at = asked.places.firstIndex(of: first), at > 0 { step(by: at) }
    }

    /// Ticks an offer, or takes the tick away.
    public mutating func tick(_ offer: Offer.ID, _ on: Bool) {
        if on { ticked.insert(offer) } else { ticked.remove(offer) }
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
        let token = "[REMOVED_\(earlier.highest + history.count)]"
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
        let own = source.filter { $0.kind == .word }
        guard !own.isEmpty else { asked = nil; return }
        let phrase = own.map(\.letters).joined()
        let main = turns.indices.flatMap { runs(of: own, inTurn: $0) }

        // What else may be worth removing, no place counted twice.
        var taken = Set(main.flatMap(Self.places))
        var more = writings(of: phrase, besides: &taken).map { (run: $0.run, isOnItsOwn: false) }
        for name in names(in: own, found: main) { more += writings(of: name, besides: &taken) }
        // A phrase of which nothing is found, not even a name: rather than
        // that it isn't there, its words that are.
        if own.count > 1 && main.isEmpty && more.isEmpty {
            for word in own where word.letters.count > 1 { more += writings(of: word.letters, besides: &taken) }
        }
        // Nothing is the word typed, but some words may have it in them. Not
        // for one or two letters, which half the words have.
        if picked == nil && own.count == 1 && main.isEmpty && phrase.count > 2 {
            for (turn, pieces) in turns.enumerated() {
                for (i, piece) in pieces.enumerated() where piece.letters.contains(phrase) && !taken.contains(Place(turn: turn, piece: i)) {
                    more.append((Run(turn: turn, pieces: i...i), false))
                }
            }
        }

        func ordered(_ runs: [Run]) -> [Run] { runs.sorted { ($0.turn, $0.pieces.lowerBound) < ($1.turn, $1.pieces.lowerBound) } }
        // Each thing offered once, its singular and plural together.
        var others: [(word: String, isOnItsOwn: Bool, places: [Run])] = []
        var index: [String: Int] = [:]
        for (run, isOnItsOwn) in more.sorted(by: { ($0.run.turn, $0.run.pieces.lowerBound) < ($1.run.turn, $1.run.pieces.lowerBound) }) {
            let pieces = turns[run.turn][run.pieces]
            let key = pieces.filter { $0.kind == .word }.map(\.key).joined(separator: " ")
            let forms = [key, key + "s", key + "es", String(key.dropLast()), String(key.dropLast(2))]
            if let form = forms.first(where: { index[$0] != nil && Self.same($0, key) }), let at = index[form] {
                others[at].places.append(run)
            } else {
                index[key] = others.count
                others.append((pieces.map(\.text).joined(), isOnItsOwn, [run]))
            }
        }
        // The commonest first; among equals, the first to appear.
        others = others.enumerated().sorted { ($1.element.places.count, $0.offset) < ($0.element.places.count, $1.offset) }.map(\.element)

        let hits = ordered(main + others.filter { ticked.contains($0.word) }.flatMap(\.places))
        let places = ordered(main + others.flatMap(\.places))
        current = min(current, max(places.count - 1, 0))
        asked = Asked(phrase: picked == nil ? Self.trimmed(typed) : source.map(\.text).joined(),
                      found: main.count,
                      offers: others.map { Offer(word: $0.word, count: $0.places.count, isTicked: ticked.contains($0.word), isOnItsOwn: $0.isOnItsOwn) },
                      hits: hits, places: places, current: current)
    }

    /// Where `words` stand in a turn as they are, one after the other. A detail
    /// already replaced between two of them breaks the run.
    private func runs(of words: [Piece], inTurn turn: Int) -> [Run] {
        let pieces = turns[turn]
        let at = pieces.indices.filter { pieces[$0].kind != .between }
        var found: [Run] = [], k = 0
        while k + words.count <= at.count {
            if words.indices.allSatisfy({ pieces[at[k + $0]].kind == .word && Self.same(pieces[at[k + $0]].key, words[$0].key) }) {
                found.append(Run(turn: turn, pieces: at[k]...at[k + words.count - 1]))
                k += words.count
            } else {
                k += 1
            }
        }
        return found
    }

    /// Where else `letters` can be read, however written: as a word, as several
    /// words side by side ("Mc Donald"), or as part of a word joined to others
    /// ("Smith-Jones" for "Smith"), which isn't on its own. What is found is
    /// added to `taken`, and nothing already there is found again.
    private func writings(of letters: String, besides taken: inout Set<Place>) -> [(run: Run, isOnItsOwn: Bool)] {
        var found: [(run: Run, isOnItsOwn: Bool)] = []
        for (turn, pieces) in turns.enumerated() {
            for i in pieces.indices where pieces[i].kind == .word && !taken.contains(Place(turn: turn, piece: i)) {
                var read = "", end: Int?, j = i
                // No further than the plural of what is looked for would reach.
                while end == nil && read.count < letters.count + 2 && j < pieces.count {
                    let piece = pieces[j]
                    if piece.kind == .word {
                        if taken.contains(Place(turn: turn, piece: j)) { break }
                        read += piece.letters
                        if Self.same(read, letters) { end = j }
                    } else if piece.kind == .token || !piece.text.allSatisfy(Self.isLeftOut) {
                        break
                    }
                    j += 1
                }
                guard end != nil || Self.holds(pieces[i].parts, letters) else { continue }
                let run = Run(turn: turn, pieces: i...(end ?? i))
                found.append((run, end != nil))
                taken.formUnion(Self.places(of: run))
            }
        }
        return found
    }

    /// The words of a phrase that look to be names: two letters or more, and a
    /// capital in what was typed, in the phrase as it stands, or somewhere the
    /// word stands on its own.
    private func names(in own: [Piece], found main: [Run]) -> [String] {
        guard own.count > 1 else { return [] }
        func isCapital(_ piece: Piece) -> Bool { piece.text.first?.isUppercase == true }
        return own.indices.filter { k in
            let word = own[k]
            return word.letters.count > 1 && (isCapital(word)
                || main.contains { isCapital(turns[$0.turn][$0.pieces].filter { $0.kind == .word }[k]) }
                || turns.joined().contains { $0.kind == .word && isCapital($0) && Self.same($0.key, word.key) })
        }.map { own[$0].letters }
    }

    private static func places(of run: Run) -> [Place] { run.pieces.map { Place(turn: run.turn, piece: $0) } }

    // MARK: words

    /// A word as it is compared: without capitals or accents.
    private static func compared(_ word: some StringProtocol) -> String {
        word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacing("’", with: "'")
    }

    /// Whether two words, or their letters, are the same but for a plural, so
    /// that "Sunday" finds "Sundays" and "Jones" finds "Joneses".
    /// De-identifying asks it too, of words as written, so capitals count.
    static func same(_ a: String, _ b: String) -> Bool {
        let (one, many) = a.utf8.count < b.utf8.count ? (a, b) : (b, a)
        guard many.hasPrefix(one) else { return false }
        // A short word with an s after it is another word, and an es only
        // follows a sound like s.
        switch many.dropFirst(one.count) {
        case "": return true
        case "s": return one.count > 2 && !one.hasSuffix("s")
        case "es": return ["s", "x", "z", "ch", "sh"].contains { one.hasSuffix($0) }
        default: return false
        }
    }

    /// Whether some of a joined word's parts, side by side, read as `letters`.
    private static func holds(_ parts: [String], _ letters: String) -> Bool {
        parts.count > 1 && parts.indices.contains { first in
            (first..<parts.count).contains { same(parts[first...$0].joined(), letters) }
        }
    }

    /// What two writings of a name may differ in, besides what joins a word.
    private static func isLeftOut(_ c: Character) -> Bool { c.isWhitespace || "-‐‑'’.".contains(c) }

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
                // Its possessive is no word, nor after initials: "[INITIALS_1].'s".
                if let possessive = text[i...].prefixMatch(of: /\.?['’][sS]\b/) {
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
