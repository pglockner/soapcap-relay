import AppKit
import SoapcapCore
import XCTest
@testable import SoapcapUI

/// Uninstalling with a session open that hasn't been handed off or saved.
/// Only the question is run: nothing is removed, and no alert is shown.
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

    private func sessionWithATranscript() -> SessionModel {
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        let m = SessionModel(pasteboard: pasteboard, makeCapture: { FakeCapture() }, settings: SessionSettings(defaults: MemoryDefaults()),
                             deidentifying: FakeDeidentifier(), setup: setup, checks: { [] })
        m.heard = "Therapist: hi"
        m.phase = .transcript
        return m
    }

    private var uninstaller: Uninstaller {
        let nowhere = FileManager.default.temporaryDirectory.appending(path: "uninstall-ask-\(UUID().uuidString)")
        return Uninstaller(bundleID: "test.soapcap-relay", library: nowhere, app: nowhere, systemCache: nil,
                           dropSettings: { _ in }, resetPermissions: { _ in })
    }

    func testItSaysTheOpenSessionWillBeLostAndCancelKeepsIt() {
        let m = sessionWithATranscript()
        XCTAssertFalse(UninstallButton.confirm(uninstaller, leaving: m))
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].contains("will be lost"), asked[0])
        XCTAssertEqual(m.transcript, "Therapist: hi")
    }

    func testAfterAYesQuittingAsksNothingMore() {
        let m = sessionWithATranscript()
        answer = .alertSecondButtonReturn
        XCTAssertTrue(UninstallButton.confirm(uninstaller, leaving: m))
        AppDelegate.session = m
        XCTAssertEqual(AppDelegate().applicationShouldTerminate(.shared), .terminateNow)
        XCTAssertEqual(asked.count, 1)
    }

    func testWithNothingToLoseItSaysNothingOfASession() {
        let m = sessionWithATranscript()
        m.newSession()
        _ = UninstallButton.confirm(uninstaller, leaving: m)
        XCTAssertFalse(asked[0].contains("session"), asked[0])
    }
}
