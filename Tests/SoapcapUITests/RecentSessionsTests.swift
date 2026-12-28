import CryptoKit
import SoapcapCore
import SoapcapDeidentify
import XCTest
@testable import SoapcapUI

/// What the look taken every minute makes of a folder in trouble. The rest of
/// what `RecentSessions` does is checked in `Tests/RelayTests`.
@MainActor final class RecentSessionsTests: XCTestCase {
    private var folder: URL!
    private var time = Date()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }

    private func recent(_ keys: Keys) -> RecentSessions {
        RecentSessions(files: SealedFiles(folder: folder, keys: keys), deidentifying: FakeDeidentifier(),
                       settings: SessionSettings(defaults: MemoryDefaults()),
                       now: { [unowned self] in time }, lookEvery: 3600)
    }

    private func session() async throws -> KeptSession {
        let transcript = try await Deidentifier(detector: ScriptedDetector()).transcript("Client: It went well.")
        return KeptSession(details: .init(began: time, stopped: time, seconds: 60), transcript: transcript)
    }

    /// Only a file that is really gone was deleted by another copy of Relay.
    func testAFolderThatCannotBeReadLosesNothing() async throws {
        let recent = recent(Keys())
        recent.add(try await session())
        await waitFor("it to be kept") { recent.unsaved.isEmpty }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        recent.sweep()
        XCTAssertEqual(recent.sessions.count, 1, "it is still there, behind a folder that can't be read")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try FileManager.default.removeItem(at: folder)
        recent.sweep()
        XCTAssertEqual(recent.sessions.count, 0, "deleted by another copy")
    }

    /// Files whose key is gone go after seven days, and then nothing is said
    /// of them, and a new session can be kept again.
    func testAKeyThatIsGoneIsForgottenWithItsLastFile() async throws {
        let before = recent(Keys())
        before.add(try await session())
        await waitFor("it to be kept") { before.unsaved.isEmpty }
        let after = recent(Keys())
        await after.load()
        XCTAssertEqual(after.notices.map(\.kind), [.keyGone])
        time = Date() + RecentSessions.longest + 60        // the files' own dates are the Mac's
        after.sweep()
        await waitFor("the warning to go", timeout: 2) { after.notices.isEmpty }
        after.add(try await session())
        await waitFor("the new one to be kept", timeout: 2) { after.unsaved.isEmpty }
    }

    /// The reasons a check can't bring about, and none where there is no
    /// plain one, instead of macOS's sentence with the file's name.
    func testWhySavingFailedIsPlainOrLeftOut() {
        func reason(_ code: CocoaError.Code) -> String {
            RecentSessions.reason(CocoaError(code, userInfo: [NSLocalizedDescriptionKey: "“D1857ED2.sealed” couldn’t be saved."]))
        }
        XCTAssertEqual(reason(.fileWriteOutOfSpace), " The disk is full.")
        XCTAssertEqual(reason(.fileWriteVolumeReadOnly), " The disk can only be read.")
        XCTAssertEqual(reason(.fileWriteUnknown), "")
    }
}

private final class Keys: KeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: SymmetricKey?
    func key() throws -> SymmetricKey? { lock.withLock { kept } }
    func makeKey() throws -> SymmetricKey { lock.withLock { let new = SymmetricKey(size: .bits256); kept = new; return new } }
    func deleteKey() throws { lock.withLock { kept = nil } }
}
