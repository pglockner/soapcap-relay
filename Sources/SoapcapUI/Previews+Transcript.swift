// Debug builds only: the app as shipped has no detector that finds nothing.
#if DEBUG
import SoapcapCore
import SoapcapDeidentify
import SoapcapPII
import SwiftUI

// The transcript: de-identified or not, and long sessions with the minute
// index and pauses.

/// Finds nothing, so that a preview needs no model.
private struct FindsNothing: PIIDetector {
    func spans(in text: String) async throws -> [Span] { [] }
}

private struct Fails: PIIDetector {
    func spans(in text: String) async throws -> [Span] { throw DeidentifyError.lineCountChanged }
}

private let spoken = previewLines.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n")

/// Shows `text` as a transcript that de-identifying has been over.
@MainActor private func showDeidentified(_ m: SessionModel, _ text: String, times: [Int] = [2, 9, 21, 24], pauses: [SessionPause] = [], seconds: Int = 30) {
    _ = Task { m.show(try await Deidentifier(detector: FindsNothing()).transcript(text), seconds: seconds, lineTimes: times, pauses: pauses) }
}

/// Shows what was heard, which couldn't be de-identified.
@MainActor private func notDeidentified(_ m: SessionModel) -> some View {
    m.takeUp(previewLines.enumerated().map { Segment(speaker: $1.speaker, start: Double($0) * 7, id: $0, text: $1.text) }, mic: "Therapist", system: "Client", seconds: 30)
    return ContentView().environmentObject(m).frame(width: 560, height: 420)
}

#Preview("Transcript") { sampleScreen { showDeidentified($0, spoken) } }

#Preview("Transcript, dark") { sampleScreen { showDeidentified($0, spoken) }.preferredColorScheme(.dark) }

#Preview("Transcript, not de-identified") {
    let setup = ModelSetup(presence: { .complete }, defaults: UserDefaults(suiteName: "relay-previews")!, delete: {})
    notDeidentified(SessionModel(deidentifying: ModelDeidentifying(detector: Fails(), setup: setup), setup: setup))
}

#Preview("Transcript, model failed its check") {
    let setup = ModelSetup(presence: { .partial }, defaults: UserDefaults(suiteName: "relay-previews")!, delete: {})
    notDeidentified(SessionModel(deidentifying: ModelDeidentifying(detector: Fails(), setup: setup), setup: setup))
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
    showDeidentified(m, lines.joined(separator: "\n"), times: times, pauses: pauses, seconds: minutes * 60)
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
        showDeidentified($0, spoken, times: [2, 9, 81, 84], pauses: [SessionPause(at: 15, length: 95)], seconds: 90)
    }
}
#endif
