import AVFoundation
import SoapcapCore
import Speech

/// One audio source transcribed as one speaker.
final class Track: CaptureSide, @unchecked Sendable {
    let speaker: String
    private let source: AudioSource
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let onLive: @Sendable (LiveLine) -> Void
    private let time: SessionTime
    let patience: Patience
    private let input = AsyncStream.makeStream(of: AnalyzerInput.self)
    private let lock = NSLock()
    private var stamps = Stamps()
    private var times = SoundTimes()
    private var hasSound = false
    private var segments: [Segment] = []
    /// The recognizer's latest guess at what follows them.
    private var guess: AttributedString?
    private var gaveUp = false
    private var paused = false
    private var ended = false
    private var results: Task<Void, Never>?

    /// `time` is the session's, which both sides go by.
    init(source: AudioSource, speaker: String, transcriber: SpeechTranscriber, time: SessionTime = SessionTime(), patience: Duration = Patience.usual,
         onLive: @escaping @Sendable (LiveLine) -> Void) {
        self.source = source
        self.speaker = speaker
        self.transcriber = transcriber
        self.time = time
        self.patience = Patience(patience)
        self.onLive = onLive
        analyzer = SpeechAnalyzer(modules: [transcriber])
    }

    var module: any SpeechModule { transcriber }

    func start() async throws {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw CaptureError.noAudioFormat
        }
        let continuation = input.continuation
        source.onProblem = { [speaker, onLive] problem in
            onLive(LiveLine(speaker: speaker, text: "[\(problem)]", isFinal: true))
        }
        try await source.start(format: format) { [weak self] buffer in
            if let self, self.takesIn(buffer) { continuation.yield(AnalyzerInput(buffer: buffer)) }
        }
        // Given up while macOS was busy with it: `finish()` closes it.
        try Task.checkCancellation()
        await analyzer.setVolatileRangeChangedHandler { [patience] _, _, _ in patience.sign() }
        try await StartTimes.time("recognizer started") { try await analyzer.start(inputSequence: input.stream) }
        let transcriber = transcriber, speaker = speaker, onLive = onLive
        results = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { onLive(LiveLine(speaker: speaker, text: text, isFinal: result.isFinal)) }
                    self?.take(result.text, isFinal: result.isFinal)
                }
            } catch is CancellationError {} catch { self?.lock.withLock { self?.gaveUp = true } }
        }
    }

    private func take(_ text: AttributedString, isFinal: Bool) {
        patience.sign()
        let new = isFinal ? cut(text, after: lock.withLock { segments.count }) : []
        lock.withLock {
            segments += new
            guess = isFinal ? nil : text
        }
    }

    private func cut(_ text: AttributedString, after count: Int) -> [Segment] {
        Segmenter.segments(in: text, speaker: speaker, firstID: count + 1, place: place)
    }

    /// Notes where in the session `buffer` belongs, if it is to be heard at all.
    private func takesIn(_ buffer: AVAudioPCMBuffer) -> Bool {
        // Also while paused, to know its stamps by the time it goes on.
        let heard = lock.withLock { stamps.trusted((buffer as? HeardBuffer)?.heard, arriving: time.now()) }
        let length = Double(buffer.frameLength) / buffer.format.sampleRate
        guard length > 0, !isPaused, let (start, isSure) = time.place(heard: heard, length: length) else { return false }
        lock.withLock {
            times.add(length: length, start: start, isSure: isSure)
            hasSound = true
        }
        return true
    }

    private func place(_ time: Double) -> (time: Double, isSure: Bool) { lock.withLock { times.place(time) } }

    /// While paused, incoming audio is dropped, and the session's clock
    /// stands still too.
    var isPaused: Bool {
        get { lock.withLock { paused } }
        set { lock.withLock { paused = newValue } }
    }

    /// The speaker, if not all that was heard could be transcribed.
    var unfinished: String? { lock.withLock { gaveUp } ? speaker : nil }

    func endInput() async {
        guard lock.withLock({ defer { ended = true }; return !ended }) else { return }
        // Core Audio can be stuck too. What it still sends isn't taken in.
        _ = await patience.outlasts { [source] in await source.stop() }
        isPaused = true
        input.continuation.finish()
    }

    /// Stops the source if it still runs, lets the recognizer finish what it
    /// has, and returns every segment. If the recognizer is stuck, those it
    /// has given so far.
    func finish() async -> [Segment] {
        await endInput()
        // A track that never started has nothing to finish.
        guard let results else { return [] }
        let analyzer = analyzer
        // A recognizer that was given no sound never says it is through.
        guard lock.withLock({ hasSound }) else {
            results.cancel()
            Task { await analyzer.cancelAndFinishNow() }
            return []
        }
        let isThrough = await patience.outlasts {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            await results.value
        }
        if !isThrough {
            results.cancel()
            Task { await analyzer.cancelAndFinishNow() }
            lock.withLock { gaveUp = true }
        }
        // A guess is left over only if it didn't get to the end. Read together:
        // in between, it could become final and be there twice.
        let (done, rest) = lock.withLock { (segments, guess) }
        return done + (rest.map { cut($0, after: done.count) } ?? [])
    }
}
