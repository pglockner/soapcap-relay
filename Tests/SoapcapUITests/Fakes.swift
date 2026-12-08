import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
import SoapcapNote
import XCTest
@testable import SoapcapUI

/// Scripted capture: returns `segments` on stop and records what it was asked to do.
final class FakeCapture: Capturing {
    let live: AsyncStream<LiveLine>
    private let continuation: AsyncStream<LiveLine>.Continuation
    var segments: [Segment]
    var startError: Error?
    var calls: [String] = []
    var started = (mic: "", system: "", locale: "")

    init(_ segments: [Segment] = [], startError: Error? = nil) {
        (live, continuation) = AsyncStream.makeStream(of: LiveLine.self)
        self.segments = segments
        self.startError = startError
    }

    func start(micLabel: String, systemLabel: String, locale: Locale, echoCancellation: Bool) async throws {
        calls.append("start")
        started = (micLabel, systemLabel, locale.identifier)
        if let startError { throw startError }
    }
    func pause() { calls.append("pause") }
    func resume() { calls.append("resume") }
    func stop() async -> [Segment] { calls.append("stop"); continuation.finish(); return segments }
    func hear(_ line: LiveLine) { continuation.yield(line) }
}

/// Scripted drafting: returns a note naming the format, and records what it was asked.
@MainActor final class FakeDrafter: Drafting {
    var warnings: [String] = []
    var error: Error?
    /// The note to hand back; a one-section note naming the format when nil.
    var text: String?
    var asked: [(format: NoteFormat, transcript: String, minutes: Int, systemLabel: String)] = []
    var releases = 0
    /// How long the model takes to go, in nanoseconds.
    var releaseDelay: UInt64 = 0
    /// How long a draft takes, in nanoseconds, unless it is stopped.
    var draftDelay: UInt64 = 150_000_000
    /// "draft" as each draft starts and "released" as each release ends.
    var events: [String] = []

    func draft(format: NoteFormat, transcript: String, minutes: Int, systemLabel: String,
               progress: @escaping @Sendable (DraftProgress) -> Void) async throws -> DraftedNote {
        asked.append((format, transcript, minutes, systemLabel))
        events.append("draft")
        progress(DraftProgress(title: "Drafting…", tokens: 7))
        try? await Task.sleep(nanoseconds: draftDelay)
        if let error { throw error }
        return DraftedNote(text: text ?? "SUBJECTIVE:\nformat \(format.rawValue)\nNote about Bob", warnings: warnings)
    }

    func release() async {
        releases += 1
        try? await Task.sleep(nanoseconds: releaseDelay)
        events.append("released")
    }
}

let hello = [Segment(speaker: "Therapist", start: 0, end: 1, id: 1, text: "hi Bob"),
             Segment(speaker: "Client", start: 2, end: 3, id: 1, text: "hello")]

/// Scripted de-identifying: replaces "Bob", and records what kind of text it was given.
@MainActor final class FakeDeidentifier: Deidentifying {
    var availability = ModelAvailability.ready
    var error: Error?
    var kinds: [LabeledText.Kind] = []
    /// What it says it found; "Bob" is replaced either way.
    var namesFound = true
    /// While set, each call waits here until `release()`.
    var holds = false
    private(set) var held: CheckedContinuation<Void, Never>?

    func refresh() -> ModelAvailability { availability }

    func release() {
        holds = false
        held?.resume()
        held = nil
    }

    func deidentify(_ text: String, kind: LabeledText.Kind) async throws -> Deidentified {
        kinds.append(kind)
        if holds { await withCheckedContinuation { held = $0 } }
        if let error { throw error }
        return Deidentified(text: text.replacingOccurrences(of: "Bob", with: "[FIRST_NAME_1]"), summary: "1 identifying detail replaced (first name)",
                            namesFound: namesFound)
    }
}

/// A detector that finds the words it is given, under their labels, or throws.
struct ScriptedDetector: PIIDetector {
    var words: [String: String] = [:]
    var error: (any Error)?

    func spans(in text: String) async throws -> [Span] {
        if let error { throw error }
        return words.compactMap { word, label in text.range(of: word).map { Span($0, label) } }
    }
}

/// Polls (suspending, so the main run loop and timers keep running).
@MainActor func waitFor(_ what: String, timeout: TimeInterval = 10,
                        file: StaticString = #filePath, line: UInt = #line,
                        _ condition: () -> Bool) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline { XCTFail("timed out waiting for \(what)", file: file, line: line); return }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
}
