import AppKit
import SoapcapCore
import SoapcapDeidentify
import SwiftUI
import XCTest
@testable import SoapcapUI

/// The app itself, run in the test's own process with its real menus and its
/// real window, which is never put on the screen: what would show a window
/// is counted instead. The clipboard is a stand-in, settings aren't written,
/// nothing is kept, so no keychain is asked for a key, and the home folder is
/// the one check.sh made.
///
/// Running an app never returns, so each test here ends its process, and has
/// to be run alone, as check.sh does.
@MainActor final class AppRun: XCTestCase {
    private static let mainWindow = "Soapcap Relay"
    /// The windows that would have come up, or to the front, since last asked.
    private static var shown: [NSWindow] = []
    private static let clipboard = NSPasteboard.withUniqueName()
    private let reader = Screen(EmptyView())

    // MARK: H1

    func testH1_theMenusListTheOneWindowAndNoWayToAnother() throws {
        try run {
            let listed = self.items(of: "Window").filter { $0.title == Self.mainWindow }
            XCTAssertEqual(listed.count, 1, "the Window menu has: \(self.items(of: "Window").map(\.title))")
            XCTAssertEqual(listed.first?.keyEquivalent, "0", "its key")
            XCTAssertEqual(listed.first?.keyEquivalentModifierMask, .command, "its key goes with Command alone")
            let all = self.menus.flatMap(\.items)
            XCTAssertEqual(all.map(\.title).filter { $0.hasPrefix("New") && $0.contains("Window") }, [], "there is a second window to be had")
            XCTAssertTrue(all.contains { $0.keyEquivalent == "w" && $0.keyEquivalentModifierMask == .command }, "Command-W closes nothing")
            // Listed before the window was ever opened, while it is open and once it is closed.
            for state in ["open", "closed"] {
                if state == "open" { await self.bringBack("the Window menu") { self.choose(Self.mainWindow, in: "Window") } } else { await self.close() }
                let there = self.items(of: "Window").first { $0.title == Self.mainWindow }
                XCTAssertEqual(there?.isEnabled, true, "with the window \(state), it can't be chosen")
            }
        }
    }

    /// Its views stay as they are, as the window was never really up: what a
    /// view does as it goes and comes is in SessionTests.
    func testH1_closingTheWindowEndsNothingAndItComesBackAsItWas() throws {
        let transcript = Box<DeidentifiedTranscript>()
        try run {
            await self.bringBack("the Window menu") { self.choose(Self.mainWindow, in: "Window") }
            await self.until("the app to have its session") { AppDelegate.session != nil }
            guard let m = AppDelegate.session else { return }
            // Looking the Mac over as it opens may bring up the checks: a person goes on from there.
            await self.pause(1)
            m.newSession()
            await self.pause(0.3)

            transcript.value = try? await deidentified(["Therapist: Hi Bob, how was Marrakesh?", "Client: Fine. Zebulon came along."], finding: ["Bob": "FIRST_NAME"])
            guard let made = transcript.value else { return XCTFail("no transcript to show") }
            for state in ["ready", "the transcript", "a word picked", "Hand off, copied"] {
                switch state {
                case "ready": break
                case "the transcript": m.show(made, seconds: 3180)
                case "a word picked": m.removal?.type("Zebulon"); m.removal?.remove(); m.removal?.type("Marrakesh")
                default: m.go(to: .handoff); m.service = .copyOnly; m.handOff()
                }
                await self.pause(0.3)
                let phase = m.phase, removal = m.removal, held = Self.clipboard.string(forType: .string), words = self.words
                XCTAssertFalse(words.isEmpty, "\(state): the window can't be read")
                if state != "ready" { XCTAssertTrue(words.contains("Fine."), "\(state): the session isn't in the window: \(words)") }
                if state.hasSuffix("copied") { XCTAssertTrue(held?.contains("[REMOVED_1] came along") == true, "nothing was copied, so this shows less") }

                let ways: [(String, @MainActor () -> Void)] = [
                    ("the Window menu", { self.choose(Self.mainWindow, in: "Window") }),
                    ("the Dock icon", { _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false) }),
                    ("the Dock icon, with Help open", { _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: true) }),
                    ("the clock's menu", {
                        // Only its button is drawn here: the clock itself would come up in the menu bar.
                        let menu = Screen(SessionMenu(m: m))
                        menu.view.layoutSubtreeIfNeeded()
                        Task { await menu.pressExpected("Show Soapcap Relay") }
                    }),
                ]
                for (way, act) in ways {
                    let what = "\(state), by \(way)"
                    await self.close()
                    XCTAssertEqual(NSApp.delegate?.applicationShouldTerminateAfterLastWindowClosed?(NSApp), false, "\(what): closing the window quits the app")
                    XCTAssertTrue(m.phase == phase && m.removal == removal, "\(what): closing the window changed the session")
                    XCTAssertEqual(Self.clipboard.string(forType: .string), held, "\(what): closing the window changed the clipboard")
                    await self.bringBack(what, act)
                    // Long enough for what the window does as it opens.
                    await self.pause(0.4)
                    XCTAssertTrue(AppDelegate.session === m, "\(what): it came back with another session")
                    XCTAssertTrue(m.phase == phase, "\(what): it came back on another screen")
                    XCTAssertTrue(m.removal == removal, "\(what): the session isn't as it was")
                    XCTAssertEqual(self.words, words, "\(what): the window doesn't say what it did")
                    XCTAssertEqual(Self.clipboard.string(forType: .string), held, "\(what): the clipboard isn't as it was")
                    XCTAssertEqual(NSApp.windows.filter { $0.title == Self.mainWindow }.count, 1, "\(what): there are two windows")
                }
            }

            // Nor does the app go without asking, now that nothing is on the screen.
            m.removal?.undo()
            await self.close()
            let watch = QuitWatch(yes: false)
            XCTAssertTrue(NSApp.delegate?.applicationShouldTerminate?(NSApp) == .terminateCancel, "Quit with the window closed doesn't take no for an answer")
            XCTAssertEqual(watch.questions.count, 1, "Quit with the window closed doesn't ask")
            watch.stop()
        }
    }

    // MARK: H2

    func testH2_withoutTheSessionsThereIsNoTestMenu() throws {
        try run {
            // The first is the app's own, called here after what runs these tests.
            let titles = self.menus.dropFirst().map(\.title)
            XCTAssertEqual(titles.filter { $0.localizedCaseInsensitiveContains("test") }, [])
            XCTAssertTrue(titles.contains("Window"), "the menus can't be read, so this shows nothing")
        }
    }

    /// With what build.sh put in a trial build, and the real model.
    func testH2_theTestMenuListsTheSessionsAndTakesThemUpAsStopDoes() throws {
        guard let trial = ProcessInfo.processInfo.environment["RELAY_TRIAL"], let app = Bundle(path: trial) else { throw XCTSkip("RELAY_TRIAL names no trial build") }
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't on this Mac")
        // The words of each one's name, and its length; the ninth is new, so its length is only known from the menu.
        var sessions: [(words: [String], minutes: Int?)] = [(["names", "to", "catch"], nil)]
        for file in try FileManager.default.contentsOfDirectory(at: Self.sessions, includingPropertiesForKeys: nil) {
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "-").map(String.init)
            sessions.append((Array(parts.dropFirst().dropLast()), Int(parts.last?.dropLast("min".count) ?? "")))
        }

        try run(as: app) {
            await self.bringBack("the Window menu") { self.choose(Self.mainWindow, in: "Window") }
            await self.until("the app to have its session") { AppDelegate.session != nil }
            guard let m = AppDelegate.session else { return }
            await self.pause(1)
            m.newSession()
            await self.pause(0.3)
            XCTAssertEqual(m.phase, .idle)

            @MainActor func listed() -> [NSMenuItem] { self.items(of: "Test").filter { !$0.isSeparatorItem } }
            let titles = listed().map(\.title)
            XCTAssertEqual(titles.count, sessions.count, "the Test menu has: \(titles)")
            var chosen: (title: String, minutes: Int)?
            for session in sessions {
                let title = titles.first { title in session.words.allSatisfy { title.localizedCaseInsensitiveContains($0) } }
                let numbers = (title ?? "").split { !$0.isNumber }.compactMap { Int($0) }
                XCTAssertNotNil(title, "“\(session.words.joined(separator: " "))” isn't in the Test menu: \(titles)")
                if let minutes = session.minutes {
                    XCTAssertTrue(numbers.contains(minutes), "“\(title ?? "")” doesn't say it is \(minutes) minutes long")
                } else { chosen = numbers.last.map { (title ?? "", $0) } }
            }

            // From the Ready screen and no other.
            XCTAssertEqual(listed().filter { !$0.isEnabled }.map(\.title), [], "from the Ready screen they can be chosen")
            for phase in [SessionModel.Phase.checks([Check("Microphone", .ok, "")]), .working("…"), .error("…"), .transcript, .handoff] {
                m.phase = phase
                await self.pause(0.2)
                XCTAssertEqual(listed().filter(\.isEnabled).map(\.title), [], "\(phase): they can be chosen here")
            }
            m.newSession()
            await self.pause(0.2)

            guard let (title, minutes) = chosen else { return XCTFail("“Names to catch” doesn't say how long it is: \(titles)") }
            self.choose(title, in: "Test")
            await self.until("“\(title)” to be de-identified", within: 40) { m.phase == .transcript && m.removal != nil }
            guard let made = m.removal?.transcript else { return }
            XCTAssertTrue(made.namesFound, "the real model finds names in it")
            XCTAssertTrue(made.text.contains("[FIRST_NAME_1]") || made.text.contains("[LAST_NAME_1]"), "its names aren't replaced")
            XCTAssertTrue(self.words.contains(made.lines.last?.words ?? "?"), "the transcript isn't on the screen")
            m.format = "soap"
            XCTAssertTrue(m.handoffText?.text.contains("\n\(minutes) minutes, telehealth\n") == true, "the session line doesn't have its length")
            XCTAssertTrue(m.wouldLoseSession, "Quit doesn't ask about it")
            XCTAssertEqual(listed().filter(\.isEnabled).map(\.title), [], "another can be chosen over it")
        }
    }

    private static let sessions = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/sessions")

    // MARK: the app and its menus

    /// Lets a value be made in one place and used in another.
    @MainActor private final class Box<Value> { var value: Value? }

    /// Runs the app and, in it, `checks`. `bundle` is what it takes for
    /// itself, where it looks for what comes with it.
    private func run(as bundle: Bundle? = nil, _ checks: @escaping @MainActor () async -> Void) throws {
        let name = self.name
        try XCTSkipIf(ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] == nil, "it has to have a home folder of its own; run it with check.sh")
        Self.keepOffTheScreen()
        AppDelegate.makeSession = { SessionModel() }
        if let bundle {
            let main: @convention(block) (AnyClass) -> Bundle = { _ in bundle }
            Self.replace(object_getClass(Bundle.self), "mainBundle", with: main)
            // The notice every new version begins with, already read.
            let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            UserDefaults.standard.setVolatileDomain([SessionSettings.Key.betaNoticeSeen: version], forName: UserDefaults.argumentDomain)
        }
        Task { @MainActor in
            await self.until("the app's menus") { NSApp.mainMenu != nil && !self.menus.isEmpty }
            await self.pause(0.3)
            await checks()
            let onScreen = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []).filter { $0[kCGWindowOwnerPID as String] as? Int32 == getpid() }
            XCTAssertEqual(onScreen.count, 0, "this check put a window on the screen, which it never may")
            Self.clipboard.releaseGlobally()
            // The app doesn't come back from running, so this ends the test in XCTest's place.
            print("Test Case '\(name)' \((self.testRun?.totalFailureCount ?? 1) == 0 ? "passed" : "failed")")
            fflush(stdout)
            _exit(0)
        }
        SoapcapApp.main()
    }

    /// Its menus, each filled in as it is when someone opens it.
    private var menus: [NSMenu] {
        (NSApp.mainMenu?.items ?? []).compactMap(\.submenu).map { menu in
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.delegate?.menuWillOpen?(menu)
            menu.update()
            menu.delegate?.menuDidClose?(menu)
            return menu
        }
    }

    private func items(of menu: String) -> [NSMenuItem] { menus.first { $0.title == menu }?.items ?? [] }

    private func choose(_ title: String, in menu: String) {
        guard let item = items(of: menu).first(where: { $0.title == title }), item.isEnabled, let menu = item.menu else {
            return XCTFail("“\(title)” can't be chosen in the \(menu) menu")
        }
        menu.performActionForItem(at: menu.index(of: item))
    }

    /// Everything the session's window says.
    private var words: String { NSApp.windows.first { $0.title == Self.mainWindow }?.contentView.map(reader.words) ?? "" }

    /// As the red button and Command-W do.
    private func close() async {
        NSApp.windows.first { $0.title == Self.mainWindow }?.performClose(nil)
        await pause(0.2)
    }

    private func bringBack(_ how: String, _ act: @MainActor () -> Void) async {
        Self.shown = []
        act()
        for _ in 0..<50 where !Self.shown.contains(where: { $0.title == Self.mainWindow }) { await pause(0.02) }
        XCTAssertTrue(Self.shown.contains { $0.title == Self.mainWindow }, "\(how) doesn't bring the window up")
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    private func until(_ what: String, within seconds: Double = 6, _ condition: () -> Bool) async {
        await waitUntil(what, timeout: seconds, condition)
    }

    // MARK: standing in for what a running app reaches

    private static func replace(_ type: AnyClass?, _ selector: String, with block: Any) {
        // Without one of these a window could come up: better no check than that.
        guard let method = class_getInstanceMethod(type, NSSelectorFromString(selector)) else { fatalError("macOS has no \(selector) any more, so the app can't be run unseen") }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func keepOffTheScreen() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let note: (NSWindow) -> Void = { window in MainActor.assumeIsolated { shown.append(window) } }
        let show: @convention(block) (NSWindow, AnyObject?) -> Void = { window, _ in note(window) }
        for way in ["makeKeyAndOrderFront:", "orderFront:"] { replace(NSWindow.self, way, with: show) }
        let showRegardless: @convention(block) (NSWindow) -> Void = { note($0) }
        replace(NSWindow.self, "orderFrontRegardless", with: showRegardless)
        let place: @convention(block) (NSWindow, Int, Int) -> Void = { window, how, _ in
            if how != 0 { note(window) }
        }
        replace(NSWindow.self, "orderWindow:relativeTo:", with: place)
        // And beneath those, where every way to show a window ends up.
        let never: @convention(block) (NSWindow) -> Bool = { _ in false }
        replace(NSWindow.self, "_shouldReallyOrderWindow", with: never)
        let nothing: @convention(block) (NSWindow, AnyObject?) -> Void = { _, _ in }
        for way in ["_reallyDoOrderWindow:", "_doOrderWindow:", "_reallyDoOrderWindowAboveOrBelow:"] { replace(NSWindow.self, way, with: nothing) }

        // Whoever is at the Mac keeps the keyboard, and their settings and clipboard.
        let policy: @convention(block) (NSApplication, Int) -> Bool = { _, _ in true }
        replace(NSApplication.self, "setActivationPolicy:", with: policy)
        let activate: @convention(block) (NSApplication) -> Void = { _ in }
        replace(NSApplication.self, "activate", with: activate)
        let activateIgnoring: @convention(block) (NSApplication, Bool) -> Void = { _, _ in }
        replace(NSApplication.self, "activateIgnoringOtherApps:", with: activateIgnoring)
        let set: @convention(block) (UserDefaults, AnyObject?, String) -> Void = { _, _, _ in }
        replace(UserDefaults.self, "setObject:forKey:", with: set)
        let standIn = clipboard
        let general: @convention(block) (AnyClass) -> NSPasteboard = { _ in standIn }
        replace(object_getClass(NSPasteboard.self), "generalPasteboard", with: general)
    }
}
