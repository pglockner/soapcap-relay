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
    private let input = AsyncStream.makeStream(of: AnalyzerInput.self)
    private let lock = NSLock()
    private var times = SoundTimes()
    private var paused = false
    private var ended = false
    private var results: Task<[Segment], Never>?

    /// `time` is the session's, which both sides go by.
    init(source: AudioSource, speaker: String, transcriber: SpeechTranscriber, time: SessionTime = SessionTime(),
         onLive: @escaping @Sendable (LiveLine) -> Void) {
        self.source = source
        self.speaker = speaker
        self.transcriber = transcriber
        self.time = time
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
        try await StartTimes.time("recognizer started") { try await analyzer.start(inputSequence: input.stream) }
        let transcriber = transcriber, speaker = speaker, onLive = onLive
        results = Task { [weak self] in
            var segments: [Segment] = []
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { onLive(LiveLine(speaker: speaker, text: text, isFinal: result.isFinal)) }
                    if result.isFinal {
                        segments += Segmenter.segments(in: result.text, speaker: speaker, firstID: segments.count + 1,
                                                       place: { self?.place($0) ?? ($0, false) })
                    }
                }
            } catch {}
            return segments
        }
    }

    /// Notes where in the session `buffer` belongs, if it is to be heard at all.
    private func takesIn(_ buffer: AVAudioPCMBuffer) -> Bool {
        let length = Double(buffer.frameLength) / buffer.format.sampleRate
        guard !isPaused, let (start, isSure) = time.place(heard: (buffer as? HeardBuffer)?.heard, length: length) else { return false }
        lock.withLock { times.add(length: length, start: start, isSure: isSure) }
        return true
    }

    private func place(_ time: Double) -> (time: Double, isSure: Bool) { lock.withLock { times.place(time) } }

    /// While paused, incoming audio is dropped, and the session's clock
    /// stands still too.
    var isPaused: Bool {
        get { lock.withLock { paused } }
        set { lock.withLock { paused = newValue } }
    }

    func endInput() async {
        guard lock.withLock({ defer { ended = true }; return !ended }) else { return }
        await source.stop()
        input.continuation.finish()
    }

    /// Stops the source if it still runs, lets the recognizer finish what it has, and returns every segment.
    func finish() async -> [Segment] {
        await endInput()
        // A track that never started has nothing to finish, and a recognizer
        // that was never started never says it has.
        guard let results else { return [] }
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        return await results.value
    }
}
