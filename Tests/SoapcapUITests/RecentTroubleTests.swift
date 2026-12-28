import AppKit
import CryptoKit
import SoapcapCore
import SoapcapDeidentify
import SwiftUI
import XCTest
@testable import SoapcapUI

/// What the screens say and do when a transcript can't be saved or a limit
/// takes one, with the transcripts in a folder of their own and a key that
/// can be refused or held back.
@MainActor final class RecentTroubleTests: XCTestCase {
    private var folder: URL!
    private let keys = Keys()
    private let pasteboard = NSPasteboard.withUniqueName()
    private let defaults = MemoryDefaults()
    /// A Tuesday afternoon.
    private var now = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 12, hour: 13, minute: 55))!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defaults.set(AppVersion.current.marketing, forKey: SessionSettings.Key.betaNoticeSeen)
    }

    override func tearDown() async throws {
        keys.letGo()
        allow(0o700)
        try? FileManager.default.removeItem(at: folder)
        pasteboard.releaseGlobally()
    }

    private func model(_ deidentifying: Deidentifying? = nil) -> SessionModel {
        SessionModel(pasteboard: pasteboard, makeCapture: { FakeCapture(hello) }, now: { [unowned self] in now },
                     settings: SessionSettings(defaults: defaults), deidentifying: deidentifying ?? FakeDeidentifier(),
                     setup: ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {}),
                     launcher: Launcher(appURL: { _ in nil }, openApp: { _ in }, openPage: { _ in }),
                     files: SealedFiles(folder: folder, keys: keys), lookEvery: 3600, checks: { [] })
    }

    /// What the folder of the transcripts lets be done in it.
    private func allow(_ permissions: Int) {
        try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: folder.path)
    }

    private func session(hoursAgo: Double, tags: [String] = []) async throws -> KeptSession {
        let stopped = now - hoursAgo * 3600
        var session = KeptSession(details: .init(began: stopped - 3000, stopped: stopped, seconds: 3000, tags: tags))
        session.transcript = try await Deidentifier(detector: ScriptedDetector()).transcript("Client: It went well.")
        return session
    }

    /// One that is kept, on the disk.
    @discardableResult private func keep(_ m: SessionModel, hoursAgo: Double, tags: [String] = []) async throws -> UUID {
        let session = try await session(hoursAgo: hoursAgo, tags: tags)
        m.recent.add(session)
        await waitFor("it to be saved") { m.recent[session.id]?.isStored == true }
        // The file's date is the Mac's, which is not the day these are set on.
        // With its key gone it is all there is to tell a file's age by.
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: folder.appending(path: "\(session.id.uuidString).sealed").path)
        return session.id
    }

    private func window(_ m: SessionModel, at path: String = "/Applications/Soapcap Relay.app") async -> OffScreen {
        let screen = OffScreen(ContentView(path: path).environmentObject(m).defaultAppStorage(defaults), size: NSSize(width: 640, height: 600))
        await screen.settle(0.3)
        return screen
    }

    private func said(_ screen: OffScreen) -> String {
        screen.words.joined(separator: "\n").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    private func entry(_ m: SessionModel, _ id: UUID) throws -> RecentEntry { m.entry(try XCTUnwrap(m.recent[id])) }

    private let notSaved = "Not saved: gone when you quit Relay."
    private let latestNotSaved = "Latest changes not saved: lost when you quit Relay."

    // MARK: saying what isn't saved

    func testARowAndATranscriptThatAreNotSavedSaySo() async throws {
        let m = model()
        let saved = try await keep(m, hoursAgo: 4)
        allow(0o500)
        let session = try await session(hoursAgo: 1)
        m.recent.add(session)

        XCTAssertEqual(try entry(m, session.id).detail, notSaved)
        XCTAssertTrue(try entry(m, session.id).isUrgent)
        XCTAssertEqual(try entry(m, saved).detail, "Will be deleted Tue, Jan 19")
        let screen = await window(m)
        m.showRecent()
        await screen.settle(0.3)
        XCTAssertTrue(said(screen).contains(notSaved), said(screen))
        XCTAssertTrue(said(screen).contains("To hand off, not saved"), said(screen))
        m.open(session.id)
        await screen.settle(0.3)
        XCTAssertTrue(said(screen).contains(notSaved), "the open transcript doesn't say it: \(said(screen))")
        XCTAssertFalse(said(screen).contains("Will be deleted"), said(screen))
    }

    func testAChangeThatIsNotSavedSaysThatAndNotThatAllIsLost() async throws {
        let m = model()
        let id = try await keep(m, hoursAgo: 1)
        allow(0o500)
        m.recent.addTag("Intake", to: id)

        XCTAssertEqual(try entry(m, id).detail, latestNotSaved)
        let screen = await window(m)
        m.open(id)
        await screen.settle(0.3)
        XCTAssertTrue(said(screen).contains(latestNotSaved), said(screen))
    }

    /// Installing begins with quitting, which would lose what isn't saved.
    func testTheLineAboutInstallingWaitsForWhatIsNotSaved() async throws {
        let m = model()
        let id = try await keep(m, hoursAgo: 1)
        let screen = await window(m, at: NSHomeDirectory() + "/Downloads/Soapcap Relay.app")
        XCTAssertTrue(said(screen).contains("Not installed yet. Quit"), said(screen))
        allow(0o500)
        m.recent.addTag("Intake", to: id)
        await screen.settle(0.3)
        XCTAssertFalse(said(screen).contains("Not installed yet. Quit"), said(screen))
        allow(0o700)
        m.recent.sweep()
        await screen.settle(0.3)
        XCTAssertTrue(said(screen).contains("Not installed yet. Quit"), said(screen))
    }

    /// With the key refused already, neither the row nor the strip may sound
    /// as if the session just stopped were about to be safe.
    func testNothingPromisesToSaveWhatCannotBeWhileNamesAreRemoved() async throws {
        keys.isRefused = true
        let deidentifier = FakeDeidentifier()
        let m = model(deidentifier)
        m.recent.add(try await session(hoursAgo: 4))
        await waitFor("the refusal to be known") { m.recent.notices.map(\.kind) == [.refused] }

        deidentifier.holds = true
        m.start()
        await waitFor("recording") { m.phase == .recording }
        m.stop()
        await waitFor("names being removed") { m.phase == .transcript && m.isRemovingNames }
        let screen = await window(m)
        XCTAssertTrue(said(screen).contains("It isn’t saved: it’s gone when you quit Relay."), said(screen))
        XCTAssertTrue(said(screen).contains(notSaved), said(screen))
        XCTAssertFalse(said(screen).contains("It’s in Recent."), said(screen))
        m.showRecent()
        await screen.settle(0.3)
        XCTAssertFalse(said(screen).contains("Saved in a few seconds."), said(screen))
        deidentifier.release()
    }

    /// While the keychain is still answering, nothing is known to be wrong.
    func testASaveStillInHandIsNeitherPromisedNorCalledLost() async throws {
        keys.hold()
        let m = model()
        let session = try await session(hoursAgo: 1)
        m.recent.add(session)

        XCTAssertEqual(try entry(m, session.id).detail, "Not saved yet")
        XCTAssertFalse(try entry(m, session.id).isUrgent)
        keys.letGo()
        await waitFor("it to be saved") { m.recent.unsaved.isEmpty }
        XCTAssertEqual(try entry(m, session.id).detail, "Will be deleted Tue, Jan 19")
    }

    /// "Try again" with a key still to be made: the warning stands until the
    /// transcript is on the disk.
    func testAWarningGoesWhenTheSaveHasSucceeded() async throws {
        let first = model()
        try await keep(first, hoursAgo: 4)
        try keys.deleteKey()
        let m = model()
        await m.recent.load()
        m.recent.add(try await session(hoursAgo: 1))
        allow(0o500)
        await m.recent.fix(.keyGone)
        XCTAssertEqual(m.recent.notices.map(\.kind), [.keyGone, .notWritten])

        allow(0o700)
        keys.hold()
        await m.recent.fix(.notWritten)
        await waitFor("the new key to be asked for") { keys.makes == 2 }
        XCTAssertEqual(m.recent.unsaved.count, 1)
        XCTAssertEqual(m.recent.notices.map(\.kind), [.notWritten], "the warning went before the save")
        m.recent.sweep()
        XCTAssertEqual(m.recent.notices.map(\.kind), [.notWritten])
        keys.letGo()
        await waitFor("it to be saved") { m.recent.unsaved.isEmpty }
        XCTAssertEqual(m.recent.notices, [])
    }

    func testRemovingWhatCannotBeOpenedKeepsItsWarningUntilTheSave() async throws {
        let first = model()
        try await keep(first, hoursAgo: 4)
        try keys.deleteKey()
        let m = model()
        await m.recent.load()
        m.recent.add(try await session(hoursAgo: 1))

        keys.hold()
        let fixing = Task { await m.recent.fix(.keyGone) }
        await waitFor("the new key to be asked for") { keys.makes == 2 }
        m.recent.sweep()
        XCTAssertEqual(m.recent.notices.map(\.kind), [.keyGone], "the warning went before the save")
        keys.letGo()
        await fixing.value
        XCTAssertEqual(m.recent.unsaved.count, 0)
        XCTAssertEqual(m.recent.notices, [])
    }

    /// Only a file from a newer Relay: nothing is listed, and it isn't true
    /// that there is nothing.
    func testAListWithOnlyWhatCannotBeOpenedDoesNotSayThereIsNothing() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("Soapcap Relay transcript 2\nfuture".utf8).write(to: folder.appending(path: "\(UUID().uuidString).sealed"))
        let m = model()
        await m.recent.load()
        XCTAssertEqual(m.recent.notices.map(\.kind), [.newer])
        let screen = await window(m)
        m.showRecent()
        await screen.settle(0.3)

        XCTAssertTrue(said(screen).contains("made by a newer Soapcap Relay"), said(screen))
        XCTAssertFalse(said(screen).contains("No recent transcripts"), said(screen))
        XCTAssertFalse(said(screen).contains("0 transcripts"), said(screen))
    }

    // MARK: going

    func testOnlyTheOpenOneSaysItGoesWhenYouLeaveIt() async throws {
        let m = model()
        let id = try await keep(m, hoursAgo: 7 * 24 - 0.001)
        now += 20
        XCTAssertEqual(try entry(m, id).detail, "Will be deleted in a moment")
        now -= 20
        m.open(id)
        now += 20
        XCTAssertEqual(try entry(m, id).detail, "Will be deleted when you leave it")
    }

    /// A tag goes with the last transcript that has it, also while a field
    /// offers it. What was typed stays.
    func testATagWhoseLastTranscriptIsDeletedStopsBeingOffered() async throws {
        let m = model()
        let open = try await keep(m, hoursAgo: 1)
        try await keep(m, hoursAgo: 7 * 24 - 0.01, tags: ["OnlyOnOld"])
        let screen = await window(m)
        m.showRecent()
        await screen.settle(0.3)
        await screen.press("Add a tag to Today 12:05 PM")
        await screen.settle(0.3)
        await screen.type("only")
        XCTAssertEqual(screen.tagField?.stringValue, "OnlyOnOld")

        now += 60
        m.recent.sweep()
        await screen.settle(0.3)

        XCTAssertEqual(screen.tagField?.stringValue, "only")
        XCTAssertFalse(said(screen).contains("OnlyOnOld"), said(screen))
        await screen.key("\r", code: 36)
        XCTAssertEqual(m.recent[open]?.details.tags, ["only"])
    }

    func testDeleteAllAsksFirstAndDeletesWhatItSays() async throws {
        let m = model()
        try await keep(m, hoursAgo: 1)
        try await keep(m, hoursAgo: 4)
        let screen = await window(m)
        m.showRecent()
        await screen.settle(0.3)
        await screen.press("Delete all…")

        XCTAssertNotNil(screen.window.question, "it didn't ask")
        XCTAssertEqual(m.recent.sessions.count, 2)
        await screen.answer("Delete all 2")
        XCTAssertEqual(m.recent.sessions.count, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testOneTranscriptHandedOffIsNotCalledAll() {
        let one = KeptSession.Details(began: now - 60, stopped: now, seconds: 60, handedOff: now)
        XCTAssertEqual(RecentScreen.lostWithAll([one]), "It has been handed off. It can’t be got back.")
        XCTAssertEqual(RecentScreen.lostWithAll([one, one]), "All have been handed off. They can’t be got back.")
    }

    func testTurningOnAutoDeleteAsksBeforeDeletingAnything() async throws {
        let m = model()
        let open = try await keep(m, hoursAgo: 50)
        let due = try await keep(m, hoursAgo: 49)
        now -= 25 * 3600
        m.recent.wasHandedOff(open)
        m.recent.wasHandedOff(due)
        now += 25 * 3600
        m.open(open)
        let settings = OffScreen(SettingsView(session: m).defaultAppStorage(defaults), size: NSSize(width: 440, height: 640))
        await settings.settle(0.3)
        await settings.toggle("Delete transcripts one day after hand-off")

        XCTAssertNotNil(settings.window.question, "it didn't ask")
        XCTAssertFalse(m.settings.deletesHandedOff)
        XCTAssertNotNil(m.recent[due])
        await settings.answer("Delete and turn on")
        XCTAssertTrue(m.settings.deletesHandedOff)
        XCTAssertNil(m.recent[due])
        XCTAssertNotNil(m.recent[open], "the open one went")
    }

    func testTheTagFieldSaysNoClientNames() async throws {
        let m = model()
        try await keep(m, hoursAgo: 1)
        try await keep(m, hoursAgo: 4, tags: ["Anxiety"])
        let screen = await window(m)
        m.showRecent()
        await screen.settle(0.3)
        await screen.press("Add a tag to Today 12:05 PM")
        await screen.settle(0.3)
        XCTAssertEqual(screen.tagField?.placeholderAttributedString?.string, "No client names")

        await screen.type("an")
        XCTAssertTrue(screen.words.contains("No client names"), "not under the tags offered: \(screen.words)")
        await screen.type("zz")
        XCTAssertTrue(screen.words.contains("No client names"), "not with nothing to offer: \(screen.words)")
    }

    func testThePillIsClosedWhileASessionIsRecorded() async throws {
        let m = model()
        try await keep(m, hoursAgo: 1)
        m.start()
        await waitFor("recording") { m.phase == .recording }
        let pill = OffScreen(RecentButton(m: m), size: NSSize(width: 200, height: 40))
        await pill.settle()

        let name = "Recent transcripts, 1 to hand off"
        XCTAssertEqual(pill.isEnabled(name), false)
        XCTAssertEqual(pill.hint(name), "Opens after you stop recording")
        await pill.press(name)
        XCTAssertEqual(m.phase, .recording)
        m.stop()
        await waitFor("stopped") { m.phase == .transcript }
        await pill.settle()
        XCTAssertEqual(pill.isEnabled("Recent transcripts, 2 to hand off"), true)
    }

    // MARK: the saved file

    /// An afternoon in the US is the next day in UTC.
    func testTheSavedFileIsNamedForTheDayWhereTheMacIs() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Denver"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let afternoon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 12, hour: 17)))
        XCTAssertEqual(HandoffScreen.fileName(for: afternoon, in: zone), "Session 2027-01-12.txt")
    }
}

/// A key store that can refuse, and can keep whoever asks it waiting.
private final class Keys: KeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private let held = DispatchSemaphore(value: 0)
    private var holds = false, waiting = 0
    private var kept: SymmetricKey?
    private var made = 0
    var isRefused = false

    /// How often a key was to be made.
    var makes: Int { lock.withLock { made } }

    func hold() { lock.withLock { holds = true } }

    func letGo() {
        lock.withLock {
            holds = false
            for _ in 0..<waiting { held.signal() }
            waiting = 0
        }
    }

    func key() throws -> SymmetricKey? {
        if isRefused { throw KeyStoreError.refused("Keychain locked.") }
        return lock.withLock { kept }
    }

    func makeKey() throws -> SymmetricKey {
        let wait = lock.withLock {
            made += 1
            if holds { waiting += 1 }
            return holds
        }
        if wait { held.wait() }
        return lock.withLock {
            let new = SymmetricKey(size: .bits256)
            kept = new
            return new
        }
    }

    func deleteKey() throws { lock.withLock { kept = nil } }
}
