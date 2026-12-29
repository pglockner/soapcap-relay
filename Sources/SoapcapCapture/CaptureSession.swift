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

/// What a start is still waiting for, for the screen to say.
public enum CaptureWait: Equatable, Sendable {
    case lastSession, speechModel, microphone, callAudio, microphoneAndCallAudio
}

/// One side of a session, heard and transcribed: a `Track`, or a stand-in in
/// tests.
protocol CaptureSide: AnyObject, Sendable {
    var isPaused: Bool { get set }
    /// Returns once it is up. What it hears is dropped while it is paused.
    func start() async throws
    /// Stops listening. What was heard is still to be transcribed.
    func endInput() async
    /// Every segment, once the recognizer is through what was heard.
    func finish() async -> [Segment]
    /// The speaker, if not all that was heard could be transcribed.
    var unfinished: String? { get }
}

extension CaptureSide {
    /// A stand-in may be up from the first.
    func start() async throws {}
    var unfinished: String? { nil }
}

/// Captures the microphone and the Mac's audio output together and
/// transcribes both on-device. No audio is stored.
public final class CaptureSession: @unchecked Sendable {
    /// Lines as they are heard, from both sides, until `stop()`.
    public let live: AsyncStream<LiveLine>
    private let liveContinuation: AsyncStream<LiveLine>.Continuation
    /// What the start is waiting for, as that changes, until it is over.
    public let waits: AsyncStream<CaptureWait>
    private let waitContinuation: AsyncStream<CaptureWait>.Continuation
    private let time: SessionTime
    private let patience: Duration
    private var sides: [any CaptureSide]
    /// Whose words may be missing at the end, once it is stopped.
    public private(set) var unfinished: [String] = []
    /// Makes the microphone and the call's audio, given whether to cancel echo.
    private let sources: (Bool) -> (microphone: AudioSource, call: AudioSource)

    public convenience init() { self.init(sides: []) }

    /// Tests give sides that are already up, or sources and a clock of their own.
    init(sides: [any CaptureSide] = [], time: SessionTime = SessionTime(), patience: Duration = Patience.usual,
         sources: @escaping (Bool) -> (microphone: AudioSource, call: AudioSource) = {
        (MicrophoneSource(engine: SystemInputEngine(cancelsEcho: $0)), SystemAudioSource())
    }) {
        self.sides = sides
        self.time = time
        self.patience = patience
        self.sources = sources
        (live, liveContinuation) = AsyncStream.makeStream(of: LiveLine.self)
        (waits, waitContinuation) = AsyncStream.makeStream(of: CaptureWait.self)
    }

    /// Brings both sides up. Nothing is taken in until `begin()`: whichever
    /// side is up first would otherwise be heard before the screen says so.
    /// Canceled, it gives up at once, whatever macOS is still busy with.
    ///
    /// With `echoCancellation`, the microphone is heard through Apple's voice
    /// processing, which takes out what the Mac's speakers play.
    public func start(micLabel: String = "Therapist", systemLabel: String = "Client",
                      locale: Locale = Locale(identifier: Locale.current.identifier),
                      echoCancellation: Bool = true) async throws {
        defer { waitContinuation.finish() }
        let continuation = liveContinuation
        waitContinuation.yield(.speechModel)
        var made: [Track] = []
        let sources = sources(echoCancellation)
        for (source, label) in [(sources.microphone, micLabel), (sources.call, systemLabel)] {
            let transcriber = try await Recognizer.transcriber(locale: locale, live: true)
            made.append(Track(source: source, speaker: label, transcriber: transcriber, time: time, patience: patience) { continuation.yield($0) })
        }
        try await StartTimes.time("speech model there") { try await Recognizer.prepare(made.map(\.module), locale: locale) }
        try Task.checkCancellation()
        try await bringUp(microphone: made[0], call: made[1])
    }

    /// Starts both sides at once, since either can take macOS seconds.
    func bringUp(microphone: any CaptureSide, call: any CaptureSide) async throws {
        defer { waitContinuation.finish() }
        let made = [microphone, call]
        for side in made { side.isPaused = true }
        let starts = zip(made, ["microphone side up", "call side up"] as [StaticString]).map { side, step in
            Task { try await StartTimes.time(step) { try await side.start() } }
        }
        let (ups, up) = AsyncThrowingStream.makeStream(of: CaptureWait.self)
        for (start, other) in zip(starts, [CaptureWait.callAudio, .microphone]) {
            Task {
                do { try await start.value; up.yield(other) } catch { up.finish(throwing: error) }
            }
        }
        waitContinuation.yield(.microphoneAndCallAudio)
        do {
            var count = 0
            // Ends by itself when this is canceled.
            for try await other in ups {
                count += 1
                if count == made.count { break }
                waitContinuation.yield(other)
            }
            try Task.checkCancellation()
        } catch {
            // Neither is waited for: each is closed as soon as it has come
            // up, or has failed to.
            for (side, start) in zip(made, starts) {
                start.cancel()
                Task {
                    _ = await start.result
                    _ = await side.finish()
                }
            }
            throw error
        }
        sides = made
    }

    /// Takes both sides in from here on.
    public func begin() { resume() }

    public func pause() { time.rest(); for side in sides { side.isPaused = true } }
    public func resume() { time.run(); for side in sides { side.isPaused = false } }

    /// Ends capture and returns both sides' segments, ready for `Transcript.render`.
    public func stop() async -> [Segment] {
        // Nothing more is taken in from here on, however long macOS takes.
        pause()
        let segments = await Self.finish(sides)
        unfinished = sides.compactMap(\.unfinished)
        sides = []
        liveContinuation.finish()
        return segments
    }

    /// Both sides stop listening before either is transcribed, and neither
    /// waits for the other.
    private static func finish(_ sides: [any CaptureSide]) async -> [Segment] {
        await withTaskGroup { group in for side in sides { group.addTask { await side.endInput() } } }
        let finishing = sides.map { side in Task { await side.finish() } }
        var segments: [Segment] = []
        for side in finishing { segments += await side.value }
        return segments
    }
}
