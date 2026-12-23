import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
import SoapcapNote
import XCTest
@testable import SoapcapUI

// Everything a check would otherwise reach outside itself for: a call, the
// de-identification model, settings, the clipboard and other apps.

/// A call in which `segments` were said.
final class FakeCall: Capturing {
    let live = AsyncStream<LiveLine> { $0.finish() }
    var segments: [Segment]
    private(set) var starts = 0
    private(set) var stops = 0
    /// While true, what was heard is still being worked out.
    var isSlowToStop = false

    init(_ segments: [Segment]) { self.segments = segments }

    func start(micLabel: String, systemLabel: String, locale: Locale, echoCancellation: Bool) async throws { starts += 1 }
    func pause() {}
    func resume() {}
    func stop() async -> [Segment] {
        stops += 1
        while isSlowToStop { try? await Task.sleep(nanoseconds: 10_000_000) }
        return segments
    }

    /// "Therapist: hi" lines as what was heard, `apart` seconds from each other.
    static func segments(_ lines: [String], apart: Double = 5) -> [Segment] {
        lines.enumerated().map { i, line in
            let cut = line.range(of: ": ")
            return Segment(speaker: cut.map { String(line[..<$0.lowerBound]) } ?? "Client", start: Double(i) * apart, end: Double(i) * apart + 1,
                           id: i, text: cut.map { String(line[$0.upperBound...]) } ?? line)
        }
    }
}

/// Finds the words it is given wherever they stand, under their labels.
final class WordDetector: PIIDetector, @unchecked Sendable {
    private let lock = NSLock()
    private var words: [String: String]
    private var error: (any Error)?
    private var read: [String] = []

    init(_ words: [String: String] = [:]) { self.words = words }

    /// Everything it was given to read.
    var texts: [String] { lock.withLock { read } }
    func fail(with error: (any Error)?) { lock.withLock { self.error = error } }

    func spans(in text: String) async throws -> [Span] {
        let (words, error) = lock.withLock { read.append(text); return (self.words, self.error) }
        if let error { throw error }
        return words.flatMap { word, label -> [Span] in
            var spans: [Span] = [], from = text.startIndex
            while let found = text.range(of: word, range: from..<text.endIndex) {
                spans.append(Span(found, label))
                from = found.upperBound
            }
            return spans
        }
    }
}

struct Stopped: Error, LocalizedError { var errorDescription: String? { "The model stopped." } }

/// Settings in memory that remember everything put in them, and that answer
/// `unset` for whatever was never set.
final class WatchedDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    private(set) var written: [String] = []
    var unset: Any?

    override func object(forKey key: String) -> Any? { values[key] ?? unset }
    override func string(forKey key: String) -> String? { object(forKey: key) as? String }
    override func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) {
        values[key] = value
        written.append("\(key)=\(value.map { String(describing: $0) } ?? "nil")")
    }
    override func set(_ value: Bool, forKey key: String) { set(value as Any?, forKey: key) }
    override func removeObject(forKey key: String) { values[key] = nil }
}

/// Fails a check that goes online: nothing asked of the network gets there.
final class NoNetwork: URLProtocol {
    nonisolated(unsafe) static var asked: [URL] = []
    override class func canInit(with request: URLRequest) -> Bool {
        if let url = request.url, url.scheme?.hasPrefix("http") == true { asked.append(url); return true }
        return false
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

/// A session and everything around it, all of it stood in for.
@MainActor final class Desk {
    let clipboard = NSPasteboard.withUniqueName()
    let defaults: WatchedDefaults
    let detector: WordDetector
    let call: FakeCall
    let setup: ModelSetup
    private(set) var model: SessionModel!

    /// What is in the model's folder.
    var files = ModelFiles.Presence.complete
    /// What a download answers with, and how many were asked for.
    var downloadError: (any Error)?
    private(set) var downloads = 0
    /// A download that is asked for goes on and on.
    private var stalls = false
    /// The Mac apps that are installed, by bundle ID.
    var installed: [String: URL] = [:]
    private(set) var appsAskedFor: [String] = []
    private(set) var openedApps: [URL] = []
    private(set) var openedPages: [URL] = []
    /// What the clipboard held as something was opened.
    private(set) var heldAtOpening: String?
    var checks: [Check] = []
    /// While true, looking the Mac over hasn't finished.
    var isSlowToCheck = false
    /// While true, macOS's question about a permission hasn't been answered.
    var isWaitingForAnswer = false
    private(set) var permissionsAskedFor = 0
    var now = Date(timeIntervalSince1970: 1_000_000)

    nonisolated static let bob = ["Therapist: Hi Bob, how was the week with Sam?", "Client: Fine. Sam came on Sunday, and Bob's sister too."]
    nonisolated static let names = ["Bob": "FIRST_NAME"]

    init(_ lines: [String] = Desk.bob, finding names: [String: String] = Desk.names, defaults: WatchedDefaults = WatchedDefaults(),
         files: ModelFiles.Presence = .complete, wasInstalled: Bool = true) {
        self.defaults = defaults
        self.files = files
        detector = WordDetector(names)
        call = FakeCall(FakeCall.segments(lines))
        if wasInstalled { defaults.set(true as Any?, forKey: SessionSettings.Key.deidentifyModelInstalled) }
        let box = Box()
        setup = ModelSetup(download: { _ in try await box.download() }, verify: {}, presence: { box.presence() }, ownCopy: true,
                           defaults: defaults, delete: {})
        box.desk = self
        setup.look()
        model = make()
    }

    deinit { clipboard.releaseGlobally() }

    /// Lets the setup's closures reach the desk, which isn't there yet as they are made.
    private final class Box: @unchecked Sendable {
        weak var desk: Desk?
        func presence() -> ModelFiles.Presence { MainActor.assumeIsolated { desk?.files ?? .complete } }
        @MainActor func download() async throws {
            desk?.downloads += 1
            if desk?.stalls == true { try await Task.sleep(nanoseconds: 60_000_000_000) }
            if let error = desk?.downloadError { throw error }
            desk?.files = .complete
            desk?.detector.fail(with: nil)
        }
    }

    /// A session as the app makes one; another one is the app opened again.
    func make() -> SessionModel {
        let detector = detector
        return SessionModel(
            pasteboard: clipboard, makeCapture: { [call] in call }, now: { [weak self] in self?.now ?? Date() },
            settings: SessionSettings(defaults: defaults),
            deidentifying: ModelDeidentifying(detector: detector, setup: setup), setup: setup,
            launcher: Launcher(appURL: { [weak self] in self?.appsAskedFor.append($0); return self?.installed[$0] },
                               openApp: { [weak self] in self?.openedApps.append($0); self?.noteClipboard() },
                               openPage: { [weak self] in self?.openedPages.append($0); self?.noteClipboard() }),
            fixer: Checkup.Fixer(open: { _ in }, askForMicrophone: { [weak self] in await self?.askForPermission() },
                                 askForCallAudio: { [weak self] in await self?.askForPermission() }),
            checks: { [weak self] in await self?.look() ?? [] })
    }

    private func look() async -> [Check] {
        while isSlowToCheck { try? await Task.sleep(nanoseconds: 10_000_000) }
        return checks
    }

    private func askForPermission() async {
        permissionsAskedFor += 1
        while isWaitingForAnswer { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    private func noteClipboard() { heldAtOpening = clipboard.string(forType: .string) }

    /// Starts as a person does: a model that isn't ready is warned about, and
    /// they go on all the same.
    func start() async {
        let screen = await screen()
        await screen.press("Start session")
        await screen.settle(0.1)
        if screen.question != nil { await screen.answer(cancel: false) } else if call.starts == 0 { await screen.press("Start") }
    }

    /// Runs a session of `minutes` through to its transcript, and waits for
    /// de-identifying to have ended one way or the other.
    func session(minutes: Int = 53, file: StaticString = #filePath, line: UInt = #line) async {
        let m = model!
        await start()
        await waitUntil("recording", file: file, line: line) { m.phase == .recording }
        now += Double(minutes * 60)
        m.stop()
        await waitUntil("the transcript", file: file, line: line) { m.phase == .transcript && m.transcript != "" }
        // De-identifying may start a moment after the transcript shows.
        for _ in 0..<20 where m.removal == nil || m.phase != .transcript { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    /// The same for a picture, where not getting there is not a failure.
    func reach() async {
        await start()
        for _ in 0..<50 where model.phase != .recording { try? await Task.sleep(nanoseconds: 20_000_000) }
        now += 3180
        model.stop()
        for _ in 0..<50 where model.phase != .transcript || model.removal == nil && files == .complete { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    func stall() { stalls = true }

    func screen(_ size: NSSize = Screen.smallest) async -> Screen {
        let screen = Screen(ContentView().environmentObject(model).defaultAppStorage(defaults), size: size)
        await screen.settle(0.15)
        return screen
    }

    /// Goes through a session to the Hand off screen.
    func handOff(minutes: Int = 53, file: StaticString = #filePath, line: UInt = #line) async -> Screen {
        await session(minutes: minutes, file: file, line: line)
        let screen = await screen()
        await screen.pressExpected("Hand off", file: file, line: line)
        XCTAssertEqual(model.phase, .handoff, "Hand off goes to the Hand off screen", file: file, line: line)
        return screen
    }

    /// Presses the button that copies, and says yes to the question about
    /// the account if it is asked.
    func copy(on screen: Screen, file: StaticString = #filePath, line: UInt = #line) async {
        await screen.pressExpected("Copy", file: file, line: line)
        await screen.answer(cancel: false)
    }

    var clipboardText: String { clipboard.string(forType: .string) ?? "" }
}

/// Waits, letting everything else run, until `condition` holds.
@MainActor func waitUntil(_ what: String, timeout: TimeInterval = 4, file: StaticString = #filePath, line: UInt = #line,
                          _ condition: () -> Bool) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline { return XCTFail("waited in vain for \(what)", file: file, line: line) }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
}

/// `text` without its spaces and line breaks, for comparing words that may
/// be laid out differently.
func squeezed(_ text: String) -> String { String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }) }

/// A file beside the checks.
func fixture(_ name: String) throws -> String {
    try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/\(name)"), encoding: .utf8)
}

/// A transcript made the only way there is: by de-identifying `lines`.
func deidentified(_ lines: [String], finding names: [String: String] = [:]) async throws -> DeidentifiedTranscript {
    try await Deidentifier(detector: WordDetector(names)).transcript(lines.joined(separator: "\n"))
}
