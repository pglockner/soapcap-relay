import Foundation
import SoapcapCore
import Speech

/// Text as it is being heard: `isFinal` false is the recognizer's current
/// guess for a stretch of speech, replaced by later lines until one is final.
public struct LiveLine: Equatable, Sendable {
    public var speaker: String
    public var text: String
    public var isFinal: Bool

    public init(speaker: String, text: String, isFinal: Bool) {
        self.speaker = speaker
        self.text = text
        self.isFinal = isFinal
    }
}

/// One side of a session, heard and transcribed: a `Track`, or a stand-in in
/// tests.
protocol CaptureSide: AnyObject, Sendable {
    var isPaused: Bool { get set }
    /// Stops listening. What was heard is still to be transcribed.
    func endInput() async
    /// Every segment, once the recognizer is through what was heard.
    func finish() async -> [Segment]
}

/// Captures the microphone and the Mac's audio output together and
/// transcribes both on-device. No audio is stored.
public final class CaptureSession: @unchecked Sendable {
    /// Lines as they are heard, from both sides, until `stop()`.
    public let live: AsyncStream<LiveLine>
    private let liveContinuation: AsyncStream<LiveLine>.Continuation
    private var sides: [any CaptureSide]

    public convenience init() { self.init(sides: []) }

    init(sides: [any CaptureSide]) {
        self.sides = sides
        (live, liveContinuation) = AsyncStream.makeStream(of: LiveLine.self)
    }

    /// With `echoCancellation`, the microphone is heard through Apple's voice
    /// processing, which takes out what the Mac's speakers play.
    public func start(micLabel: String = "Therapist", systemLabel: String = "Client",
                      locale: Locale = Locale(identifier: Locale.current.identifier),
                      echoCancellation: Bool = true) async throws {
        let continuation = liveContinuation
        var made: [Track] = []
        let microphone = MicrophoneSource(engine: SystemInputEngine(cancelsEcho: echoCancellation))
        for (source, label) in [(microphone as AudioSource, micLabel), (SystemAudioSource(), systemLabel)] {
            let transcriber = try await Recognizer.transcriber(locale: locale, live: true)
            made.append(Track(source: source, speaker: label, transcriber: transcriber) { continuation.yield($0) })
        }
        try await Recognizer.prepare(made.map(\.module), locale: locale)
        do {
            for track in made { try await track.start() }
        } catch {
            _ = await Self.finish(made)
            throw error
        }
        sides = made
    }

    public func pause() { for side in sides { side.isPaused = true } }
    public func resume() { for side in sides { side.isPaused = false } }

    /// Ends capture and returns both sides' segments, ready for `Transcript.render`.
    public func stop() async -> [Segment] {
        let segments = await Self.finish(sides)
        sides = []
        liveContinuation.finish()
        return segments
    }

    /// Both sides stop listening before either is transcribed: the first one's
    /// recognizer takes a moment, in which the other would still be heard.
    private static func finish(_ sides: [any CaptureSide]) async -> [Segment] {
        for side in sides { await side.endInput() }
        var segments: [Segment] = []
        for side in sides { segments += await side.finish() }
        return segments
    }
}
