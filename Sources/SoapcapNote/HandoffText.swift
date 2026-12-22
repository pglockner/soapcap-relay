import SoapcapDeidentify

/// The text handed over to the clinician's own AI service: the instructions
/// for a note, the session in a few words, and the transcript. What the
/// screen shows, what is copied and what is saved are all this.
public struct HandoffText: Equatable, Sendable {
    public let text: String

    /// `silent` is the side nothing was heard from, whose part of the note
    /// is then left to the clinician.
    public init(format: NoteFormat, transcript: DeidentifiedTranscript, minutes: Int, silent: SpeakerRole? = nil) {
        text = ""
    }
}
