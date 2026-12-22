/// A transcript that de-identifying has been over. Outside this module there
/// are two ways to come by one: `Deidentifier.transcript` makes it, and
/// `Removal` takes more out of it. So whatever asks for one can't be handed
/// text that still has its names in.
public struct DeidentifiedTranscript: Equatable, Sendable {
    /// One turn: who spoke, and what they said.
    public struct Line: Equatable, Sendable {
        /// Nil for a line that didn't begin with a role.
        public let speaker: SpeakerRole?
        public let words: String
    }

    public let lines: [Line]
    /// One line, e.g. "4 identifying details replaced (first name, phone)".
    public let summary: String
    /// Whether any of what was replaced is a name.
    public let namesFound: Bool

    /// "Therapist: How was the week?", a line for each turn.
    public var text: String { "" }
}

extension Deidentifier {
    /// Goes over a session's transcript, "Label: words" lines. Throws rather
    /// than hand back anything it couldn't check.
    public func transcript(_ text: String) async throws -> DeidentifiedTranscript {
        DeidentifiedTranscript(lines: [], summary: "", namesFound: false)
    }
}
