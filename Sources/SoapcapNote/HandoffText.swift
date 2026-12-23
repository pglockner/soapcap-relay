import SoapcapDeidentify

/// The text handed over to the clinician's own AI service: the instructions
/// for a note, the session in a few words, and the transcript; or, for a
/// clinician who asks in their own words, the transcript alone. What the
/// screen shows, what is copied and what is saved are all this.
public struct HandoffText: Equatable, Sendable {
    public let text: String

    /// A nil `format` is no prompt. `silent` is the side nothing was heard
    /// from, whose part of the note is then left to the clinician.
    public init(format: NoteFormat?, transcript: DeidentifiedTranscript, minutes: Int, silent: SpeakerRole? = nil) {
        guard let format else {
            text = transcript.text
            return
        }
        var parts = [Prompts.instructions(for: format),
                     "Put this line above the note, followed by a blank line:\n\(SessionLine.line(minutes: minutes))"]
        if let silent { parts.append(Self.leftToClinician(silent, format)) }
        parts.append("TRANSCRIPT:\n\(transcript.text)")
        text = parts.joined(separator: "\n\n")
    }

    /// The sections that rest on what a side said are the clinician's to
    /// write when that side was never heard.
    private static func leftToClinician(_ silent: SpeakerRole, _ format: NoteFormat) -> String {
        let sections = switch (silent.isClient, format) {
        case (true, .soap): "SUBJECTIVE and OBJECTIVE"
        case (true, .dap): "DATA"
        case (true, .birp): "BEHAVIOR and RESPONSE"
        case (false, .soap), (false, .dap): "ASSESSMENT and PLAN"
        case (false, .birp): "INTERVENTION and PLAN"
        }
        return "Nothing was heard from the \(silent.rawValue.lowercased()), so that side of the session is missing from the transcript. "
            + "Do not guess at it. Under \(sections), write only: To be completed by the clinician."
    }
}
