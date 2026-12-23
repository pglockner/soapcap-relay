import AppKit
import SoapcapCore
import SoapcapDeidentify
import SwiftUI
import XCTest
@testable import SoapcapUI

/// The search field's keys, and leaving it for a word, on the real transcript
/// screen in a window that is never shown.
@MainActor final class SearchFieldTests: XCTestCase {
    private var m: SessionModel!
    private var window: NSWindow!
    private let pasteboard = NSPasteboard.withUniqueName()

    override func tearDown() async throws { pasteboard.releaseGlobally() }

    override func setUp() async throws {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        m = SessionModel(pasteboard: pasteboard, makeCapture: { FakeCapture() }, settings: SessionSettings(defaults: MemoryDefaults()),
                         deidentifying: FakeDeidentifier(), setup: setup, checks: { [] })
        m.heard = "Client: Castlebridge Analytics, then Castlebridge."
        m.phase = .transcript
        m.deidentify()
        await waitFor("de-identifying") { m.removal != nil }
        window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 600, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TranscriptScreen().environmentObject(m))
        await settle()
    }

    private func settle() async {
        try? await Task.sleep(nanoseconds: 200_000_000)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func key(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async throws -> Bool {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                                   windowNumber: window.windowNumber, context: nil, characters: characters,
                                                   charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        let taken = window.performKeyEquivalent(with: event)
        if !taken { window.sendEvent(event) }
        await settle()
        return taken
    }

    /// Puts the cursor in the search field and types, as a person would.
    private func search(_ text: String) async throws {
        _ = try await key("f", 3, .command)
        let field = try XCTUnwrap(window.firstResponder as? NSTextView, "⌘F didn't reach the search field")
        field.insertText(text, replacementRange: field.selectedRange())
        await settle()
        XCTAssertEqual(m.removal?.typed, text)
    }

    func testReturnInTheFieldGoesOnAndNeverRemoves() async throws {
        try await search("Castlebridge")
        XCTAssertEqual(m.removal?.asked?.current, 0)
        _ = try await key("\r", 36)
        XCTAssertEqual(m.removal?.asked?.current, 1)
        XCTAssertEqual(m.removal?.removedCount, 0)
    }

    func testEscapeInTheFieldCancels() async throws {
        try await search("Castlebridge")
        _ = try await key("\u{1b}", 53)
        XCTAssertNil(m.removal?.asked)
        XCTAssertEqual(m.removal?.typed, "")
    }

    func testAWordPickedWhileInTheFieldStaysPicked() async throws {
        try await search("Castlebridge")
        // What a click on a word does: the pick, and the cursor out of the field.
        m.removal?.click(.init(turn: 0, piece: 0))
        window.makeFirstResponder(nil)
        await settle()
        XCTAssertNotNil(m.removal?.picked)
        XCTAssertEqual(m.removal?.typed, "")
    }
}
