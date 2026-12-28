import AppKit
import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
import SwiftUI
import XCTest
@testable import SoapcapUI

/// The window's real bar, in a titled window that never comes on screen:
/// what doesn't fit goes into an overflow menu, where the Recent pill and its
/// marks would not be seen.
@MainActor final class ToolbarTests: XCTestCase {
    /// Every item shows at the smallest width and the default one, with as
    /// much to say as the pill can have, also after the window is narrowed.
    func testNothingGoesIntoTheOverflowMenu() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let defaults = MemoryDefaults()
        defaults.set(AppVersion.current.marketing, forKey: SessionSettings.Key.betaNoticeSeen)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        // Removing names fails, so the one that needs it keeps them.
        let deidentifier = FakeDeidentifier()
        deidentifier.error = CocoaError(.fileReadUnknown)
        let m = SessionModel(pasteboard: pasteboard, makeCapture: { FakeCapture(hello) }, settings: SessionSettings(defaults: defaults),
                             deidentifying: deidentifier,
                             setup: ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {}),
                             launcher: Launcher(appURL: { _ in nil }, openApp: { _ in }, openPage: { _ in }), checks: { [] })
        // Seventeen to hand off, the oldest on their last day, and one whose
        // names are still in it.
        for n in 0..<17 {
            let stopped = Date() - (n < 14 ? Double(n) * 3600 : 6.5 * 86_400)
            var session = KeptSession(details: .init(began: stopped - 3000, stopped: stopped, seconds: 3000, lineTimes: []))
            session.transcript = try await Deidentifier(detector: ScriptedDetector(words: [:])).transcript("Therapist: Hello.")
            m.recent.add(session)
        }
        let named = KeptSession(details: .init(began: Date() - 600, stopped: Date() - 60, seconds: 540), heard: "Therapist: Hello.")
        m.recent.add(named)
        await waitFor("its names not to come out") { m.recent[named.id].map { m.recent.state(of: $0) } == .namesLeft }

        let window = OffScreenWindow(contentRect: NSRect(x: -30000, y: -30000, width: 640, height: 600),
                                     styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ContentView().environmentObject(m).defaultAppStorage(defaults)
            .frame(minWidth: 560, minHeight: 420))
        host.sceneBridgingOptions = [.toolbars, .title]
        window.contentView = host
        for width: CGFloat in [640, 560, 623, 624, 640, 560] {
            window.setContentSize(NSSize(width: width, height: 472))
            for _ in 0..<3 {
                window.layoutIfNeeded()
                try await Task.sleep(nanoseconds: 150_000_000)
            }
            let toolbar = try XCTUnwrap(window.toolbar)
            XCTAssertGreaterThan(toolbar.items.count, 4)
            XCTAssertEqual(toolbar.visibleItems?.count, toolbar.items.count, "at \(width)")
        }
    }
}
