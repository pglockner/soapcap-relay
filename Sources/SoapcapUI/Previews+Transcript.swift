// Debug builds only: the app as shipped has no detector that finds nothing.
#if DEBUG
import SoapcapDeidentify
import SoapcapPII
import SwiftUI

// The transcript: de-identified or not, and long sessions with the minute
// index and pauses.

/// Finds nothing, so that a preview needs no model.
private struct FindsNothing: PIIDetector {
    func spans(in text: String) async throws -> [Span] { [] }
}

private let spoken = previewLines.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n")

/// Shows `text` as a transcript that de-identifying has been over.
@MainActor private func showDeidentified(_ m: SessionModel, _ text: String) {
    m.phase = .transcript
    _ = Task { m.removal = Removal(try await Deidentifier(detector: FindsNothing()).transcript(text)) }
}

#Preview("Transcript") {
    sampleScreen {
        $0.lineTimes = [2, 9, 21, 24]
        showDeidentified($0, spoken)
    }
}

#Preview("Transcript, dark") {
    sampleScreen {
        $0.lineTimes = [2, 9, 21, 24]
        showDeidentified($0, spoken)
    }
    .preferredColorScheme(.dark)
}

#Preview("Transcript, not de-identified") {
    sampleScreen {
        $0.setup.show(.ready)
        $0.heard = spoken
        $0.phase = .transcript
        $0.deidentifyError = DeidentifyError.lineCountChanged.localizedDescription
    }
}

#Preview("Transcript, model failed its check") {
    sampleScreen {
        $0.heard = spoken
        $0.setup.show(.damaged(nil))
        $0.refreshDeidentify()
        $0.phase = .transcript
    }
}

/// A made-up session of so many minutes, for the transcript's minute index.
@MainActor private func longSession(_ m: SessionModel, minutes: Int, pauses: [SessionPause] = []) {
    let said: [(who: String, what: String)] = [
        ("Therapist", "How has your sleep been since we last spoke?"),
        ("Client", "Better, mostly. The breathing exercises helped the first few nights, and then on Thursday it all went sideways again."),
        ("Therapist", "What happened on Thursday?"),
        ("Client", "I had the argument with my sister about the house. I didn't sleep at all after that, I just lay there going over what I should have said."),
        ("Therapist", "That sounds exhausting."),
        ("Client", "It was. And then work the next day."),
        ("Therapist", "When you were lying awake, did you try any of what we practiced?"),
        ("Client", "The counting, for a bit. It works until I notice that it's working, if that makes sense."),
        ("Therapist", "It does. That's very common."),
    ]
    var lines: [String] = [], times: [Int] = []
    var time = 3
    while time < minutes * 60 {
        let line = said[lines.count % said.count]
        lines.append(line.who + ": " + line.what)
        times.append(time)
        time += 3 + line.what.count / 14
    }
    m.lineTimes = times
    m.pauses = pauses
    m.elapsed = minutes * 60
    showDeidentified(m, lines.joined(separator: "\n"))
}

#Preview("Transcript, a long session") {
    sampleScreen { longSession($0, minutes: 53) }
}

#Preview("Transcript, a long session, at its end") {
    sampleScreen { longSession($0, minutes: 53) }.defaultScrollAnchor(.bottom)
}

#Preview("Transcript, a short session") {
    sampleScreen { longSession($0, minutes: 7, pauses: [SessionPause(at: 40, length: 95)]) }
}

#Preview("Transcript, a session paused twice") {
    sampleScreen { longSession($0, minutes: 53, pauses: [SessionPause(at: 760, length: 95), SessionPause(at: 1875, length: 600)]) }
}

#Preview("Transcript, with a pause in it") {
    sampleScreen {
        $0.lineTimes = [2, 9, 81, 84]
        $0.pauses = [SessionPause(at: 15, length: 95)]
        showDeidentified($0, spoken)
    }
}
#endif
