import Foundation
import SoapcapCapture
import SoapcapCore

/// A session while it is heard: the capture, its clock, and the last few
/// lines from each side. It is over once it is stopped.
@MainActor final class Recording: ObservableObject {
    /// How many lines the live strip keeps.
    nonisolated static let liveLimit = 12

    /// The labels it is recorded with; Settings may change meanwhile.
    let mic: String, system: String
    /// Seconds heard; stands still while paused.
    @Published private(set) var elapsed = 0
    @Published private(set) var liveLines: [LiveLine] = []
    /// What it waits for before it can listen. Nil once it does.
    @Published var waitsFor: CaptureWait? = .lastSession
    private(set) var pauses: [SessionPause] = []
    private(set) var began: Date
    private(set) var stopped: Date

    private let capture: Capturing
    private let now: () -> Date
    private var stopwatch = Stopwatch()
    private var timer: Timer?
    private var starting: Task<Void, any Error>?
    private var stopping: Task<[Segment], Never>?

    init(capture: Capturing, mic: String, system: String, now: @escaping () -> Date) {
        self.capture = capture
        self.mic = mic
        self.system = system
        self.now = now
        began = now()
        stopped = began
    }

    /// Brings both sides up. Nothing is heard until `begin()`.
    func start(locale: Locale, echoCancellation: Bool) async throws {
        let starting = Task { try await capture.start(micLabel: mic, systemLabel: system, locale: locale, echoCancellation: echoCancellation) }
        self.starting = starting
        let watching = Task { [weak self, waits = capture.waits] in
            for await wait in waits where !Task.isCancelled { self?.waitsFor = wait }
        }
        defer { watching.cancel() }
        try await starting.value
    }

    /// Whether the session has only just begun, and those in the room are
    /// still to be told so. Not after a pause: they know by then.
    var isNew: Bool { waitsFor == nil && elapsed < Self.newFor && pauses.isEmpty }
    nonisolated static let newFor = 5

    /// Listens, and runs the clock, from here on.
    func begin() {
        guard stopping == nil else { return }
        waitsFor = nil
        began = now()
        run()
        capture.begin()
        Task { [weak self, live = capture.live] in for await line in live { self?.heard(line) } }
    }

    private func run() {
        stopwatch.run(at: now())
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func rest() { timer?.invalidate(); timer = nil }

    func tick() { if stopping == nil { elapsed = stopwatch.seconds(at: now()) } }

    /// Nothing is heard while paused, and the clock stands still.
    func pause() {
        capture.pause()
        rest()
        elapsed = stopwatch.pause(at: now())
        pauses.append(SessionPause(at: elapsed))
    }

    func resume() {
        endPause()
        capture.resume()
        run()
    }

    /// Notes how long the pause in hand lasted, as it ends. The session's
    /// clock stood still meanwhile, so this is the only record of it.
    private func endPause() {
        guard let length = stopwatch.endPause(at: now()), !pauses.isEmpty else { return }
        pauses[pauses.count - 1].length = length
    }

    /// Ends it, at once for the clock, and gives what was heard once all of
    /// it is transcribed. One that is still starting is told to give up.
    @discardableResult func stop() -> Task<[Segment], Never> {
        if let stopping { return stopping }
        if waitsFor != nil { starting?.cancel() }
        // At once, not when the task below gets its turn.
        if timer != nil { capture.pause() }
        endPause()
        rest()
        elapsed = stopwatch.halt(at: now())
        stopped = now()
        let task = Task { [starting, capture] in
            _ = try? await starting?.value
            return await capture.stop()
        }
        stopping = task
        return task
    }

    /// Once it is transcribed, the speakers whose last words may be missing.
    var unfinished: [String] { capture.unfinished }

    /// Folds a line into the live strip: a speaker's in-progress line is
    /// replaced by each newer one until it is final.
    func heard(_ line: LiveLine) {
        if let i = liveLines.lastIndex(where: { $0.speaker == line.speaker && !$0.isFinal }) {
            liveLines[i] = line
        } else {
            liveLines.append(line)
        }
        if liveLines.count > Self.liveLimit { liveLines.removeFirst(liveLines.count - Self.liveLimit) }
    }
}
