import SoapcapCore
import SoapcapDeidentify
import SoapcapNote
import SwiftUI
import XCTest
@testable import SoapcapUI

/// Whole sessions through the app's own screens, with the call, the model,
/// the clipboard and other apps stood in for.
@MainActor final class SessionTests: XCTestCase {
    /// Checks that nothing can be handed off: no button for it, no text, and
    /// nothing to be had by asking the session outright.
    private func assertNothingGetsOut(_ desk: Desk, _ what: String, line: UInt = #line) async {
        let m = desk.model!, screen = await desk.screen()
        for name in ["Hand off", "Copy", "Save"] {
            XCTAssertNil(screen.button(name), "\(what): “\(name)” can be pressed", line: line)
        }
        XCTAssertNil(m.handoffText, "\(what): there is a text to hand off", line: line)
        XCTAssertFalse(m.canGo(to: .handoff), "\(what): the bar goes to Hand off", line: line)
        m.go(to: .handoff)
        XCTAssertNotEqual(m.phase, .handoff, "\(what): Hand off can be gone to", line: line)
        let file = FileManager.default.temporaryDirectory.appending(path: "relay-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try? m.save(to: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "\(what): a file was saved", line: line)
        XCTAssertEqual(desk.clipboardText, "", "\(what): something was copied", line: line)
    }

    // MARK: C1, C2: always de-identified

    func testC2_everySessionIsDeidentifiedWhateverTheSettings() async throws {
        // Settings left by an earlier version, and settings that say no to everything.
        let old = WatchedDefaults(), no = WatchedDefaults()
        for key in ["deidentify", "deidentifyByDefault", "deidentifies"] { old.set(false as Any?, forKey: key) }
        no.unset = false
        for (defaults, what) in [(WatchedDefaults(), "new settings"), (old, "Soapcap's setting off"), (no, "every setting off")] {
            let desk = Desk(defaults: defaults)
            await desk.session()
            let m = desk.model!
            XCTAssertEqual(m.removal?.transcript.text, "Therapist: Hi [FIRST_NAME_1], how was the week with Sam?\nClient: Fine. Sam came on Sunday, and [FIRST_NAME_1]'s sister too.", what)
            XCTAssertFalse(m.transcript.contains("Bob"), "\(what): the names are still held as the transcript")
            let screen = await desk.screen()
            XCTAssertFalse(screen.text.contains("Bob"), "\(what): the names are still shown")
            XCTAssertTrue(squeezed(screen.text).contains(squeezed("how was the week with")), "\(what): the transcript isn't shown")
            XCTAssertNotNil(screen.button("Hand off"), what)
            // The model read all of it.
            let read = desk.detector.texts.joined(separator: "\n")
            for line in Desk.bob { XCTAssertTrue(read.contains(line.components(separatedBy: ": ")[1]), "\(what): the model wasn't given “\(line)”") }
        }
    }

    func testC2_settingsHaveNoSwitchForIt() async {
        let screen = Screen(SettingsView(session: Desk().model).defaultAppStorage(WatchedDefaults()), size: NSSize(width: 440, height: 2400))
        await screen.settle(0.3)
        XCTAssertFalse(screen.controls.isEmpty, "Settings couldn't be read")
        let switches = screen.controls.filter { $0.role == "AXCheckBox" && $0.name.localizedCaseInsensitiveContains("identif") }
        XCTAssertEqual(switches.map(\.name), [])
    }

    func testC1_nothingTypedInSettingsGetsIntoTheText() async throws {
        let defaults = WatchedDefaults()
        for key in ["micLabel", "systemLabel", "sessionType"] { defaults.set("Dana Whitlock" as Any?, forKey: key) }
        let desk = Desk(defaults: defaults)
        await desk.session()
        let text = try XCTUnwrap(desk.model.handoffText?.text)
        XCTAssertFalse(text.contains("Dana") || text.contains("Whitlock"), "a name typed in Settings is handed off")
        XCTAssertTrue(text.contains("53 minutes, telehealth"))
    }

    // MARK: C3: when it can't be done

    func testC3_withoutAWorkingModelNothingIsLostAndNothingGetsOut() async throws {
        let cases: [(String, ModelFiles.Presence, Bool, (any Error)?)] = [
            ("never downloaded", .absent, false, nil), ("gone since", .absent, true, nil), ("files missing", .partial, true, nil),
            ("damaged", .complete, true, ModelCheckError.damaged(file: "weights.safetensors")), ("failing", .complete, true, Stopped()),
        ]
        for (what, files, wasInstalled, error) in cases {
            let desk = Desk(files: files, wasInstalled: wasInstalled)
            desk.detector.fail(with: error)
            await desk.session()
            let screen = await desk.screen()
            XCTAssertTrue(squeezed(screen.text).contains(squeezed("Fine. Sam came on Sunday, and Bob's sister too.")), "\(what): the transcript isn't on screen")
            XCTAssertTrue(screen.text.localizedCaseInsensitiveContains("not de-identified"), "\(what): it doesn't say it isn't de-identified")
            XCTAssertTrue(screen.text.localizedCaseInsensitiveContains("model"), "\(what): it doesn't say what is wrong")
            await assertNothingGetsOut(desk, what)

            // The fix is there to press, and once it is done the same session can be handed off.
            desk.detector.fail(with: error is ModelCheckError ? error : nil)
            let fix = error is Stopped ? "again" : "download"
            await screen.pressExpected(fix)
            await waitUntil("\(what): the session to be de-identified after its fix") { desk.model.removal != nil && desk.model.phase == .transcript }
            XCTAssertEqual(desk.downloads, error is Stopped ? 0 : 1, what)
            XCTAssertEqual(desk.model.removal?.transcript.lines.count, 2, "\(what): the transcript is whole")
            await screen.settle(0.2)
            XCTAssertNotNil(screen.button("Hand off"), "\(what): Hand off is there once it is fixed")
            XCTAssertFalse(screen.text.contains("Bob"), what)
        }
    }

    func testC3_aFixThatFailsLeavesTheSessionAsItWas() async {
        let desk = Desk(files: .partial)
        desk.downloadError = Stopped()
        await desk.session()
        let screen = await desk.screen()
        await screen.pressExpected("download")
        await waitUntil("the download to be tried") { desk.downloads == 1 }
        await screen.settle(0.3)
        XCTAssertTrue(squeezed(screen.text).contains(squeezed("Sam came on Sunday")), "the transcript is still there")
        XCTAssertNotNil(screen.button("download"), "and can be tried again")
        await assertNothingGetsOut(desk, "after a failed download")
    }

    /// It isn't on the disk, so it can only be lost by deleting it or by
    /// quitting, and both ask.
    func testC3_aTranscriptThatCouldNotBeDeidentifiedIsOnlyLostAfterAsking() async throws {
        let desk = Desk(files: .absent)
        await desk.session()
        let m = desk.model!, id = try XCTUnwrap(m.session?.id), heard = m.transcript
        let screen = await desk.screen()
        await screen.pressExpected("Delete")
        XCTAssertNotNil(screen.question, "deleting it doesn't ask")
        await screen.answer(cancel: true)
        let stayed = await quit(desk, saying: false)
        XCTAssertEqual(stayed.asked, 1, "quitting doesn't ask")
        m.newSession()
        XCTAssertEqual(m.phase, .idle)
        m.open(id)
        XCTAssertEqual(m.transcript, heard, "it went as the next session was begun")
    }

    // MARK: C4: the model is part of setting up

    func testC4_theFirstRunAsksForTheModel() async throws {
        let desk = Desk(files: .absent, wasInstalled: false)
        let missing = ModelSetup.check(state: desk.setup.state)
        XCTAssertNotEqual(missing.status, .ok)
        XCTAssertFalse(missing.detail.localizedCaseInsensitiveContains("optional"), "it isn't optional here: “\(missing.detail)”")
        desk.checks = [Check("Microphone", .ok, "Allowed."), Check("Call audio", .ok, "Allowed."), missing]
        desk.model.setUpIfNeeded()
        await waitUntil("the setup screen, though only the model is missing") { if case .checks = desk.model.phase { true } else { false } }
        let screen = await desk.screen()
        await screen.pressExpected("download")
        await waitUntil("the download to start from the setup screen") { desk.downloads == 1 }

        // Nothing is asked of a Mac that has it all.
        let ready = Desk()
        ready.checks = [Check("Microphone", .ok, ""), Check("Call audio", .ok, ""), ModelSetup.check(state: ready.setup.state)]
        ready.model.setUpIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(ready.model.phase, .idle)
    }

    func testC4_startWarnsWhenTheModelIsNotReady() async {
        let desk = Desk(files: .absent, wasInstalled: false)
        let screen = await desk.screen()
        await screen.pressExpected("Start session")
        await screen.settle(0.2)
        XCTAssertEqual(desk.call.starts, 0, "it warns before anything is heard")
        XCTAssertTrue((screen.question ?? screen.text).localizedCaseInsensitiveContains("model"), "it doesn't say the model isn't ready")
        // The client may be waiting: it warns, and can still be started.
        if screen.question == nil { await screen.pressExpected("Start") } else { await screen.answer(cancel: false) }
        await waitUntil("recording after the warning") { desk.model.phase == .recording }
        desk.model.newSession()

        let ready = Desk()
        let start = await ready.screen()
        await start.pressExpected("Start session")
        await waitUntil("recording at once with the model ready") { ready.model.phase == .recording }
        XCTAssertNil(start.question)
        ready.model.newSession()
    }

    /// macOS may take its time to ask, and so may the person to answer. By
    /// then they may have gone back and begun: the client was waiting.
    func testC4_anAnswerThatComesAfterStartLeavesTheRecordingAlone() async throws {
        for permission in [Check.Fix.Action.askForMicrophone, .askForCallAudio] {
            for state in ["recording", "paused", "transcribing"] {
                let what = "\(permission), \(state)"
                let (desk, screen) = await askedForAPermission(permission)
                desk.model.back()
                await screen.settle()
                await desk.start()
                let m = desk.model!
                await waitUntil("\(what): recording") { m.phase == .recording }
                if state == "paused" { m.pause() }
                if state == "transcribing" { desk.call.isSlowToStop = true; m.stop() }
                await waitUntil(what) { state != "transcribing" || desk.call.stops == 1 }
                let phase = m.phase, stops = desk.call.stops

                desk.isWaitingForAnswer = false
                // It takes some work to have an effect, so it is watched for a while.
                for _ in 0..<15 {
                    try await Task.sleep(nanoseconds: 20_000_000)
                    guard m.phase == phase else { XCTFail("\(what): the answer took the session off the screen"); break }
                }
                await screen.settle()
                XCTAssertEqual(desk.call.stops, stops, "\(what): and it isn't stopped")
                if state != "transcribing" { XCTAssertNotNil(screen.button("Stop"), "\(what): it can't be stopped from the screen") }
                desk.call.isSlowToStop = false
                m.stop()
                await waitUntil("\(what): its transcript") { m.phase == .transcript && m.removal != nil }
                try await Task.sleep(nanoseconds: 100_000_000)
                XCTAssertEqual(m.phase, .transcript, what)
                XCTAssertEqual(m.removal?.transcript.lines.count, 2, "\(what): all of it")
            }
        }
    }

    /// The same when the answer comes before Start, and looking the Mac over
    /// again ends after it.
    func testC4_checkingThatEndsAfterStartLeavesTheRecordingAlone() async throws {
        let (desk, screen) = await askedForAPermission(.askForMicrophone)
        desk.model.back()
        desk.isSlowToCheck = true
        desk.isWaitingForAnswer = false
        try await Task.sleep(nanoseconds: 100_000_000)
        await screen.settle()
        // Only where the Ready screen is still there to start from.
        if screen.button("Start session") != nil {
            await desk.start()
            await waitUntil("recording") { desk.model.phase == .recording }
            desk.isSlowToCheck = false
            try await Task.sleep(nanoseconds: 300_000_000)
            XCTAssertEqual(desk.model.phase, .recording)
        }
        desk.isSlowToCheck = false
    }

    func testC4_anAnswerGivenWhileTheChecksAreOpenShowsThere() async throws {
        let (desk, screen) = await askedForAPermission(.askForMicrophone)
        desk.checks = [Check("Microphone", .ok, "Allowed now.")]
        desk.isWaitingForAnswer = false
        await waitUntil("the answer on the checks screen") { desk.model.phase == .checks(desk.checks) }
        await screen.settle()
        XCTAssertTrue(screen.text.contains("Allowed now."))
    }

    /// The checks screen, with its button for a permission pressed and
    /// macOS's question not yet answered.
    private func askedForAPermission(_ permission: Check.Fix.Action) async -> (Desk, Screen) {
        let desk = Desk()
        desk.checks = [Check(permission == .askForMicrophone ? "Microphone" : "Call audio", .failed, "Not asked for yet.", fix: .init(label: "Allow", action: permission))]
        desk.isWaitingForAnswer = true
        desk.model.diagnose()
        await waitUntil("the checks screen") { desk.model.phase == .checks(desk.checks) }
        let screen = await desk.screen()
        await screen.pressExpected("Allow")
        await waitUntil("macOS to be asked") { desk.permissionsAskedFor == 1 }
        return (desk, screen)
    }

    // MARK: C5 in the app

    func testC5_aRemovedWordIsGoneFromTheTextTheCopyAndTheFile() async throws {
        let desk = Desk()
        await desk.session()
        let m = desk.model!, screen = await desk.screen()
        XCTAssertTrue(screen.text.contains("Sam"))
        m.removal?.type("Sam")
        await screen.settle(0.2)
        XCTAssertTrue(screen.text.contains("twice") || screen.text.contains("2"), "the bar says how many times it is found")
        XCTAssertNil(screen.question, "it is a bar, not a dialog")
        await screen.pressExpected("Remove all")
        XCTAssertFalse(screen.text.components(separatedBy: "\n").contains { $0.hasPrefix("Client:") && $0.contains("Sam") }, "it is still in the transcript shown")
        XCTAssertFalse(m.transcript.contains("Sam"), "it is still held as the transcript")

        await screen.pressExpected("Hand off")
        XCTAssertFalse(screen.text.contains("Sam"), "it is on the Hand off screen")
        XCTAssertTrue(screen.text.contains("[REMOVED_1] came on Sunday"))
        await desk.copy(on: screen)
        XCTAssertTrue(desk.clipboardText.contains("[REMOVED_1] came on Sunday"))
        XCTAssertFalse(desk.clipboardText.contains("Sam"), "it was copied")
        let file = FileManager.default.temporaryDirectory.appending(path: "relay-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try m.save(to: file)
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(saved.contains("[REMOVED_1] came on Sunday"))
        XCTAssertFalse(saved.contains("Sam"), "it was saved")

        // Undo brings it back everywhere, and the text follows.
        m.go(to: .transcript)
        await screen.settle(0.2)
        await screen.pressExpected("Undo")
        XCTAssertTrue(m.handoffText?.text.contains("Sam came on Sunday") == true)
    }

    func testC5_theBarOffersRemoveAndCancelAndTheSearchFieldTakesCommandF() async {
        let desk = Desk()
        await desk.session()
        let screen = await desk.screen()
        XCTAssertFalse(screen.window.firstResponder is NSText)
        _ = await screen.command("f")
        XCTAssertTrue(screen.window.firstResponder is NSText, "Command-F doesn't put the cursor in the search field")
        desk.model.removal?.type("Sunday")
        await screen.settle(0.2)
        XCTAssertNotNil(screen.button("Remove"))
        await screen.pressExpected("Cancel")
        XCTAssertNil(desk.model.removal?.asked)
        XCTAssertTrue(desk.model.transcript.contains("Sunday"))
        desk.model.removal?.type("zebra")
        await screen.settle(0.2)
        XCTAssertTrue(screen.text.replacingOccurrences(of: "’", with: "'").contains("isn't in the transcript"), "it says when a word isn't there")
        desk.model.removal?.type("Sun")
        await screen.settle(0.2)
        XCTAssertTrue(screen.controls.contains { $0.role == "AXCheckBox" && $0.name.contains("Sunday") }, "a word it is only inside is there to be ticked")
    }

    func testC5_theBarOffersAnotherWayOfWritingItBeforeItSaysItIsNotThere() async {
        let desk = Desk(["Therapist: How is Mc Donald?", "Client: Quite well. pat smith is too, and Pat."])
        await desk.session()
        let screen = await desk.screen()
        func said(_ typed: String) async -> (offers: [String], isMissing: Bool) {
            desk.model.removal?.type(typed)
            await screen.settle(0.2)
            return (screen.controls.filter { $0.role == "AXCheckBox" }.map(\.name), screen.text.replacingOccurrences(of: "’", with: "'").contains("isn't in the transcript"))
        }
        let found = await said("McDonald")
        XCTAssertEqual(found.offers.count, 1)
        XCTAssertTrue(found.offers.first?.contains("Mc Donald") == true, "\(found.offers)")
        XCTAssertFalse(found.isMissing, "it is there, written another way")
        XCTAssertNil(screen.button("Remove"), "nothing is ticked yet, so there is nothing to remove")
        let name = await said("pat smith")
        XCTAssertEqual(name.offers.count, 1)
        XCTAssertTrue(name.offers.first?.contains("Pat") == true, "\(name.offers)")
        // Nothing but small letters, in what is typed and where the words stand.
        let small = await said("well too")
        XCTAssertEqual(small.offers.count, 2, "\(small.offers)")
        XCTAssertFalse(small.isMissing, "its words are there, each on its own")
        let nothing = await said("MacDonald")
        XCTAssertEqual(nothing.offers, [])
        XCTAssertTrue(nothing.isMissing)
    }

    func testC5_theBarShowsFourOffersAndSaysHowManyMore() async {
        let all = ["Castleford", "Castlebridge", "Castleton", "Newcastle", "Castlerock", "Castlemaine", "Castlegate"]
        for count in [3, 4, 5, 7] {
            let desk = Desk(["Client: " + all.prefix(count).joined(separator: ", ") + "."])
            await desk.session()
            let screen = await desk.screen()
            let plain = screen.text
            desk.model.removal?.type("castle")
            await screen.settle(0.2)
            let offers = desk.model.removal?.asked?.offers.map(\.word) ?? []
            XCTAssertEqual(offers.count, count, "all of them are known, shown or not")
            let shown = screen.controls.filter { $0.role == "AXCheckBox" }.map(\.name)
            XCTAssertEqual(shown.count, min(count, 4), "\(count) offers: \(shown)")
            XCTAssertTrue(zip(shown, offers).allSatisfy { $0.contains($1) }, "the first four, in order: \(shown), of \(offers)")
            // Only what the bar says: the transcript has no numbers in it, nor "more".
            let said = screen.text.split(separator: "\n").map(String.init).filter { $0.localizedCaseInsensitiveContains("more") && !plain.contains($0) }
            if count > 4 {
                XCTAssertTrue(said.contains { $0.contains("\(count - 4)") }, "\(count) offers: it doesn't say there are \(count - 4) more: \(said)")
            } else {
                XCTAssertEqual(said, [], "\(count) offers: there are no more")
            }
        }
    }

    func testC5_whatIsTypedIsNeverStored() async {
        let desk = Desk()
        await desk.session()
        let m = desk.model!
        for word in ["Sunday", "quokka"] { m.removal?.type(word); m.removal?.remove() }
        XCTAssertEqual(m.removal?.removedCount, 1, "nothing was removed, so this shows nothing")
        m.newSession()
        XCTAssertNil(m.removal, "a new session has nothing of the last one's")
        let stored = desk.defaults.written.joined(separator: "\n")
        XCTAssertFalse(stored.contains("Sunday") || stored.contains("quokka"), stored)
    }

    // MARK: C1: Report a Problem

    /// Words no report has a use for, so any that turns up came from the session.
    private static let marked = ["Therapist: Hello Quillon, how was Marrakesh?", "Client: Zebulon came along, and Quillon's xylophone."]

    func testC1_aProblemReportHoldsNothingOfTheSession() async throws {
        for (when, files) in [("before de-identifying", ModelFiles.Presence.absent), ("after de-identifying", .complete), ("while recording", .complete)] {
            let desk = Desk(Self.marked, finding: ["Quillon": "FIRST_NAME"], files: files)
            let m = desk.model!
            AppDelegate.session = m
            defer { AppDelegate.session = nil }
            if when == "while recording" {
                await desk.start()
                await waitUntil("recording") { m.phase == .recording }
                desk.call.hear(.init(speaker: "Client", text: "Zebulon and the xylophone", isFinal: true))
                await waitUntil("the line heard") { m.liveLines.count == 1 }
            } else {
                await desk.session()
                XCTAssertTrue(m.transcript.contains("Marrakesh"), "\(when): there is no session to leave out")
                XCTAssertEqual(m.removal != nil, files == .complete, when)
                m.removal?.type("Marrakesh")
            }

            var view = ProblemReportView()
            view.pasteboard = desk.clipboard
            var opened: [URL] = []
            let screen = Screen(view.environmentObject(m).defaultAppStorage(desk.defaults)
                .environment(\.openURL, OpenURLAction { opened.append($0); return .handled }))
            await screen.settle(0.2)
            var out = [screen.text], copies = 0
            // Every button there is: the ones that copy, and the one that opens an email.
            for i in screen.buttons.indices {
                desk.clipboard.clearContents()
                await screen.pressButton(i)
                for item in desk.clipboard.pasteboardItems ?? [] {
                    copies += 1
                    out += item.types.compactMap { item.data(forType: $0) }.map { String(decoding: $0, as: UTF8.self) }
                }
            }
            XCTAssertGreaterThanOrEqual(copies, 1, "\(when): nothing was copied, so this shows nothing")
            XCTAssertEqual(opened.map(\.scheme), ["mailto"], "\(when): an email is all it opens")
            out += opened.map { $0.absoluteString.removingPercentEncoding ?? $0.absoluteString }
            for word in ["Quillon", "Marrakesh", "Zebulon", "xylophone", "FIRST_NAME", "TRANSCRIPT"] {
                XCTAssertFalse(out.contains { $0.contains(word) }, "\(when): “\(word)” is in the report")
            }
        }
    }

    // MARK: C6: labels

    func testC6_labelsAreRolesFromAListWhateverWasStored() async {
        XCTAssertTrue(SpeakerRole.allCases.contains(.therapist) && SpeakerRole.allCases.contains(.client))
        XCTAssertGreaterThanOrEqual(SpeakerRole.allCases.count, 3, "there is a list to choose from")
        for stored in ["Dana Whitlock", "Dr. Whitlock", "", "client: Dana"] {
            let settings = SessionSettings(defaults: WatchedDefaults())
            settings.defaults.set(stored as Any?, forKey: SessionSettings.Key.micLabel)
            settings.defaults.set(stored as Any?, forKey: SessionSettings.Key.systemLabel)
            XCTAssertNotNil(SpeakerRole(rawValue: settings.micLabel), "“\(stored)” gave “\(settings.micLabel)”")
            XCTAssertNotNil(SpeakerRole(rawValue: settings.systemLabel), "“\(stored)” gave “\(settings.systemLabel)”")
            XCTAssertNotEqual(settings.micLabel, settings.systemLabel, "the two sides can be told apart")
        }
        for role in SpeakerRole.allCases {
            let settings = SessionSettings(defaults: WatchedDefaults())
            settings.defaults.set(role.rawValue as Any?, forKey: SessionSettings.Key.systemLabel)
            if role != .therapist { XCTAssertEqual(settings.systemLabel, role.rawValue, "a role chosen is the role used") }
        }
    }

    func testC6_settingsHaveNowhereToTypeALabel() async {
        let screen = Screen(SettingsView(session: Desk().model).defaultAppStorage(WatchedDefaults()), size: NSSize(width: 440, height: 2400))
        await screen.settle(0.3)
        XCTAssertFalse(screen.controls.isEmpty, "Settings couldn't be read")
        XCTAssertEqual(screen.controls.filter { $0.role == "AXTextField" }.map(\.name), [])
    }

    // MARK: C8

    func testC8_aLongTranscriptWithNoNameFoundSaysSo() async {
        let long = (0..<40).map { "\($0 % 2 == 0 ? "Therapist" : "Client"): and then the week went on much as before" }
        let warning = "no names were found"
        let none = Desk(long)
        await none.session()
        let screen = await none.screen()
        XCTAssertTrue(screen.text.localizedCaseInsensitiveContains(warning))
        let short = Desk(Array(long.prefix(4)))
        await short.session()
        let shortScreen = await short.screen()
        XCTAssertNotNil(shortScreen.button("Hand off"))
        XCTAssertFalse(shortScreen.text.localizedCaseInsensitiveContains(warning), "a short one doesn't")
        let named = Desk(long + ["Client: Bob did"])
        await named.session()
        let namedScreen = await named.screen()
        XCTAssertNotNil(namedScreen.button("Hand off"))
        XCTAssertFalse(namedScreen.text.localizedCaseInsensitiveContains(warning), "nor one with a name found")
    }

    // MARK: D1, D3, D4, D8: the text, copied and saved

    func testD1_whatIsShownIsWhatIsCopiedAndSaved() async throws {
        let desk = Desk()
        let screen = await desk.handOff()
        let m = desk.model!
        var texts: Set<String> = []
        for format in Self.choices {
            await screen.choose(format)
            let text = try XCTUnwrap(m.handoffText?.text)
            XCTAssertFalse(text.isEmpty)
            texts.insert(text)
            XCTAssertTrue(squeezed(screen.text).contains(squeezed(text)), "\(format): the screen doesn't show the whole text")
            await desk.copy(on: screen)
            XCTAssertEqual(desk.clipboardText, text, "\(format): what is copied")
            let file = FileManager.default.temporaryDirectory.appending(path: "relay-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: file) }
            try m.save(to: file)
            XCTAssertEqual(try Data(contentsOf: file), Data(text.utf8), "\(format): what is saved")
        }
        XCTAssertEqual(texts.count, 4, "each choice has its own")
        XCTAssertEqual(screen.controls.filter { $0.role == "AXRadioButton" }.map(\.name), Self.choices, "the choices, in order")
    }

    /// What can be chosen on Hand off.
    private static let choices = ["SOAP", "DAP", "BIRP", "No prompt"]

    /// Command-C would make a copy that isn't marked as private.
    func testD1_theTextCannotBeSelected() async {
        let known = Screen(ScrollView { Text("Some text").textSelection(.enabled) })
        await known.settle(0.2)
        XCTAssertFalse(known.selectable.isEmpty, "text that can be selected isn't recognized, so this shows nothing")
        let desk = Desk()
        let screen = await desk.handOff()
        for format in Self.choices {
            await screen.choose(format)
            XCTAssertTrue(screen.text.contains("Sam came on Sunday"), "\(format): the text isn't on the screen")
            XCTAssertEqual(screen.selectable, [], format)
        }
    }

    func testD2_theAppHandsOverTheSessionsOwnLengthAndTranscript() async throws {
        let desk = Desk()
        _ = await desk.handOff(minutes: 53)
        let text = try XCTUnwrap(desk.model.handoffText?.text)
        XCTAssertTrue(text.contains("\n53 minutes, telehealth\n"))
        XCTAssertTrue(text.hasSuffix("TRANSCRIPT:\nTherapist: Hi [FIRST_NAME_1], how was the week with Sam?\nClient: Fine. Sam came on Sunday, and [FIRST_NAME_1]'s sister too."))
    }

    func testD2_noPromptIsTheTranscriptAndNothingElse() async throws {
        let whole = "Therapist: Hi [FIRST_NAME_1], how was the week with Sam?\nClient: Fine. Sam came on Sunday, and [FIRST_NAME_1]'s sister too."
        let desk = Desk()
        let screen = await desk.handOff()
        await screen.choose("No prompt")
        XCTAssertEqual(desk.model.handoffText?.text, whole)
        XCTAssertFalse(screen.text.contains("TRANSCRIPT:") || screen.text.contains("telehealth"), "the screen still shows some of the prompt")
        // What is taken out by hand is gone from it too.
        await remove("Sam", on: screen, of: desk)
        await screen.pressExpected("Hand off")
        XCTAssertEqual(desk.model.handoffText?.text, whole.replacingOccurrences(of: "Sam", with: "[REMOVED_1]"))

        // The app opened again, with the same settings.
        let again = Desk(defaults: desk.defaults)
        let later = await again.handOff()
        XCTAssertEqual(again.model.handoffText?.text, whole, "the choice isn't remembered")
        // Nor does it stick: another choice has its prompt back.
        await later.choose("BIRP")
        XCTAssertTrue(again.model.handoffText?.text.contains("\n53 minutes, telehealth\n") == true)
        let last = Desk(defaults: desk.defaults)
        _ = await last.handOff()
        XCTAssertEqual(last.model.handoffText?.text, again.model.handoffText?.text, "nor is that one")
    }

    func testD3_withNoPromptItWarnsAndNothingIsAskedOfTheAI() async {
        for (heard, silent) in [("Therapist", "Client"), ("Client", "Therapist")] {
            let desk = Desk(["\(heard): Hi Bob, are you there?"])
            let screen = await desk.handOff()
            await screen.choose("No prompt")
            let text = desk.model.handoffText?.text ?? ""
            XCTAssertEqual(text, "\(heard): Hi [FIRST_NAME_1], are you there?", "the transcript alone, whoever was silent")
            let around = screen.text.replacingOccurrences(of: text, with: "").replacingOccurrences(of: "’", with: "'")
            let warning = around.components(separatedBy: "\n").first { $0.localizedCaseInsensitiveContains(silent) } ?? ""
            XCTAssertTrue(["nothing", "no speech", "silent", "not heard", "wasn't heard"].contains { warning.localizedCaseInsensitiveContains($0) }, "it doesn't warn that nothing was heard from the \(silent)")
            for claim in ["asks", "asked", "tells", "told", "section", "complete"] {
                XCTAssertFalse(warning.localizedCaseInsensitiveContains(claim), "the text asks for nothing, and the screen says “\(warning)”")
            }
        }
    }

    func testD3_aSilentSideIsWarnedOfAndToldToTheAI() async throws {
        for (heard, silent) in [("Therapist", "Client"), ("Client", "Therapist")] {
            let desk = Desk(["\(heard): Hi Bob, are you there?"])
            let screen = await desk.handOff()
            let text = try XCTUnwrap(desk.model.handoffText?.text)
            let around = screen.text.replacingOccurrences(of: text, with: "")
            XCTAssertTrue(around.localizedCaseInsensitiveContains("\(silent)") && ["nothing", "no speech", "silent", "not heard", "wasn't heard"].contains { around.replacingOccurrences(of: "’", with: "'").localizedCaseInsensitiveContains($0) },
                          "Hand off doesn't warn that nothing was heard from the \(silent)")
            let both = Desk(["\(heard): Hi Bob, are you there?", "\(silent): Yes."])
            _ = await both.handOff()
            let usual = try XCTUnwrap(both.model.handoffText?.text)
            XCTAssertGreaterThan(text.count, usual.count, "the AI isn't told that nothing was heard from the \(silent)")
        }
    }

    func testD4_theCopyIsPrivateAndStaysOnThisMac() async {
        let desk = Desk()
        let screen = await desk.handOff()
        ClipboardWatch.start()
        await desk.copy(on: screen)
        XCTAssertNotEqual(desk.clipboardText, "")
        XCTAssertTrue(desk.clipboard.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) == true, "clipboard managers aren't told it is private")
        XCTAssertEqual(ClipboardWatch.last(for: desk.clipboard), .currentHostOnly, "Universal Clipboard can take it to another device")
        XCTAssertEqual(desk.clipboard.pasteboardItems?.count, 1)
    }

    /// The transcript alone is as private as with a prompt around it.
    func testD4_soIsACopyWithNoPrompt() async {
        let desk = Desk()
        let screen = await desk.handOff()
        await screen.choose("No prompt")
        ClipboardWatch.start()
        await desk.copy(on: screen)
        XCTAssertTrue(desk.clipboardText.hasPrefix("Therapist: Hi [FIRST_NAME_1]"), "the transcript wasn't copied")
        XCTAssertTrue(desk.clipboard.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) == true, "clipboard managers aren't told it is private")
        XCTAssertEqual(ClipboardWatch.last(for: desk.clipboard), .currentHostOnly, "Universal Clipboard can take it to another device")
    }

    func testD8_theFileHoldsTheTextToHandOver() async throws {
        let desk = Desk()
        _ = await desk.handOff()
        let file = FileManager.default.temporaryDirectory.appending(path: "relay-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try desk.model.save(to: file)
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(saved, desk.model.handoffText?.text)
        XCTAssertTrue(saved.contains("TRANSCRIPT:") && saved.contains("[FIRST_NAME_1]'s sister"))
        XCTAssertTrue(desk.model.isHandedOff)
    }

    func testD8_savingSaysWhenItFails() async {
        let desk = Desk()
        _ = await desk.handOff()
        XCTAssertThrowsError(try desk.model.save(to: URL(fileURLWithPath: "/nowhere/at/all.txt")))
        XCTAssertFalse(desk.model.isHandedOff, "a save that failed saved nothing")
    }

    // MARK: D5: clearing the clipboard

    func testD5_theClipboardIsClearedOnRequestOnDeletingAndOnQuit() async {
        for way in ["request", "deleting", "quit"] {
            for theirs in [false, true] {
                let desk = Desk()
                let screen = await desk.handOff()
                await desk.copy(on: screen)
                XCTAssertTrue(desk.clipboardText.contains("[FIRST_NAME_1]"))
                if theirs { desk.clipboard.clearContents(); desk.clipboard.setString("a shopping list", forType: .string) }
                switch way {
                // It need not be there once the text is gone.
                case "request": if theirs { await screen.press("Clear clipboard") } else { await screen.pressExpected("Clear clipboard") }
                case "deleting": await screen.pressExpected("Delete"); await screen.answer(cancel: false)
                default:
                    AppDelegate.session = desk.model
                    AppDelegate().applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
                    AppDelegate.session = nil
                }
                if theirs {
                    XCTAssertEqual(desk.clipboardText, "a shopping list", "\(way): it took what someone copied since")
                } else {
                    XCTAssertEqual(desk.clipboardText.trimmingCharacters(in: .whitespaces), "", "\(way): the session is still on the clipboard")
                }
            }
        }
    }

    /// A copy made just before the next client comes must still be there.
    func testD5_theCopyStaysWhenTheTranscriptIsLeft() async {
        for way in ["a new session", "the next session started", "another transcript opened and changed"] {
            let desk = Desk()
            await desk.another()
            await desk.isKept()
            let m = desk.model!, first = m.recent.sessions[0].id
            await desk.another(["Therapist: Something else.", "Client: Sam again."])
            m.go(to: .transcript)
            await waitUntil("the names to be out") { m.removal != nil }
            m.go(to: .handoff)
            m.service = .copyOnly
            m.handOff()
            let held = desk.clipboardText
            XCTAssertNotEqual(held, "", "\(way): nothing was copied, so this shows nothing")
            switch way {
            case "a new session": m.newSession()
            case "the next session started": m.start(); await waitUntil("recording") { m.phase == .recording }
            default: m.open(first); m.removal?.type("Sam"); m.removal?.remove(); XCTAssertFalse(m.transcript.contains("Sam"))
            }
            XCTAssertEqual(desk.clipboardText, held, "\(way): the copy is gone")
            m.newSession()
            let end = await quit(desk, saying: true)
            XCTAssertTrue(end.left)
            XCTAssertEqual(desk.clipboardText, "", "\(way): and quitting doesn't clear it")
        }
    }

    func testD5_aDeletionByALimitClearsTheClipboardToo() async throws {
        for limit in ["seven days", "one day after its hand-off", "more than fifteen"] {
            let desk = Desk()
            await desk.sessions(limit == "more than fifteen" ? 15 : 1)
            let m = desk.model!, id = try XCTUnwrap(m.recent.sessions.last?.id)
            m.open(id)
            m.go(to: .handoff)
            m.service = .copyOnly
            m.handOff()
            XCTAssertNotEqual(desk.clipboardText, "", "\(limit): nothing was copied, so this shows nothing")
            m.newSession()
            switch limit {
            case "seven days": desk.now += 7 * 86_400
            case "one day after its hand-off": desk.defaults.set(true as Any?, forKey: SessionSettings.Key.deletesHandedOff); desk.now += 86_400
            default: await desk.another(); await desk.isKept()
            }
            m.recent.sweep()
            XCTAssertFalse(m.recent.sessions.contains { $0.id == id }, "\(limit): it is still there")
            XCTAssertEqual(desk.clipboardText, "", "\(limit): its copy is still on the clipboard")
        }
    }

    /// Takes a word out as a person does; the bar asks and Remove answers.
    private func remove(_ word: String, on screen: Screen, of desk: Desk, line: UInt = #line) async {
        desk.model.go(to: .transcript)
        desk.model.removal?.type(word)
        await screen.settle(0.2)
        await screen.pressExpected("Remove", line: line)
        XCTAssertFalse(desk.model.transcript.contains(word), "“\(word)” wasn't removed", line: line)
    }

    func testD5_aRemovalOrItsUndoTakesTheOlderTextOffTheClipboard() async {
        for way in ["removing", "undoing", "undoing with Command-Z"] {
            for theirs in [false, true] {
                let what = "\(way)\(theirs ? ", with something else copied since" : "")"
                let desk = Desk()
                let screen = await desk.handOff()
                if way != "removing" {
                    await remove("Sam", on: screen, of: desk)
                    await screen.pressExpected("Hand off")
                }
                await desk.copy(on: screen)
                let held = theirs ? "a shopping list" : desk.model.handoffText?.text
                if theirs { desk.clipboard.clearContents(); desk.clipboard.setString("a shopping list", forType: .string) }
                desk.model.go(to: .transcript)
                await screen.settle(0.2)
                // Looking for a word changes nothing, so the copy is still good.
                desk.model.removal?.type("Sunday")
                await screen.settle(0.2)
                XCTAssertTrue(desk.clipboardText == held, "\(what): a search alone cleared it")
                await screen.pressExpected("Cancel")
                XCTAssertTrue(desk.clipboardText == held, "\(what): a search canceled cleared it")

                switch way {
                case "removing": await remove("Sunday", on: screen, of: desk)
                case "undoing": await screen.pressExpected("Undo")
                default: _ = await screen.command("z")
                }
                if way != "removing" { XCTAssertTrue(desk.model.transcript.contains("Sam came"), "\(what): nothing was undone") }
                await screen.settle(0.2)
                let left = desk.clipboardText.trimmingCharacters(in: .whitespaces)
                XCTAssertTrue(left == (theirs ? "a shopping list" : ""), theirs ? "\(what): it took what someone copied since" : "\(what): the older text can still be pasted")

                // What is copied next is the text as it is now, and it stays.
                await screen.pressExpected("Hand off")
                await desk.copy(on: screen)
                await screen.settle(0.2)
                XCTAssertTrue(desk.clipboardText == desk.model.handoffText?.text, "\(what): the text copied afterwards isn't there")
            }
        }
    }

    func testD5_aCopyWithNoPromptIsClearedLikeAnyOther() async {
        for way in ["request", "deleting", "quit", "removing", "undoing"] {
            let desk = Desk()
            let screen = await desk.handOff()
            await screen.choose("No prompt")
            if way == "undoing" { await remove("Sam", on: screen, of: desk); await screen.pressExpected("Hand off") }
            await desk.copy(on: screen)
            XCTAssertTrue(desk.clipboardText.contains("came on Sunday"), "\(way): nothing was copied, so this shows nothing")
            switch way {
            case "request": await screen.pressExpected("Clear clipboard")
            case "deleting": await screen.pressExpected("Delete"); await screen.answer(cancel: false)
            case "quit": _ = await quit(desk, saying: true)
            case "removing": await remove("Sam", on: screen, of: desk)
            default: desk.model.go(to: .transcript); await screen.settle(0.2); await screen.pressExpected("Undo")
            }
            XCTAssertEqual(desk.clipboardText.trimmingCharacters(in: .whitespaces), "", "\(way): the session is still on the clipboard")
        }
    }

    func testD5_clearClipboardStaysWhileTheTextIsThere() async {
        let desk = Desk()
        let screen = await desk.handOff()
        XCTAssertNil(screen.button("Clear clipboard"), "nothing has been copied yet")
        await screen.choose("SOAP")
        await desk.copy(on: screen)
        let copied = desk.clipboardText
        for format in ["DAP", "No prompt", "BIRP", "SOAP", "No prompt"] {
            await screen.choose(format)
            XCTAssertNotNil(screen.button("Clear clipboard"), "it is gone after \(format) was chosen")
            XCTAssertTrue(desk.clipboardText == copied, "choosing \(format) changed the clipboard")
        }
        desk.model.service = .claude
        await screen.settle(0.2)
        XCTAssertNotNil(screen.button("Clear clipboard"), "it is gone after another service was chosen")
        desk.model.go(to: .transcript)
        await screen.settle(0.2)
        desk.model.go(to: .handoff)
        await screen.settle(0.2)
        XCTAssertNotNil(screen.button("Clear clipboard"), "it is gone after a look at the transcript")

        // Quit, thought better of, leaves it too.
        let end = await quit(desk, saying: false)
        if !end.left { XCTAssertTrue(desk.clipboardText == copied, "Cancel on quitting cleared it") } else { await desk.copy(on: screen) }
        await screen.pressExpected("Clear clipboard")
        XCTAssertEqual(desk.clipboardText.trimmingCharacters(in: .whitespaces), "")
        await screen.settle(0.2)
        XCTAssertNil(screen.button("Clear clipboard"), "there is nothing left to clear")
    }

    func testD5_aSessionThatCopiedNothingLeavesTheClipboardAlone() async {
        let desk = Desk()
        desk.clipboard.clearContents(); desk.clipboard.setString("a shopping list", forType: .string)
        let screen = await desk.handOff()
        await screen.settle()
        desk.model.newSession()
        AppDelegate.session = desk.model
        AppDelegate().applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        AppDelegate.session = nil
        XCTAssertEqual(desk.clipboardText, "a shopping list")
    }

    // MARK: D6, D7: to the AI service

    private static let bundleIDs: [AIService: String] = [.chatGPT: "com.openai.chat", .claude: "com.anthropic.claudefordesktop"]
    private static let hosts: [AIService: [String]] = [.chatGPT: ["chatgpt.com", "chat.openai.com"], .claude: ["claude.ai"]]

    func testD6_theServicesAreChatGPTClaudeAndCopyOnly() {
        XCTAssertEqual(AIService.allCases.map(\.name), ["ChatGPT", "Claude", "Copy only"])
        XCTAssertEqual(Desk().model.service, .chatGPT, "ChatGPT first")
    }

    func testD6_copyAndOpenBringsUpTheAppOrElseTheWebsiteWithNothingInTheAddress() async {
        for service in [AIService.chatGPT, .claude] {
            let id = Self.bundleIDs[service]!, app = URL(fileURLWithPath: "/Applications/\(service.rawValue).app")
            let there = Desk()
            there.installed[id] = app
            let screen = await there.handOff()
            there.model.service = service
            await screen.settle()
            XCTAssertNotNil(screen.button("and open \(service.name)"), "the button says where it goes")
            await there.copy(on: screen)
            XCTAssertEqual(there.openedApps, [app], "\(service): its Mac app, when installed")
            XCTAssertEqual(there.openedPages, [])
            XCTAssertEqual(there.heldAtOpening, there.model.handoffText?.text, "\(service): the text is copied before it opens")

            var addresses: [URL] = []
            for lines in [Desk.bob, ["Therapist: Something else.", "Client: Yes, quite different."]] {
                let away = Desk(lines)
                let screen = await away.handOff()
                away.model.service = service
                await screen.settle()
                await away.copy(on: screen)
                XCTAssertEqual(away.openedApps, [])
                XCTAssertEqual(away.openedPages.count, 1, "\(service): its website, when the app isn't installed")
                addresses += away.openedPages
            }
            for address in addresses {
                XCTAssertEqual(address.scheme, "https")
                XCTAssertTrue(Self.hosts[service]!.contains(address.host() ?? ""), address.absoluteString)
                XCTAssertNil(address.query(), "the address carries something")
                XCTAssertNil(address.fragment(), "the address carries something")
                XCTAssertLessThan(address.path().count, 12, "the address carries something")
            }
            XCTAssertEqual(Set(addresses).count, 1, "\(service): the address differs from one session to another")
        }
    }

    /// Copying one client's session while the button names another's is the
    /// mix-up to fear most. So with two of them, from one to the other and
    /// back, the button names the one that is open and copies that one.
    func testD6_theCopyButtonNamesTheSessionItCopies() async throws {
        let desk = Desk()
        for animal in ["heron", "otter"] {
            await desk.another(["Therapist: Hi Bob.", "Client: I saw the \(animal)."])
            desk.now += 3600
        }
        await desk.isKept()
        let m = desk.model!, screen = await desk.screen()
        // macOS puts a narrow space before AM and PM.
        func plain(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        func time(_ session: KeptSession) -> String { plain(session.details.began.formatted(date: .omitted, time: .shortened)) }
        let later = m.recent.sessions[0], earlier = m.recent.sessions[1]
        XCTAssertNotEqual(time(later), time(earlier))
        for (session, other, animal) in [(later, earlier, "otter"), (earlier, later, "heron"), (later, earlier, "otter")] {
            m.open(session.id)
            m.go(to: .handoff)
            for service in AIService.allCases {
                m.service = service
                m.accountIsCovered()
                await screen.settle(0.2)
                let what = "\(animal), \(service.name)"
                let names = screen.buttons.map { plain($0.name) }.filter { $0.hasPrefix("Copy") }
                XCTAssertEqual(names, ["Copy \(time(session)) session" + (service == .copyOnly ? "" : " and open \(service.name)")], what)
                XCTAssertFalse(names.contains { $0.contains(time(other)) }, "\(what): it names the other session")
                desk.clipboard.clearContents()
                await screen.pressExpected("Copy")
                XCTAssertTrue(desk.clipboardText.contains("I saw the \(animal)."), "\(what): it copied another session")
            }
        }
    }

    func testD6_copyOnlyOpensNothing() async {
        let desk = Desk()
        for id in Self.bundleIDs.values { desk.installed[id] = URL(fileURLWithPath: "/Applications/An.app") }
        let screen = await desk.handOff()
        desk.model.service = .copyOnly
        await screen.settle()
        await desk.copy(on: screen)
        XCTAssertEqual(desk.clipboardText, desk.model.handoffText?.text)
        XCTAssertNotEqual(desk.clipboardText, "")
        XCTAssertEqual(desk.openedApps + desk.openedPages, [])
    }

    func testD7_theFirstHandOffToEachServiceAsksAboutItsAccount() async {
        let desk = Desk()
        let screen = await desk.handOff()
        await screen.pressExpected("and open ChatGPT")
        let question = screen.question ?? ""
        XCTAssertTrue(question.contains("BAA") && question.contains("ChatGPT"), "it asks about the BAA, naming the service: “\(question)”")
        XCTAssertEqual(desk.clipboardText, "", "nothing is copied before the answer")
        XCTAssertEqual(desk.openedPages, [], "nothing is opened before the answer")
        await screen.answer(cancel: true)
        XCTAssertEqual(desk.clipboardText, "", "nor after Cancel")
        XCTAssertEqual(desk.openedPages, [])

        await screen.pressExpected("and open ChatGPT")
        XCTAssertNotNil(screen.question, "Cancel isn't a yes: it asks again")
        await screen.answer(cancel: false)
        XCTAssertEqual(desk.clipboardText, desk.model.handoffText?.text)
        XCTAssertEqual(desk.openedPages.count, 1)
        XCTAssertTrue(screen.text.contains("BAA"), "a reminder stays on the screen")

        await screen.pressExpected("and open ChatGPT")
        XCTAssertNil(screen.question, "it asks once for a service")
        desk.model.service = .claude
        await screen.settle()
        await screen.pressExpected("and open Claude")
        XCTAssertTrue(screen.question?.contains("Claude") == true, "and once for the other")
        await screen.answer(cancel: true)

        // The app opened again, with the same settings.
        let again = Desk(defaults: desk.defaults)
        let later = await again.handOff()
        again.model.service = .chatGPT
        await later.settle()
        await later.pressExpected("and open ChatGPT")
        XCTAssertNil(later.question, "the answer is remembered")
        XCTAssertTrue(later.text.contains("BAA"), "the reminder is there without the question")
        again.model.service = .claude
        await later.settle()
        await later.pressExpected("and open Claude")
        XCTAssertNotNil(later.question, "and Cancel is not")
    }

    func testD7_withNoPromptItAsksAllTheSame() async {
        let desk = Desk()
        let screen = await desk.handOff()
        await screen.choose("No prompt")
        XCTAssertTrue(screen.text.contains("BAA"), "the reminder isn't there")
        await screen.pressExpected("and open ChatGPT")
        XCTAssertTrue(screen.question?.contains("BAA") == true, "it doesn't ask about the account")
        await screen.answer(cancel: true)
        XCTAssertEqual(desk.clipboardText, "", "nothing is copied after Cancel")
        await screen.pressExpected("and open ChatGPT")
        await screen.answer(cancel: false)
        XCTAssertEqual(desk.heldAtOpening, desk.model.transcript, "the transcript is copied before it opens")
        XCTAssertEqual(desk.openedPages.count, 1)
        XCTAssertNil(desk.openedPages.first?.query(), "the address carries something")
    }

    // MARK: D9: leaving

    func testD9_aCopyOrAFileCountsAsHandedOffInWhicheverFormat() async throws {
        for way in ["copied", "saved"] {
            for format in Self.choices {
                let desk = Desk(), what = "\(way), \(format)"
                let screen = await desk.handOff(), m = desk.model!
                await screen.choose(format)
                XCTAssertFalse(m.isHandedOff, "\(what): nothing was handed off yet")
                let file = FileManager.default.temporaryDirectory.appending(path: "relay-\(UUID().uuidString).txt")
                defer { try? FileManager.default.removeItem(at: file) }
                if way == "copied" { await desk.copy(on: screen) } else { try m.save(to: file) }
                XCTAssertTrue(m.isHandedOff, what)
                XCTAssertEqual(m.session?.details.handedOff, desk.now, "\(what): when")
                await screen.choose(format == "SOAP" ? "DAP" : "SOAP")
                XCTAssertTrue(m.isHandedOff, "\(what): and looking at another format changes that")
            }
        }
    }

    func testD9_leavingLosesNothingAndDeletingAsksFirst() async throws {
        for step in ["Transcript", "Hand off"] {
            for handedOff in [false, true] {
                let desk = Desk(), what = "\(step)\(handedOff ? ", handed off" : "")"
                let screen = await desk.handOff(), m = desk.model!
                if handedOff { m.service = .copyOnly; m.handOff() }
                if step == "Transcript" { m.go(to: .transcript) }
                await desk.isKept()
                await screen.settle(0.2)
                let id = try XCTUnwrap(m.session?.id), text = m.transcript
                XCTAssertNil(screen.button("New session"), "\(what): it is “Start next session” now")
                await screen.pressExpected("Back to Recent")
                XCTAssertNil(screen.question, "\(what): going back asks, though nothing is lost")
                XCTAssertEqual(m.phase, .recent, what)
                XCTAssertNil(m.session, "\(what): it is still open")
                XCTAssertEqual(m.recent.sessions.map(\.id), [id], "\(what): it isn't kept")

                m.open(id)
                if step == "Hand off" { m.go(to: .handoff) }
                await screen.settle(0.2)
                XCTAssertEqual(m.transcript, text, "\(what): it doesn't come back")
                await screen.pressExpected("Delete")
                XCTAssertNotNil(screen.question, "\(what): Delete doesn't ask")
                await screen.answer(cancel: true)
                XCTAssertEqual(m.session?.id, id, "\(what): Cancel deleted it")
                await screen.pressExpected("Delete")
                await screen.answer(cancel: false)
                XCTAssertEqual(m.phase, .recent, "\(what): deleting it goes back to the list")
                XCTAssertNil(m.removal, what)
                XCTAssertEqual(m.transcript, "", what)
                XCTAssertEqual(m.recent.sessions, [], what)
                XCTAssertEqual(desk.drawer.files, [], "\(what): its file is still there")
            }
        }
    }

    func testD9_startingTheNextSessionLosesNothingAndAsksNothing() async throws {
        for step in ["Transcript", "Hand off"] {
            let desk = Desk()
            let screen = await desk.handOff(), m = desk.model!
            if step == "Transcript" { m.go(to: .transcript) }
            await desk.isKept()
            await screen.settle(0.2)
            let id = try XCTUnwrap(m.session?.id)
            await screen.pressExpected("Start next session")
            XCTAssertNil(screen.question, "\(step): it asks, though nothing is lost")
            await waitUntil("\(step): the next session") { m.phase == .recording }
            XCTAssertEqual(m.recent.sessions.map(\.id), [id], "\(step): the last one isn't kept")
        }
    }

    private func quit(_ desk: Desk, saying yes: Bool) async -> (asked: Int, left: Bool) { await desk.quit(saying: yes) }

    func testD9_quittingAsksWhileThereIsSomethingToLose() async throws {
        let states: [(String, (Desk) async throws -> Void)] = [
            ("recording", { await $0.start() }),
            ("paused", { await $0.start(); $0.model.pause() }),
            ("transcribing", { desk in
                await desk.start()
                desk.call.isSlowToStop = true
                desk.model.stop()
                await waitUntil("the call to be stopping") { desk.call.stops == 1 }
            }),
            ("names being removed", { $0.detector.hold(true); await $0.another() }),
            ("not de-identified", { desk in desk.detector.fail(with: Stopped()); await desk.session() }),
            ("waiting for the model", { $0.files = .absent; await $0.session() }),
            ("not de-identified, and left", { desk in desk.detector.fail(with: Stopped()); await desk.session(); desk.model.newSession() }),
            ("one that can't be saved", { desk in desk.drawer.keys.fail(with: .refused("The keychain is locked.")); await desk.session() }),
        ]
        for (state, reach) in states {
            let desk = Desk()
            try await reach(desk)
            let m = desk.model!, phase = m.phase, transcript = m.transcript, removal = m.removal, stops = desk.call.stops, held = desk.clipboardText
            XCTAssertTrue(phase != .idle || !m.recent.sessions.isEmpty, "\(state): there is no session")

            let stayed = await quit(desk, saying: false)
            XCTAssertEqual(stayed.asked, 1, "\(state): it asks, once")
            XCTAssertFalse(stayed.left, "\(state): Cancel keeps the app open")
            XCTAssertEqual(m.phase, phase, "\(state): and the session where it was")
            XCTAssertEqual(m.transcript, transcript, state)
            XCTAssertEqual(m.removal, removal, state)
            XCTAssertEqual(desk.call.stops, stops, "\(state): and still listening")
            XCTAssertEqual(desk.clipboardText, held, "\(state): and the clipboard as it was")

            // It really goes on: what was being heard still becomes a transcript.
            desk.call.isSlowToStop = false
            desk.detector.hold(false)
            if phase == .recording || phase == .paused { m.stop() }
            await waitUntil("\(state): the transcript, after Cancel") { !m.recent.sessions.isEmpty && m.recent.sessions.allSatisfy { m.recent.state(of: $0) != .removingNames } }
            let isLost = ["not", "waiting", "one"].contains { state.hasPrefix($0) }
            if !isLost { await desk.isKept() }

            // It asks again for as long as there is something to lose, and no longer.
            let left = await quit(desk, saying: true)
            XCTAssertEqual(left.asked, isLost ? 1 : 0, "\(state): the second time")
            XCTAssertTrue(left.left, "\(state): a yes quits")
            XCTAssertFalse(desk.clipboardText.contains("TRANSCRIPT:"), "\(state): the session is still on the clipboard")
        }
    }

    func testD9_quittingAsksNothingWhenThereIsNothingToLose() async throws {
        let states: [(String, (Desk) async throws -> Void)] = [
            ("before a session", { _ in }),
            ("setting up", { $0.model.phase = .checks([Check("Microphone", .failed, "Not allowed.")]) }),
            ("a transcript", { await $0.session(); await $0.isKept() }),
            ("on Hand off", { _ = await $0.handOff(); await $0.isKept() }),
            ("copied", { await $0.copy(on: await $0.handOff()); await $0.isKept() }),
            ("copied, then changed", { desk in
                let screen = await desk.handOff()
                await desk.copy(on: screen)
                await self.remove("Sunday", on: screen, of: desk)
                await desk.isKept()
            }),
            ("saved", { desk in
                _ = await desk.handOff()
                let file = FileManager.default.temporaryDirectory.appending(path: "relay-\(UUID().uuidString).txt")
                defer { try? FileManager.default.removeItem(at: file) }
                try desk.model.save(to: file)
                await desk.isKept()
            }),
            ("a new session", { desk in await desk.session(); await desk.isKept(); desk.model.newSession() }),
        ]
        for (state, reach) in states {
            let desk = Desk()
            try await reach(desk)
            let end = await quit(desk, saying: false)
            XCTAssertEqual(end.asked, 0, "\(state): it asks for nothing")
            XCTAssertTrue(end.left, "\(state): it doesn't quit")
            XCTAssertFalse(desk.clipboardText.contains("TRANSCRIPT:"), "\(state): the session is still on the clipboard")
        }
    }

    func testD9_handedOffCountsUntilTheTranscriptChanges() async throws {
        for way in ["copied", "saved"] {
            let desk = Desk()
            let screen = await desk.handOff(), m = desk.model!
            let file = FileManager.default.temporaryDirectory.appending(path: "relay-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: file) }
            if way == "copied" { await desk.copy(on: screen) } else { try m.save(to: file) }
            m.go(to: .transcript)
            // Looking for a word changes nothing.
            m.removal?.type("Sunday")
            XCTAssertTrue(m.isHandedOff, "\(way): a search counts as a change")
            m.removal?.remove()
            XCTAssertFalse(m.isHandedOff, "\(way), then changed: what was handed off is another text")
            XCTAssertEqual(m.recent.sessions.map { m.recent.state(of: $0) }, [.toHandOff], way)
            m.go(to: .handoff)
            await screen.settle(0.2)
            if way == "copied" { await desk.copy(on: screen) } else { try m.save(to: file) }
            XCTAssertTrue(m.isHandedOff, "\(way) again")
            m.go(to: .transcript)
            m.removal?.undo()
            XCTAssertFalse(m.isHandedOff, "\(way), then undone")
        }
    }

    // MARK: H1: the window closed, and back

    /// While a session is being heard, which the app itself isn't run
    /// through: its clock would come up in the menu bar.
    func testH1_aRecordingGoesOnWithTheWindowClosed() async {
        for state in ["recording", "paused", "transcribing"] {
            let desk = Desk()
            desk.checks = [Check("Microphone", .failed, "Not allowed.")]
            var window: Screen? = await desk.screen()
            await window?.press("Start session")
            let m = desk.model!
            await waitUntil("recording") { m.phase == .recording }
            if state == "paused" { m.pause() }
            if state == "transcribing" { desk.call.isSlowToStop = true; m.stop(); await waitUntil("the call to be stopping") { desk.call.stops == 1 } }
            let phase = m.phase, stops = desk.call.stops
            // Gone, and all its views with it.
            window?.window.contentView = nil
            window = nil
            try? await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertEqual(m.phase, phase, "\(state): closing the window changed it")
            XCTAssertEqual(desk.call.stops, stops, "\(state): closing the window stopped the listening")
            let asked = await quit(desk, saying: false)
            XCTAssertEqual(asked.asked, 1, "\(state): Quit doesn't ask with the window closed")
            XCTAssertFalse(asked.left)

            // A window that opens has the Mac looked over, as the app has it do.
            let back = await desk.screen()
            m.setUpIfNeeded()
            await back.settle(0.3)
            XCTAssertEqual(m.phase, phase, "\(state): it came back on another screen")
            if state != "transcribing" { XCTAssertNotNil(back.button("Stop"), "\(state): it can't be stopped from the window that came back") }
            desk.call.isSlowToStop = false
            m.stop()
            await waitUntil("\(state): its transcript") { m.phase == .transcript && m.removal != nil }
            XCTAssertEqual(m.removal?.transcript.lines.count, 2, "\(state): all of it")
        }
    }

    /// The app's own window, once closed, keeps its views where nothing is on
    /// the screen. So here they really go, and new ones come.
    func testH1_whatTheWindowDoesAsItClosesAndOpensChangesNothing() async throws {
        for state in ["ready", "the transcript", "Hand off, copied"] {
            let desk = Desk()
            desk.checks = [Check("Microphone", .failed, "Not allowed.")]
            let m = desk.model!
            var window: Screen? = await desk.screen()
            // The first launch: the checks come up, and someone goes on from there.
            m.setUpIfNeeded()
            await waitUntil("the checks") { if case .checks = m.phase { true } else { false } }
            m.back()
            if state != "ready" {
                m.show(try await deidentified(Desk.bob, finding: Desk.names))
                m.removal?.type("Sam"); m.removal?.remove(); m.removal?.type("Sunday")
            }
            if state.hasSuffix("copied") { m.go(to: .handoff); m.service = .copyOnly; m.handOff() }
            await window?.settle(0.2)
            XCTAssertEqual(m.phase, state == "ready" ? .idle : state.hasSuffix("copied") ? .handoff : .transcript, "\(state): where it is to begin with")
            let phase = m.phase, removal = m.removal, held = desk.clipboard.string(forType: .string)
            XCTAssertEqual(held != nil, state.hasSuffix("copied"), "\(state): what the clipboard holds to begin with")

            window?.window.contentView = nil
            window = nil
            try? await Task.sleep(nanoseconds: 200_000_000)
            XCTAssertTrue(m.phase == phase && m.removal == removal, "\(state): closing the window changed the session")
            XCTAssertEqual(desk.clipboard.string(forType: .string), held, "\(state): closing the window changed the clipboard")

            let back = await desk.screen()
            m.setUpIfNeeded()
            await back.settle(0.3)
            XCTAssertEqual(m.phase, phase, "\(state): it came back on another screen")
            XCTAssertTrue(m.removal == removal, "\(state): the session isn't as it was")
            XCTAssertEqual(desk.clipboard.string(forType: .string), held, "\(state): the clipboard isn't as it was")
        }
    }

    // MARK: H2: a made-up session

    private static let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/sessions")

    /// Each arrives whole, as if it had been heard, and goes the way of any session.
    func testH2_aMadeUpSessionIsTakenUpAsStopDoes() async throws {
        let sessions = TestSession.all(in: Self.samples)
        XCTAssertEqual(sessions.count, 8)
        for session in sessions {
            let file = try String(contentsOf: session.id, encoding: .utf8)
            let desk = Desk(finding: ["Theo": "FIRST_NAME"])
            let m = desk.model!
            session.load(into: m)
            await waitUntil("\(session.name) to be de-identified") { m.phase == .transcript && m.removal != nil }
            // Its words as de-identifying leaves them; turns of one speaker may have been joined.
            func said(_ text: String) -> [Substring] { text.replacing(#/(?m)^(Therapist|Client): /#, with: "").split(whereSeparator: \.isWhitespace) }
            let expected = said(try await Deidentifier(detector: desk.detector).transcript(file).text), arrived = said(m.transcript)
            let parting = zip(arrived, expected).first { $0 != $1 }.map { "“\($0)”, not “\($1)”" } ?? "\(arrived.count) words, not \(expected.count)"
            XCTAssertTrue(arrived == expected, "\(session.name): it doesn't arrive whole: \(parting)")
            XCTAssertNil(m.silentSide, "\(session.name): both sides were heard")
            m.format = "soap"
            XCTAssertTrue(m.handoffText?.text.contains("\n\(SessionLine.line(minutes: session.minutes))\n") == true, "\(session.name): its length")
            XCTAssertEqual(desk.call.starts, 0, "nothing is listened to")
            await desk.isKept()
            XCTAssertEqual(m.session?.details.seconds, session.minutes * 60, "\(session.name): it is kept like any other")
        }
        // Nor does it get round the model.
        let desk = Desk(files: .absent)
        sessions[0].load(into: desk.model)
        await waitUntil("the transcript") { desk.model.phase == .transcript }
        await assertNothingGetsOut(desk, "without the model")
    }

    func testH2_onlyFromTheReadyScreen() async throws {
        let session = try XCTUnwrap(TestSession.all(in: Self.samples).first)
        let states: [(String, (Desk) async -> Void)] = [
            ("recording", { await $0.start(); let m = $0.model!; await waitUntil("recording") { m.phase == .recording } }),
            ("paused", { await $0.start(); let m = $0.model!; await waitUntil("recording") { m.phase == .recording }; m.pause() }),
            ("a transcript", { await $0.session() }), ("on Hand off", { _ = await $0.handOff() }),
            ("setting up", { $0.model.phase = .checks([Check("Microphone", .failed, "Not allowed.")]) }),
        ]
        for (state, reach) in states {
            let desk = Desk()
            await reach(desk)
            let m = desk.model!, phase = m.phase, transcript = m.transcript, elapsed = m.elapsed
            session.load(into: m)
            try await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertEqual(m.phase, phase, "\(state): it took the session's place")
            XCTAssertEqual(m.transcript, transcript, state)
            XCTAssertEqual(m.elapsed / 60, elapsed / 60, state)
            m.stop()
        }
    }

    // MARK: F: privacy over a whole session

    func testF1_aWholeSessionAsksNothingOfTheNetwork() async {
        URLProtocol.registerClass(NoNetwork.self)
        defer { URLProtocol.unregisterClass(NoNetwork.self) }
        NoNetwork.asked = []
        let desk = Desk()
        let screen = await desk.handOff()
        await desk.copy(on: screen)
        XCTAssertNotEqual(desk.clipboardText, "", "nothing was handed off, so this shows nothing")
        desk.model.newSession()
        XCTAssertEqual(NoNetwork.asked, [])
        XCTAssertEqual(desk.downloads, 0)
    }

    /// What is kept is sealed: its words are in no file that can be read.
    func testF2_aWholeSessionLeavesNothingToReadOnDiskOrInSettings() async throws {
        let began = Date().addingTimeInterval(-1), word = "wobbegong\(Int.random(in: 1000...9999))"
        let desk = Desk(["Therapist: Hi Bob, tell me about the \(word).", "Client: The \(word) is well."])
        let screen = await desk.handOff()
        await desk.copy(on: screen)
        XCTAssertTrue(desk.clipboardText.contains(word), "nothing was handed off, so this shows nothing")
        await desk.isKept()
        XCTAssertEqual(desk.drawer.files.count, 1, "nothing was kept, so this shows less")
        desk.model.newSession()
        XCTAssertFalse(desk.defaults.written.joined().contains(word), "it is in the settings")
        let places = [FileManager.default.temporaryDirectory, URL(fileURLWithPath: FileManager.default.currentDirectoryPath)]
        for place in places {
            let files = FileManager.default.enumerator(at: place, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants])
            for case let file as URL in files ?? FileManager.DirectoryEnumerator() {
                let about = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey])
                guard about?.isRegularFile == true, (about?.contentModificationDate ?? .distantPast) > began, (about?.fileSize ?? 0) < 20_000_000 else { continue }
                if let data = try? Data(contentsOf: file), [Data(word.utf8), word.data(using: .utf16LittleEndian)!].contains(where: { data.range(of: $0) != nil }) { XCTFail("the session is in \(file.path)") }
            }
        }
    }
}

/// Notes how each clipboard was last prepared. A clipboard doesn't say
/// afterwards whether what is on it stays on this Mac, so the call is watched.
enum ClipboardWatch {
    nonisolated(unsafe) private static var prepared: [String: NSPasteboard.ContentsOptions] = [:]
    nonisolated(unsafe) private static var isOn = false

    static func last(for clipboard: NSPasteboard) -> NSPasteboard.ContentsOptions? { prepared[clipboard.name.rawValue] }

    static func start() {
        guard !isOn else { return }
        isOn = true
        let prepare = NSSelectorFromString("prepareForNewContentsWithOptions:"), clear = NSSelectorFromString("clearContents")
        guard let first = class_getInstanceMethod(NSPasteboard.self, prepare), let second = class_getInstanceMethod(NSPasteboard.self, clear) else { return }
        typealias Prepare = @convention(c) (NSPasteboard, Selector, UInt) -> Int
        typealias Clear = @convention(c) (NSPasteboard, Selector) -> Int
        let prepareAsBefore = unsafeBitCast(method_getImplementation(first), to: Prepare.self)
        let clearAsBefore = unsafeBitCast(method_getImplementation(second), to: Clear.self)
        let watchedPrepare: @convention(block) (NSPasteboard, UInt) -> Int = { clipboard, options in
            defer { prepared[clipboard.name.rawValue] = NSPasteboard.ContentsOptions(rawValue: options) }
            return prepareAsBefore(clipboard, prepare, options)
        }
        let watchedClear: @convention(block) (NSPasteboard) -> Int = { clipboard in
            defer { prepared[clipboard.name.rawValue] = [] }
            return clearAsBefore(clipboard, clear)
        }
        method_setImplementation(first, imp_implementationWithBlock(watchedPrepare))
        method_setImplementation(second, imp_implementationWithBlock(watchedClear))
    }
}

/// Answers the question asked on quitting, and hears what macOS is told.
/// No alert is shown and nothing quits.
@MainActor final class QuitWatch {
    private(set) var questions: [String] = []
    /// What each says below its question.
    private(set) var details: [String] = []
    private(set) var replies: [Bool] = []
    private var undo: [() -> Void] = []

    init(yes: Bool) {
        let run: @convention(block) (NSAlert) -> Int = { alert in
            MainActor.assumeIsolated {
                self.questions.append(alert.messageText)
                self.details.append(alert.informativeText)
                // An alert answers with its button's place, counted from 1000.
                let place = alert.buttons.firstIndex { ($0.title.lowercased() == "cancel") != yes }
                XCTAssertNotNil(place, "the question has no \(yes ? "button to quit with" : "Cancel"): \(alert.buttons.map(\.title))")
                return NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + (place ?? 0)
            }
        }
        let reply: @convention(block) (NSApplication, Bool) -> Void = { _, go in MainActor.assumeIsolated { self.replies.append(go) } }
        replace(NSAlert.self, #selector(NSAlert.runModal), with: run)
        replace(NSApplication.self, #selector(NSApplication.reply(toApplicationShouldTerminate:)), with: reply)
    }

    private func replace(_ type: AnyClass, _ selector: Selector, with block: Any) {
        guard let method = class_getInstanceMethod(type, selector) else { return XCTFail("no \(selector)") }
        let old = method_setImplementation(method, imp_implementationWithBlock(block))
        undo.append { method_setImplementation(method, old) }
    }

    func stop() { undo.forEach { $0() }; undo = [] }
}
