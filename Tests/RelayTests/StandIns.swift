import CryptoKit
import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
import SoapcapNote
import XCTest
@testable import SoapcapUI

// Everything a check would otherwise reach outside itself for: a call, the
// de-identification model, settings, the clipboard, the keychain, the folder
// transcripts are kept in, the time and other apps.

/// A call in which `segments` were said. One stands in for every session of
/// a desk's, so it sees when two of them listen at once.
final class FakeCall: Capturing {
    private(set) var live = AsyncStream<LiveLine> { $0.finish() }
    private var lines: AsyncStream<LiveLine>.Continuation?
    var segments: [Segment]
    private(set) var starts = 0
    private(set) var stops = 0
    /// Whether one session began to listen before the last had finished.
    private(set) var overlapped = false
    private var isListening = false
    /// While true, what was heard is still being worked out.
    var isSlowToStop = false

    init(_ segments: [Segment]) { self.segments = segments }

    func start(micLabel: String, systemLabel: String, locale: Locale, echoCancellation: Bool) async throws {
        starts += 1
        if isListening { overlapped = true }
        isListening = true
        (live, lines) = AsyncStream.makeStream(of: LiveLine.self)
    }
    func hear(_ line: LiveLine) { lines?.yield(line) }
    func pause() {}
    func resume() {}
    func stop() async -> [Segment] {
        stops += 1
        while isSlowToStop { try? await Task.sleep(nanoseconds: 10_000_000) }
        lines?.finish()
        isListening = false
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
    private var held = false
    private var reading = 0, most = 0

    init(_ words: [String: String] = [:]) { self.words = words }

    /// Everything it was given to read.
    var texts: [String] { lock.withLock { read } }
    func fail(with error: (any Error)?) { lock.withLock { self.error = error } }
    /// While held, whatever it is given to read waits.
    func hold(_ on: Bool) { lock.withLock { held = on } }
    /// The most texts it was ever reading at once.
    var atOnce: Int { lock.withLock { most } }

    func spans(in text: String) async throws -> [Span] {
        lock.withLock { read.append(text); reading += 1; most = max(most, reading) }
        defer { lock.withLock { reading -= 1 } }
        while lock.withLock({ held }) { try? await Task.sleep(nanoseconds: 5_000_000) }
        let (words, error) = lock.withLock { (self.words, self.error) }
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

/// A keychain in memory.
final class FakeKeys: KeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var held: SymmetricKey?
    private var trouble: KeyStoreError?
    private var asked = 0, makings = 0, isAsking = false, isMaking = false, begun = 0

    func key() throws -> SymmetricKey? {
        lock.withLock { asked += 1 }
        // As while macOS has its question on the screen.
        while lock.withLock({ isAsking }) { Thread.sleep(forTimeInterval: 0.005) }
        return try lock.withLock {
            if let trouble { throw trouble }
            return held
        }
    }
    func makeKey() throws -> SymmetricKey {
        lock.withLock { begun += 1 }
        while lock.withLock({ isMaking }) { Thread.sleep(forTimeInterval: 0.005) }
        return try lock.withLock {
            if case .refused = trouble { throw trouble! }
            let fresh = SymmetricKey(size: .bits256)
            (held, trouble, makings) = (fresh, nil, makings + 1)
            return fresh
        }
    }
    func deleteKey() throws { lock.withLock { held = nil } }

    /// While held, a question about the key gets no answer.
    func hold(_ hold: Bool) { lock.withLock { isAsking = hold } }
    /// While held, a key that is being made isn't there yet.
    func holdMaking(_ hold: Bool) { lock.withLock { isMaking = hold } }
    /// How many it was told to make, done or not.
    var begunMaking: Int { lock.withLock { begun } }

    /// Puts a key there that was made some other time.
    func put(_ key: SymmetricKey) { lock.withLock { held = key } }

    /// The key as it stands, whatever the keychain would say.
    var current: SymmetricKey? { lock.withLock { held } }
    /// How often it was asked for the key, and how many it made.
    var looks: Int { lock.withLock { asked } }
    var made: Int { lock.withLock { makings } }
    func fail(with trouble: KeyStoreError?) { lock.withLock { self.trouble = trouble } }
}

/// Where a desk keeps its transcripts: a folder of its own, gone with it,
/// and the key to them. Two desks with one of these are two copies of Relay,
/// or one that was opened again.
final class Drawer {
    let folder = FileManager.default.temporaryDirectory.appending(path: "relay-kept-\(UUID().uuidString)/recent")
    let keys = FakeKeys()

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    var files: [URL] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path } }

    /// What a file holds, opened by the format the spec gives: a line that
    /// names it, then AES-GCM over the rest, bound to that line and the name.
    func contents(of file: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: file), key = try XCTUnwrap(keys.current, "there is no key")
        let line = Data("Soapcap Relay transcript 1\n".utf8)
        XCTAssertTrue(data.starts(with: line), "it doesn't say what it is")
        let name = file.deletingPathExtension().lastPathComponent
        let opened = try AES.GCM.open(AES.GCM.SealedBox(combined: data.dropFirst(line.count)), using: key, authenticating: line + Data(name.utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: opened) as? [String: Any])
    }

    func date(_ file: URL, _ date: Date) throws { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path) }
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
    /// The keychain and the folder for kept transcripts.
    let drawer: Drawer
    /// How often a running app looks for what is due.
    var lookEvery: TimeInterval = 60
    /// Makes the model, where a check has to see it come and go.
    private let makeDetector: (() -> any PIIDetector)?
    private var recent: RecentSessions { model.recent }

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
         files: ModelFiles.Presence = .complete, wasInstalled: Bool = true, drawer: Drawer = Drawer(), now: Date? = nil,
         detector makeDetector: (() -> any PIIDetector)? = nil) {
        self.defaults = defaults
        self.drawer = drawer
        self.makeDetector = makeDetector
        if let now { self.now = now }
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
        let detector = detector, makeDetector = makeDetector ?? { detector }
        return SessionModel(
            pasteboard: clipboard, makeCapture: { [call] in call }, now: { [weak self] in self?.now ?? Date() },
            settings: SessionSettings(defaults: defaults),
            deidentifying: ModelDeidentifying(detector: makeDetector(), setup: setup), setup: setup,
            launcher: Launcher(appURL: { [weak self] in self?.appsAskedFor.append($0); return self?.installed[$0] },
                               openApp: { [weak self] in self?.openedApps.append($0); self?.noteClipboard() },
                               openPage: { [weak self] in self?.openedPages.append($0); self?.noteClipboard() }),
            fixer: Checkup.Fixer(open: { _ in }, askForMicrophone: { [weak self] in await self?.askForPermission() },
                                 askForCallAudio: { [weak self] in await self?.askForPermission() }),
            files: SealedFiles(folder: drawer.folder, keys: drawer.keys), lookEvery: lookEvery,
            checks: { [weak self] in await self?.look() ?? [] })
    }

    /// Quits, and opens the app again.
    func reopen() async {
        model.endEverything()
        model = make()
        await model.recent.load()
    }

    /// Hears one session after another, each a minute long and `apart` from
    /// the last, and waits until every one is kept. The first is the oldest.
    func sessions(_ count: Int, apart: TimeInterval = 3600, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<count {
            await another(file: file, line: line)
            now += apart
        }
        await isKept(file: file, line: line)
    }

    /// One more session, started from wherever the app is, up to its transcript.
    func another(_ lines: [String]? = nil, seconds: Double = 60, file: StaticString = #filePath, line: UInt = #line) async {
        if let lines { call.segments = FakeCall.segments(lines) }
        let m = model!, begun = call.starts
        m.start()
        await waitUntil("recording", file: file, line: line) { m.phase == .recording && self.call.starts == begun + 1 }
        now += seconds
        m.stop()
        await waitUntil("the transcript", file: file, line: line) { m.phase == .transcript }
    }

    /// Waits until every session's names are out and it is on the disk.
    func isKept(file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil("every session to be kept", file: file, line: line) { !recent.sessions.isEmpty && recent.sessions.allSatisfy(\.isStored) }
    }

    /// Quits as macOS has it: the delegate is asked, and told when the app
    /// goes.
    func quit(saying yes: Bool) async -> (asked: Int, left: Bool) {
        let watch = QuitWatch(yes: yes)
        AppDelegate.session = model
        defer { AppDelegate.session = nil; watch.stop() }
        let delegate = AppDelegate()
        let answer = delegate.applicationShouldTerminate(NSApplication.shared)
        if answer == .terminateLater { await waitUntil("an answer to macOS, which is waiting to quit") { watch.replies.count == 1 } }
        // Anything set going though the app stays shows a moment later.
        try? await Task.sleep(nanoseconds: 50_000_000)
        let left = answer == .terminateNow || watch.replies == [true]
        if left { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        return (watch.questions.count, left)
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
