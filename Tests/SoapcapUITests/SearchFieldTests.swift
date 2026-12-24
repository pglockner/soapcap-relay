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

    /// The screen while the session is at its transcript, as the window has it.
    private struct Window: View {
        @EnvironmentObject var m: SessionModel
        var body: some View {
            if m.phase == .transcript { TranscriptScreen() } else { Color.clear }
        }
    }

    override func setUp() async throws {
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.prohibited)
        // SwiftUI names its buttons only while something like VoiceOver is there.
        typealias Setter = @convention(c) (AnyObject, Selector, Any, String) -> Void
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if let method = app.method(for: selector) {
            unsafeBitCast(method, to: Setter.self)(app, selector, NSNumber(value: true), "AXEnhancedUserInterface")
        }
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        m = SessionModel(pasteboard: pasteboard, makeCapture: { FakeCapture() }, settings: SessionSettings(defaults: MemoryDefaults()),
                         deidentifying: FakeDeidentifier(), setup: setup, checks: { [] })
        m.heard = "Client: Castlebridge Analytics, then Castlebridge."
        m.phase = .transcript
        m.deidentify()
        await waitFor("de-identifying") { m.removal != nil }
        window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 600, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Window().environmentObject(m).frame(width: 600, height: 500))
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

    /// Puts the cursor in the search field.
    private func field() async throws -> NSTextView {
        _ = try await key("f", 3, .command)
        return try XCTUnwrap(window.firstResponder as? NSTextView, "⌘F didn't reach the search field")
    }

    /// Types, and leaves the search still waiting.
    private func type(_ text: String, into field: NSTextView) {
        field.insertText(text, replacementRange: field.selectedRange())
    }

    /// Types in the search field as a person would, and waits for the search.
    private func search(_ text: String) async throws {
        let field = try await field()
        field.selectAll(nil)
        type(text, into: field)
        await waitFor("the search") { m.removal?.typed == text }
        await settle()
    }

    /// A key the field gets at once, without the wait that lets a search be made.
    private func press(_ characters: String, _ code: UInt16) throws {
        window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                        windowNumber: window.windowNumber, context: nil, characters: characters,
                                                        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
    }

    /// The button or checkbox called `name`, as VoiceOver is given it.
    private func control(_ name: String, _ role: NSAccessibility.Role = .button) throws -> AnyObject {
        var waiting: [AnyObject] = [try XCTUnwrap(window.contentView)]
        while let element = waiting.popLast() {
            let label: String? = element.accessibilityLabel?() ?? nil, title: String? = element.accessibilityTitle?() ?? nil
            if ((element.accessibilityRole?() ?? nil) as NSAccessibility.Role?) == role, label == name || title == name { return element }
            waiting += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return try XCTUnwrap(nil as AnyObject?, "no control “\(name)”")
    }

    /// Gives the screen a transcript of its own.
    private func transcript(_ text: String) async throws {
        m.removal = Removal(try await Deidentifier(detector: ScriptedDetector()).transcript(text))
        await settle()
    }

    /// How many pixels of `view` have the yellow of a word found.
    private func yellow(in view: NSView) throws -> Int {
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        var count = 0
        for x in 0..<image.pixelsWide {
            for y in 0..<image.pixelsHigh {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent > 0.9, color.greenComponent > 0.75, color.blueComponent < 0.7 { count += 1 }
            }
        }
        return count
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

    func testTheSearchWaitsForAPauseAndTakesTheLatestText() async throws {
        let field = try await field()
        var searched: [String] = []
        let watch = m.$removal.sink { searched.append($0?.typed ?? "") }
        for letter in ["C", "a", "s"] {
            type(letter, into: field)
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        await waitFor("the search") { m.removal?.typed == "Cas" }
        XCTAssertEqual(searched, ["", "Cas"])
        watch.cancel()
    }

    func testReturnWhileASearchIsWaitingMakesItAndGoesNoFurther() async throws {
        type("Castlebridge", into: try await field())
        try press("\r", 36)
        XCTAssertEqual(m.removal?.typed, "Castlebridge")
        XCTAssertEqual(m.removal?.asked?.current, 0, "no place is passed by unseen")
        XCTAssertEqual(m.removal?.removedCount, 0)
    }

    /// The button names the search before the last letters: it must not remove
    /// what the field holds by now.
    func testRemoveWhileASearchIsWaitingTakesNothingOut() async throws {
        try await search("Castlebridge")
        let remove = try control("Remove all 2")
        type(" Analytics", into: try XCTUnwrap(window.firstResponder as? NSTextView))
        _ = remove.accessibilityPerformPress?()
        await settle()
        XCTAssertEqual(m.removal?.removedCount, 0)
        XCTAssertEqual(m.removal?.asked?.phrase, "Castlebridge Analytics", "the bar now names what the field holds")
        _ = try control("Remove it").accessibilityPerformPress?()
        XCTAssertEqual(m.removal?.transcript.text, "Client: [REMOVED_1], then Castlebridge.")
    }

    func testEscapeBeforeTheSearchIsMadeForgetsIt() async throws {
        let field = try await field()
        type("Castle", into: field)
        try press("\u{1b}", 53)
        await settle()
        XCTAssertEqual(m.removal?.typed, "")
        XCTAssertNil(m.removal?.asked)
        XCTAssertEqual(field.string, "", "the field shows what isn't searched for")
    }

    /// Nothing new to search for, and the field still hasn't drawn the letters.
    func testALetterTakenBackBeforeRemoveLeavesTheFieldEmpty() async throws {
        try await search("Castlebridge")
        let remove = try control("Remove all 2")
        let field = try XCTUnwrap(window.firstResponder as? NSTextView)
        type("x", into: field)
        field.deleteBackward(nil)
        _ = remove.accessibilityPerformPress?()
        await settle()
        XCTAssertEqual(m.removal?.removedCount, 2)
        XCTAssertEqual(field.string, "")
    }

    /// The checkbox names the search before the last letters, as Remove does.
    func testATickWhileASearchIsWaitingTicksNothing() async throws {
        try await transcript("Client: Castlebridge Analytics, and Castlebridge. Also Castlebridge Ltd.")
        try await search("Castlebridge Analytics")
        let name = "Also “Castlebridge” on its own (2)"
        let box = try control(name, .checkBox)
        let field = try XCTUnwrap(window.firstResponder as? NSTextView)
        field.selectAll(nil)
        type("Castlebridge Ltd", into: field)
        _ = box.accessibilityPerformPress?()
        await settle()
        XCTAssertEqual(m.removal?.asked?.phrase, "Castlebridge Ltd")
        XCTAssertEqual(m.removal?.asked?.offers.map(\.isTicked), [false])
        let shown = (try control(name, .checkBox) as? NSObject)?.value(forKey: "accessibilityValue") as? NSNumber
        XCTAssertEqual(shown?.intValue, 0, "nor does the box look ticked")
    }

    /// The screen goes a moment after the session has left it, for Hand off or
    /// for Check, and the pause can end in between.
    func testASearchStillWaitingIsNotMadeOnceTheTranscriptIsLeft() async throws {
        for leave in [{ self.m.go(to: .handoff) }, { self.m.diagnose() }] {
            m.phase = .transcript
            // A screen that stays, as it does for that moment.
            window.contentView = NSHostingView(rootView: TranscriptScreen().environmentObject(m).frame(width: 600, height: 500))
            await settle()
            type("Castlebridge", into: try await field())
            leave()
            await settle()
            XCTAssertNotEqual(m.phase, .transcript)
            XCTAssertNil(m.removal?.asked)
            XCTAssertEqual(m.removal?.typed, "")
        }
    }

    /// Each part of a turn's text says which word it is, and that one is lit.
    func testTheWordLitIsTheOneMarked() async throws {
        try await transcript("Client: I am Wonderfully calm.")
        let pieces = try XCTUnwrap(m.removal).pieces(ofTurn: 0)
        let body = NSFont.preferredFont(forTextStyle: .body)
        func width(_ text: String, _ font: NSFont) -> Double { (text as NSString).size(withAttributes: [.font: font]).width }
        for word in ["am", "Wonderfully"] {
            let index = try XCTUnwrap(pieces.firstIndex { $0.text == word })
            let renderer = ImageRenderer(content: TurnText(turn: 0, speaker: .client, pieces: pieces, marks: [index: Mark(id: 0, kind: .hit)])
                .fixedSize().padding(10).background(.white).environment(\.colorScheme, .light))
            let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            let lit = (0..<image.pixelsWide).filter { x in
                (0..<image.pixelsHigh).contains { y in
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return color.redComponent > 0.9 && color.greenComponent > 0.75 && color.blueComponent < 0.7
                }
            }
            let first = try XCTUnwrap(lit.first, "“\(word)” isn't lit"), last = try XCTUnwrap(lit.last)
            let before = width("Client: ", .systemFont(ofSize: body.pointSize, weight: .semibold))
                + width(pieces[..<index].map(\.text).joined(), body)
            XCTAssertEqual(Double(first) - 10, before, accuracy: 4, word)
            XCTAssertEqual(Double(last - first), width(word, body), accuracy: 4, word)
        }
    }

    func testLeavingTheScreenForgetsASearchStillWaiting() async throws {
        type("Castlebridge", into: try await field())
        m.go(to: .handoff)
        await settle()
        await settle()
        XCTAssertEqual(m.phase, .handoff)
        XCTAssertNil(m.removal?.asked)
        XCTAssertEqual(m.removal?.typed, "")
    }

    /// Centering a turn taller than the window showed its end, wherever in it
    /// the word was.
    func testAMatchAnywhereInATurnTallerThanTheWindowIsBroughtIntoView() async throws {
        let filler = String(repeating: "And then the week went on much as it had before. ", count: 50)
        window.appearance = NSAppearance(named: .aqua)
        try await transcript("Client: Zanzibar was first. \(filler)Timbuktu came halfway. \(filler)Last was Samarkand.")
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        // Each from where the one before left the view: down, up, down.
        for word in ["Samarkand", "Zanzibar", "Timbuktu"] {
            try await search(word)
            await settle()
            let scroll = try XCTUnwrap(all(try XCTUnwrap(window.contentView)).compactMap { $0 as? NSScrollView }.first)
            XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).frame.height, 2 * scroll.contentView.bounds.height)
            XCTAssertGreaterThan(try yellow(in: scroll), 100, "“\(word)” isn't in view")
        }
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
