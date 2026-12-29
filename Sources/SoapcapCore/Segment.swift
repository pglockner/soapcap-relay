import Foundation

/// One stretch of transcribed speech. `speaker` is which AUDIO SOURCE picked
/// it up (microphone or system audio), not a voiceprint.
public struct Segment: Equatable, Sendable {
    public var speaker: String
    public var start: Double
    public var end: Double
    public var id: Int
    public var text: String
    /// Its words and when each was heard, where that is known.
    public var words: [Word]

    public struct Word: Equatable, Sendable {
        public var text: String
        /// Nil where the clock can't tell well enough to compare it with the other side.
        public var start: Double?

        public init(_ text: String, start: Double?) {
            self.text = text
            self.start = start
        }
    }

    public init(speaker: String = "Speaker", start: Double = 0, end: Double? = nil, id: Int = 0, text: String, words: [Word] = []) {
        self.speaker = speaker
        self.start = start
        self.end = end ?? start
        self.id = id
        self.text = text
        self.words = words
    }
}
