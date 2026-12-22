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

    public private(set) var transcript: DeidentifiedTranscript
    /// The words picked in the transcript.
    public private(set) var picked: Run?
    /// What is in the search field. Forgotten once it is removed or canceled.
    public private(set) var typed = ""
    /// How many places have been taken out by hand.
    public private(set) var removedCount = 0

    public init(_ transcript: DeidentifiedTranscript) { self.transcript = transcript }

    public func pieces(ofTurn turn: Int) -> [Piece] { [] }

    /// Nil while nothing is picked or typed.
    public var asked: Asked? { nil }
    public var canUndo: Bool { false }

    /// A click on a piece of the transcript, with Shift held or not.
    public mutating func click(_ place: Place, shift: Bool = false) {}
    /// The search field now holds `text`.
    public mutating func type(_ text: String) {}
    /// Ticks an offer, or takes the tick away.
    public mutating func tick(_ offer: Offer.ID, _ on: Bool) {}
    /// Outlines the next place, or the one before; round again at the end.
    public mutating func step(by places: Int) {}
    /// The Return key: in the search field it goes to the next place, and
    /// elsewhere it removes what is picked.
    public mutating func pressReturn(inSearchField: Bool) {}
    public mutating func cancel() {}
    public mutating func remove() {}
    /// Takes back the latest removal.
    public mutating func undo() {}
}
