import AppKit
import SwiftUI
import XCTest
@testable import SoapcapUI

/// The text to hand over can't be selected, so nothing but the view itself
/// takes the keyboard to scroll it.
@MainActor final class ReadingTextTests: XCTestCase {
    func testTheKeyboardScrollsTheTextToHandOver() async throws {
        _ = NSApplication.shared
        let text = (1...300).map { "Line \($0)" }.joined(separator: "\n")
        // Never put on the screen.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: ReadingText(text: text).frame(width: 300, height: 200))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.makeFirstResponder(host)
        try await Task.sleep(nanoseconds: 300_000_000)

        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let scroll = try XCTUnwrap(all(host).compactMap { $0 as? NSScrollView }.first)
        let end = try XCTUnwrap(scroll.documentView).frame.height - scroll.contentView.bounds.height

        /// Presses a key and says where the text then stands.
        func press(_ key: Int, _ code: UInt16) async throws -> CGFloat {
            let characters = String(UnicodeScalar(key)!)
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function], timestamp: 0,
                                                       windowNumber: window.windowNumber, context: nil, characters: characters,
                                                       charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.sendEvent(event)
            try await Task.sleep(nanoseconds: 500_000_000)
            return scroll.contentView.bounds.origin.y
        }

        let line = try await press(NSDownArrowFunctionKey, 125)
        XCTAssertGreaterThan(line, 0, "the down arrow")
        let page = try await press(NSPageDownFunctionKey, 121)
        XCTAssertGreaterThan(page, line + 100, "Page Down")
        let bottom = try await press(NSEndFunctionKey, 119)
        XCTAssertEqual(bottom, end, accuracy: 2, "End")
        let stays = try await press(NSDownArrowFunctionKey, 125)
        XCTAssertEqual(stays, end, accuracy: 2, "no further than the end")
        let top = try await press(NSHomeFunctionKey, 115)
        XCTAssertEqual(top, 0, accuracy: 2, "Home")
    }
}
