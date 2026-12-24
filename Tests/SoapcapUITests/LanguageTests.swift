import AppKit
import SoapcapCore
import XCTest
@testable import SoapcapUI

/// Relay transcribes English only: de-identifying has not been tested in
/// anything else, so another language would only look de-identified.
@MainActor
final class LanguageTests: XCTestCase {
    /// Written as Apple's list is, a few of its English entries among others.
    private let supported = ["de_DE", "en_AU", "en_GB", "en_US", "fr_FR"].map(Locale.init(identifier:))

    func testOnlyASupportedEnglishIsEverTranscribedOrShown() {
        let cases: [(stored: String, mac: String, used: String, shown: String)] = [
            ("", "en_GB", "en-GB", ""),
            ("", "en_US@rg=dezzzz", "en-US", ""),       // US English, German formats
            ("", "de_DE", "en-US", "en-US"),
            ("", "en_DE", "en-US", "en-US"),            // an English Apple doesn't have
            ("en-AU", "de_DE", "en-AU", "en-AU"),
            ("de-DE", "en_GB", "en-GB", ""),
            ("de-DE", "de_DE", "en-US", "en-US"),
            ("en-DE", "en_GB", "en-GB", ""),
        ]
        var wrong: [String] = []
        for c in cases {
            let mac = Locale(identifier: c.mac)
            let used = SessionSettings.transcription(asked: c.stored.isEmpty ? mac : Locale(identifier: c.stored),
                                                     mac: mac, supported: supported).identifier
            let shown = SessionSettings.languageChoice(stored: c.stored, mac: mac, supported: supported)
            if used != c.used || shown != c.shown {
                wrong.append("stored “\(c.stored)” on a \(c.mac) Mac: transcribes \(used), shows “\(shown)”")
            }
        }
        XCTAssertEqual(wrong, [])
    }

    func testASavedGermanChoiceNeverReachesTheRecognizer() async {
        let defaults = MemoryDefaults()
        defaults.set("de-DE", forKey: SessionSettings.Key.language)
        let capture = FakeCapture()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        let m = SessionModel(pasteboard: pasteboard, makeCapture: { capture }, settings: SessionSettings(defaults: defaults),
                             deidentifying: FakeDeidentifier(), setup: setup, checks: { [] })
        m.start()
        await waitFor("recording") { m.phase == .recording }
        XCTAssertTrue(capture.started.locale.hasPrefix("en-"), "capture was started with “\(capture.started.locale)”")
        m.newSession()
    }
}
