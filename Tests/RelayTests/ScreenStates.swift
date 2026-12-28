import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
import SoapcapNote
import SoapcapPII
import SwiftUI
import XCTest
@testable import SoapcapUI

/// Every screen and state the pictures show and the VoiceOver check reads.
/// `check.sh --pictures` draws them; the approved mockup is what they are
/// compared with.
@MainActor enum ScreenState: String, CaseIterable {
    case bar, readyToStart = "ready", readyWithoutModel = "ready-without-model", startWarning = "start-warning"
    case setup, setupWithoutModel = "setup-without-model"
    case recording, paused, working, error
    case transcript, wordPicked = "transcript-word-picked", phrasePicked = "transcript-phrase-with-offer"
    case searchFound = "transcript-search", searchInside = "transcript-search-inside-words", searchNothing = "transcript-search-nothing"
    case joinedWord = "transcript-joined-word-offered", otherWriting = "transcript-written-another-way", manyOffers = "transcript-more-than-four-offers"
    case removed = "transcript-removed", noNames = "transcript-no-names", notDeidentified = "transcript-not-deidentified"
    case downloading = "transcript-model-downloading", deleteAsked = "transcript-delete-question", removingNames = "transcript-removing-names"
    case handoff, handoffClaude = "handoff-claude", handoffCopyOnly = "handoff-copy-only", handoffDAP = "handoff-dap", handoffNoPrompt = "handoff-no-prompt"
    case accountAsked = "handoff-account-question", copied = "handoff-copied", silentSide = "handoff-silent-side", silentNoPrompt = "handoff-silent-side-no-prompt"
    case settings, help, betaNotice = "beta-notice", acknowledgements, reportAProblem = "report-a-problem"

    var hasControls: Bool { ![.working, .bar].contains(self) }

    private static let session = ["Therapist: Hi Bob, how have you been since our last session?",
                                  "Client: Honestly, a hard week. Castlebridge Analytics moved the deadline again, and Sam was away.",
                                  "Therapist: That's a lot at once. What did Castlebridge ask of you?",
                                  "Client: To have it all done by Sunday. Sundays were meant to be ours, mine and Sam's.",
                                  "Therapist: How did you tell them?", "Client: I didn't, really."]

    /// The screen in this state, made by going through a session to it.
    func screen(size: NSSize = Screen.smallest, dark: Bool = false) async -> Screen {
        let long = (0..<30).map { "\($0 % 2 == 0 ? "Therapist" : "Client"): and then the week went on much as it had before" }
        let desk: Desk = switch self {
        case .readyWithoutModel, .startWarning, .setupWithoutModel: Desk(files: .absent, wasInstalled: false)
        case .notDeidentified, .downloading: Desk(Self.session, files: .partial)
        case .noNames: Desk(long)
        case .joinedWord: Desk(["Therapist: How is Smith?", "Client: Smith is fine. Pat Smith-Jones wrote from smith@fakemail.example."])
        case .otherWriting: Desk(["Therapist: How is Mc Donald?", "Client: Mc Donald is fine. We met at Mc-Donald's."])
        case .manyOffers: Desk(["Client: Castleford, Castlebridge, Castleton, Newcastle, Castlerock and Castlemaine."])
        case .silentSide, .silentNoPrompt: Desk(["Therapist: Hi Bob, can you hear me?"])
        default: Desk(Self.session)
        }
        let m = desk.model!
        func show(_ view: some View) async -> Screen {
            let screen = Screen(view.environmentObject(m).defaultAppStorage(desk.defaults).environment(\.colorScheme, dark ? .dark : .light), size: size, dark: dark)
            await screen.settle(0.2)
            return screen
        }
        let window = { await show(ContentView()) }

        switch self {
        case .bar:
            return await show(StageBar(stage: .transcript, canGo: { $0 != .record }, go: { _ in }))
        case .readyToStart, .readyWithoutModel:
            return await window()
        case .startWarning:
            let screen = await window()
            await screen.press("Start session")
            return screen
        case .setup, .setupWithoutModel:
            m.phase = .checks([Check("Microphone", .ok, "Allowed."), Check("Call audio", self == .setup ? .failed : .ok, "Not asked for yet.",
                                                                          fix: self == .setup ? Check.Fix(label: "Allow", action: .askForCallAudio) : nil),
                               ModelSetup.check(state: desk.setup.state)])
            return await window()
        case .recording, .paused:
            m.start()
            for _ in 0..<50 where m.phase != .recording { try? await Task.sleep(nanoseconds: 20_000_000) }
            desk.now += 754
            m.tick()
            for line in [LiveLine(speaker: "Therapist", text: "How has your sleep been?", isFinal: true), LiveLine(speaker: "Client", text: "Better, mostly", isFinal: false)] { desk.call.hear(line) }
            for _ in 0..<50 where m.liveLines.count < 2 { try? await Task.sleep(nanoseconds: 20_000_000) }
            if self == .paused { m.pause() }
            return await window()
        case .removingNames:
            desk.detector.hold(true)
            await desk.reach()
            return await window()
        case .working:
            m.phase = .working("De-identifying the transcript…")
            return await window()
        case .error:
            m.phase = .error("No speech was captured.")
            return await window()
        case .settings:
            return await show(SettingsView(session: m))
        case .help:
            return await show(HelpView())
        case .betaNotice:
            return await show(BetaNoticeView(version: "0.1.0") {})
        case .acknowledgements:
            return await show(AcknowledgementsView())
        case .reportAProblem:
            return await show(ProblemReportView())
        default:
            break
        }

        await desk.reach()
        let screen = await window()
        switch self {
        case .wordPicked, .phrasePicked:
            if let first = place("Castlebridge", in: m), let last = place("Analytics", in: m) {
                m.removal?.click(first)
                if self == .phrasePicked { m.removal?.click(last, shift: true) }
            }
        case .searchFound: m.removal?.type("Sunday")
        case .searchInside, .manyOffers: m.removal?.type("Castle")
        case .joinedWord: m.removal?.type("Smith")
        case .otherWriting: m.removal?.type("McDonald")
        case .searchNothing: m.removal?.type("Priya")
        case .removed: m.removal?.type("Sam"); m.removal?.remove()
        case .downloading: desk.stall(); await screen.press("download")
        case .deleteAsked: await screen.press("Delete")
        case .handoff, .handoffClaude, .handoffCopyOnly, .handoffDAP, .handoffNoPrompt, .accountAsked, .copied, .silentSide, .silentNoPrompt:
            await screen.press("Hand off")
            if self == .handoffClaude { m.service = .claude }
            if self == .handoffCopyOnly { m.service = .copyOnly }
            if self == .handoffDAP { m.format = "dap" }
            if self == .handoffNoPrompt || self == .silentNoPrompt { await screen.choose("No prompt") }
            if self == .accountAsked { await screen.pressExpected("and open") }
            if self == .copied { await screen.press("Copy"); await screen.answer(cancel: false) }
        default: break
        }
        await screen.settle(0.2)
        return screen
    }

    private func place(_ word: String, in m: SessionModel) -> Removal.Place? {
        guard let r = m.removal else { return nil }
        for turn in r.transcript.lines.indices {
            if let piece = r.pieces(ofTurn: turn).firstIndex(where: { $0.kind == .word && $0.text.hasPrefix(word) }) { return .init(turn: turn, piece: piece) }
        }
        return nil
    }
}

/// Draws every state to a PNG file in the folder RELAY_PICTURES names, light
/// and dark, small and large. Skipped otherwise.
@MainActor final class Pictures: XCTestCase {
    func testDrawEveryState() async throws {
        guard let folder = ProcessInfo.processInfo.environment["RELAY_PICTURES"] else { throw XCTSkip("RELAY_PICTURES names no folder") }
        // "1/4" is the second of four shares, for four of these at once.
        let share = (ProcessInfo.processInfo.environment["RELAY_SHARE"] ?? "0/1").split(separator: "/").compactMap { Int($0) }
        for (i, state) in ScreenState.allCases.enumerated() where i % share[1] == share[0] {
            for dark in [false, true] {
                for (size, name) in [(Screen.smallest, "small"), (Screen.large, "large")] {
                    let screen = await state.screen(size: size, dark: dark)
                    let png = try XCTUnwrap(screen.picture()?.representation(using: .png, properties: [:]), state.rawValue)
                    try png.write(to: URL(fileURLWithPath: folder).appending(path: "\(state.rawValue)-\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }
}

/// Writes the hand-off text of the made-up session RELAY_SESSION numbers, in
/// each note format, made as the app makes it and de-identified by the real model,
/// to the folder RELAY_NOTES names. check.sh --notes sends them to Claude.
/// Skipped otherwise.
final class Notes: XCTestCase {
    func testWriteTheHandoffTexts() async throws {
        let asked = ProcessInfo.processInfo.environment
        guard let folder = asked["RELAY_NOTES"], let session = asked["RELAY_SESSION"] else { throw XCTSkip("RELAY_NOTES and RELAY_SESSION aren't set") }
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't installed")
        let sessions = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/sessions")
        for file in try FileManager.default.contentsOfDirectory(at: sessions, includingPropertiesForKeys: nil) where file.lastPathComponent.hasPrefix(session) {
            let transcript = try await Deidentifier(detector: OpenMedDetector()).transcript(try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines))
            let minutes = try XCTUnwrap(file.deletingPathExtension().lastPathComponent.firstMatch(of: #/(\d+)min$/#).flatMap { Int($0.1) })
            // No prompt asks for no note, so there is none to read.
            for format in NoteFormat.allCases {
                let text = HandoffText(format: format, transcript: transcript, minutes: minutes).text
                let name = "\(file.lastPathComponent.prefix(2))-\(format.rawValue).txt"
                try Data(text.utf8).write(to: URL(fileURLWithPath: folder).appending(path: name))
            }
        }
    }
}
