/// A transcript that de-identifying has been over. Outside this module there
/// are two ways to come by one: `Deidentifier.transcript` makes it, and
/// `Removal` takes more out of it. So whatever asks for one can't be handed
/// text that still has its names in.
public struct DeidentifiedTranscript: Equatable, Sendable {
    /// One turn: who spoke, and what they said.
    public struct Line: Equatable, Sendable {
        /// Nil for a line that didn't begin with a role.
        public let speaker: SpeakerRole?
        public internal(set) var words: String
    }

    public internal(set) var lines: [Line]
    /// One line, e.g. "4 identifying details replaced (first name, phone)".
    public let summary: String
    /// Whether any of what was replaced is a name.
    public let namesFound: Bool

    /// "Therapist: How was the week?", a line for each turn.
    public var text: String {
        lines.map { line in line.speaker.map { "\($0.rawValue): \(line.words)" } ?? line.words }.joined(separator: "\n")
    }
}

extension Deidentifier {
    /// Goes over a session's transcript, "Label: words" lines. Throws rather
    /// than hand back anything it couldn't check.
    ///
    /// Only a role counts as a label. Whatever else stands before a colon
    /// is read with the words and replaced like them.
    public func transcript(_ text: String) async throws -> DeidentifiedTranscript {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> (SpeakerRole?, Substring) in
            guard let colon = line.range(of: ": "), let role = SpeakerRole(rawValue: String(line[..<colon.lowerBound])) else { return (nil, line) }
            return (role, line[colon.upperBound...])
        }
        // The words alone, with no labels: every line is read.
        let done = try await deidentify(lines.map(\.1).joined(separator: "\n"), kind: .note)
        let words = done.text.split(separator: "\n", omittingEmptySubsequences: false)
        guard words.count == lines.count else { throw DeidentifyError.lineCountChanged }
        return DeidentifiedTranscript(lines: zip(lines, words).map { DeidentifiedTranscript.Line(speaker: $0.0, words: String($1)) },
                                      summary: done.summary, namesFound: done.namesFound)
    }
}
