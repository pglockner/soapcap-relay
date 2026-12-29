import Foundation

/// Turns segments into a readable, speaker-attributed transcript:
///
///     Therapist: How was the week?
///     Client: Rough. I barely slept.
public enum Transcript {
    /// Under this many words a transcript is short: too short to fill every
    /// section of a note, and too short for having no names in it to be
    /// worth a caution. A guess; no sample is that short and nameless.
    public static let shortWords = 150

    /// One speaker's uninterrupted run of segments.
    public struct Turn: Equatable, Sendable {
        public var speaker: String
        public var text: String
        /// When the turn began, in seconds of the session heard.
        public var start: Double
    }

    /// Without headphones there's a one-directional leak: whatever plays
    /// through the speakers (the other party) is audible in the room, so the
    /// microphone hears it too and it is transcribed a second time under the
    /// mic label. The reverse doesn't happen. An echo is the same words at the
    /// same moment; the same words a moment later are somebody repeating them,
    /// as therapists do. So each word of a mic-side segment is looked for on
    /// the other side by the session's clock, however either side was cut
    /// into segments. Bias is toward NOT dropping when unsure: a missed echo
    /// is a harmless duplicate line, a wrongly dropped segment is lost
    /// content. So a word the clock can't place counts as the mic's own.
    public struct Dedupe: Equatable, Sendable {
        /// How long (s) after the other side's word its echo can be heard. The
        /// little before it is for the recognizer's times, which aren't exact.
        public var lag = -0.1...0.4
        /// The share of a segment's words (0-1) that must be echoes for it to be one.
        public var threshold = 0.7
        /// Segments with fewer different words are never dropped: two people
        /// often say "yeah" or "so" at once.
        public var minWords = 2

        public init() {}
    }

    /// `mic`/`system` are the two sources' speaker labels; leave them empty
    /// for single-track input, where there is nothing to compare against.
    public static func render(_ segments: [Segment], mic: String = "", system: String = "",
                              dedupe: Dedupe? = Dedupe()) -> String {
        render(turns(segments, mic: mic, system: system, dedupe: dedupe))
    }

    /// One line for each turn.
    public static func render(_ turns: [Turn]) -> String {
        turns.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n")
    }

    public static func turns(_ segments: [Segment], mic: String = "", system: String = "",
                             dedupe: Dedupe? = Dedupe()) -> [Turn] {
        var ordered = segments
            .map { s in var s = s; s.text = s.text.trimmingCharacters(in: .whitespacesAndNewlines); return s }
            // A segment with no word in it says nothing: the recognizer
            // sometimes hears a breath or a click as a lone full stop.
            .filter { $0.text.contains { $0.isLetter || $0.isNumber } }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        if let dedupe { ordered = removingEchoes(ordered, mic: mic, system: system, dedupe) }
        return ordered.reduce(into: [Turn]()) { turns, s in
            if let last = turns.indices.last, turns[last].speaker == s.speaker {
                turns[last].text += " " + s.text
            } else {
                turns.append(Turn(speaker: s.speaker, text: s.text, start: s.start))
            }
        }
    }

    public static func removingEchoes(_ segments: [Segment], mic: String, system: String,
                                      _ dedupe: Dedupe = Dedupe()) -> [Segment] {
        guard !mic.isEmpty, !system.isEmpty, mic != system else { return segments }
        // When each word was heard on the other side; one echoes only once.
        var heard: [String: [Double]] = [:]
        for word in segments.filter({ $0.speaker == system }).flatMap(\.words) {
            if let start = word.start { heard[plain(word.text), default: []].append(start) }
        }
        return segments.filter { m in
            guard m.speaker == mic else { return true }
            let said = m.words.map { (text: plain($0.text), start: $0.start) }.filter { !$0.text.isEmpty }
            guard Set(said.map(\.text)).count >= dedupe.minWords else { return true }
            var left = heard, echoed = 0
            for word in said {
                guard let start = word.start,
                      let i = left[word.text]?.firstIndex(where: { dedupe.lag.contains(start - $0) }) else { continue }
                left[word.text]?.remove(at: i)
                echoed += 1
            }
            guard Double(echoed) >= dedupe.threshold * Double(said.count) else { return true }
            heard = left
            return false
        }
    }

    /// A warning when the microphone was heard but the other side never was,
    /// as when the app can't hear what the Mac is playing; nil otherwise.
    public static func oneSidedNotice(_ segments: [Segment], mic: String, system: String) -> String? {
        guard segments.contains(where: { $0.speaker == mic }),
              !segments.contains(where: { $0.speaker == system }) else { return nil }
        return "Heard your side (\(mic)) but nothing from the other party (\(system)). "
            + "Use Check to see whether Relay can hear what the Mac is playing."
    }

    /// A word without its capitals and punctuation, but for what is between
    /// two digits: "3.5" isn't "35", nor "10:30" "1030".
    private static func plain(_ word: String) -> String {
        let all = Array(word.lowercased())
        return String(all.indices.filter { i in
            all[i].isLetter || all[i].isNumber
                || i > 0 && i + 1 < all.count && all[i - 1].isNumber && all[i + 1].isNumber
        }.map { all[$0] })
    }
}
