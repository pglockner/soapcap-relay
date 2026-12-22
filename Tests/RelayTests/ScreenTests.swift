import SwiftUI
import XCTest
@testable import SoapcapUI

/// The screens themselves: their steps, their names for VoiceOver, and how
/// quickly a long session shows.
@MainActor final class ScreenTests: XCTestCase {
    func testG1_theBarKeepsThreeSteps() {
        XCTAssertEqual(SessionModel.Stage.allCases.map(StageBar.title), ["Record", "Transcript", "Hand off"])
    }

    func testG2_everyControlHasANameForVoiceOver() async {
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        for state in ScreenState.allCases {
            let screen = await state.screen()
            let controls = screen.controls
            if state.hasControls { XCTAssertFalse(controls.isEmpty, "\(state.rawValue): it has no controls at all") }
            for control in controls {
                XCTAssertFalse(control.name.trimmingCharacters(in: .whitespaces).isEmpty, "\(state.rawValue): a control has no name (\(control.role))")
                // A symbol nobody named is read out by the symbol's own name.
                let isSymbol = NSImage(systemSymbolName: control.identifier, accessibilityDescription: nil) != nil
                XCTAssertFalse(isSymbol && plain(control.name) == plain(control.identifier), "\(state.rawValue): “\(control.name)” is only its symbol's name")
            }
        }
    }

    /// A3 on the screens as they are, whatever the source looks like.
    func testA3_noScreenCallsItPlainSoapcap() async {
        for state in ScreenState.allCases where state != .acknowledgements {
            let screen = await state.screen()
            let text = screen.text.replacingOccurrences(of: "based on Soapcap", with: "")
            let plain = text.replacingOccurrences(of: "Soapcap Relay", with: "").components(separatedBy: "\n").filter { $0.contains("Soapcap") }
            XCTAssertEqual(plain, [], state.rawValue)
        }
    }

    func testG3_anHourOpensAndScrollsWithoutAStall() async throws {
        let desk = Desk(try fixture("sessions/08-full-session-60min.txt").split(separator: "\n").map(String.init), finding: ["Theo": "FIRST_NAME", "Naomi": "FIRST_NAME"])
        desk.call.segments = desk.call.segments.enumerated().map { i, s in var s = s; s.start = Double(i) * 16; s.end = s.start + 15; return s }
        await desk.session(minutes: 60)
        XCTAssertNotNil(desk.model.removal, "it wasn't de-identified")
        for step in [SessionModel.Phase.transcript, .handoff] {
            if step == .handoff { desk.model.go(to: .handoff) }
            XCTAssertEqual(desk.model.phase, step)
            // A debug build on a Mac with other work: some way above what a person would call a stall is let by.
            var began = Date()
            let screen = Screen(ContentView().environmentObject(desk.model), size: Screen.large)
            _ = screen.picture()
            XCTAssertLessThan(Date().timeIntervalSince(began), 2, "\(step) took too long to open")
            await screen.settle(0.5)
            XCTAssertGreaterThan(squeezed(screen.text).count, 25_000, "\(step) doesn't have the whole session")

            func scrollers(_ view: NSView) -> [NSScrollView] { [view as? NSScrollView].compactMap { $0 } + view.subviews.flatMap(scrollers) }
            let scroll = try XCTUnwrap(scrollers(screen.view).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }, "\(step) can't be scrolled")
            let height = scroll.documentView?.frame.height ?? 0
            XCTAssertGreaterThan(height, 3000)
            var slowest = 0.0
            for i in 0...20 {
                began = Date()
                scroll.contentView.scroll(to: NSPoint(x: 0, y: (height - scroll.contentView.bounds.height) * Double(i) / 20))
                scroll.reflectScrolledClipView(scroll.contentView)
                _ = screen.picture()
                slowest = max(slowest, Date().timeIntervalSince(began))
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            XCTAssertLessThan(slowest, 0.6, "\(step) stalls while it is scrolled")
        }
        // Finding a word in it, as each letter is typed.
        desk.model.go(to: .transcript)
        let screen = await desk.screen(Screen.large)
        for typed in ["S", "Sa", "Sam"] {
            let began = Date()
            desk.model.removal?.type(typed)
            XCTAssertNotNil(desk.model.removal?.asked)
            screen.view.layoutSubtreeIfNeeded()
            await screen.settle(0)
            XCTAssertLessThan(Date().timeIntervalSince(began), 1, "the search stalls at “\(typed)”")
        }
    }
}
