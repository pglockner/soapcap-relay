import AppKit
import SoapcapCore
import SoapcapDeidentify
import XCTest
@testable import SoapcapUI

/// The questions before uninstalling and quitting. Only they are run: nothing
/// is removed, nothing quits, and no alert is shown.
@MainActor final class UninstallAskTests: XCTestCase {
    private var asked: [String] = []
    private var answer = NSApplication.ModalResponse.alertFirstButtonReturn
    private var putBack: (() -> Void)?
    private let pasteboard = NSPasteboard.withUniqueName()

    override func setUp() async throws {
        asked = []
        let method = try XCTUnwrap(class_getInstanceMethod(NSAlert.self, #selector(NSAlert.runModal)))
        let run: @convention(block) (NSAlert) -> Int = { alert in
            MainActor.assumeIsolated {
                self.asked.append(alert.messageText + " " + alert.informativeText)
                return self.answer.rawValue
            }
        }
        let real = method_setImplementation(method, imp_implementationWithBlock(run))
        putBack = { method_setImplementation(method, real) }
    }

    override func tearDown() async throws {
        putBack?()
        AppDelegate.session = nil
        pasteboard.releaseGlobally()
    }

    private func session(transcripts: Int) async throws -> SessionModel {
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        let m = SessionModel(pasteboard: pasteboard, makeCapture: { FakeCapture() }, settings: SessionSettings(defaults: MemoryDefaults()),
                             deidentifying: FakeDeidentifier(), setup: setup, checks: { [] })
        for _ in 0..<transcripts { m.show(try await Deidentifier(detector: ScriptedDetector()).transcript("Therapist: hi")) }
        return m
    }

    private var uninstaller: Uninstaller {
        let nowhere = FileManager.default.temporaryDirectory.appending(path: "uninstall-ask-\(UUID().uuidString)")
        return Uninstaller(bundleID: "test.soapcap-relay", library: nowhere, app: nowhere, systemCache: nil,
                           deleteKey: {}, dropSettings: { _ in }, resetPermissions: { _ in })
    }

    func testItSaysTheOpenSessionWillBeLostAndCancelKeepsIt() async throws {
        let m = try await session(transcripts: 1)
        XCTAssertFalse(UninstallButton.confirm(uninstaller, leaving: m))
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].contains("1 transcript hasn’t been handed off, and will be lost"), asked[0])
        XCTAssertEqual(m.transcript, "Therapist: hi")
    }

    func testAfterAYesQuittingAsksNothingMore() async throws {
        let m = try await session(transcripts: 1)
        answer = .alertSecondButtonReturn
        XCTAssertTrue(UninstallButton.confirm(uninstaller, leaving: m))
        AppDelegate.session = m
        XCTAssertEqual(AppDelegate().applicationShouldTerminate(.shared), .terminateNow)
        XCTAssertEqual(asked.count, 1)
    }

    /// One handed off is no loss, and neither is one that is only being left.
    func testWithNothingToLoseItSaysNothingOfASession() async throws {
        let m = try await session(transcripts: 3)
        m.service = .copyOnly
        m.go(to: .handoff)
        m.handOff()
        _ = UninstallButton.confirm(uninstaller, leaving: m)
        XCTAssertTrue(asked[0].contains("2 transcripts haven’t"), asked[0])
        for left in m.recent.sessions { m.delete(left.id) }
        _ = UninstallButton.confirm(uninstaller, leaving: m)
        XCTAssertFalse(asked[1].contains("lost"), asked[1])
    }

    func testQuittingNamesWhatWouldBeLost() async throws {
        for (count, words) in [(1, "lose 1 transcript?"), (2, "lose 2 transcripts?")] {
            AppDelegate.session = try await session(transcripts: count)
            XCTAssertEqual(AppDelegate().applicationShouldTerminate(.shared), .terminateCancel)
            XCTAssertTrue(asked.last?.contains(words) == true, asked.last ?? "")
        }
        let m = try await session(transcripts: 0)
        AppDelegate.session = m
        m.start()
        await waitFor("recording") { m.phase == .recording }
        XCTAssertEqual(AppDelegate().applicationShouldTerminate(.shared), .terminateCancel)
        XCTAssertTrue(asked.last?.contains("lose this recording?") == true, asked.last ?? "")
    }
}
