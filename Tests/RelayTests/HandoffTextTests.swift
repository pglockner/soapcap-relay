import SoapcapDeidentify
import SoapcapNote
import XCTest

/// The text that is handed over: its instructions, its session line and its
/// transcript, compared with saved examples.
final class HandoffTextTests: XCTestCase {
    private func text(_ format: NoteFormat, minutes: Int = 4, silent: SpeakerRole? = nil) async throws -> String {
        let lines = try fixture("sessions/02-explicit-observation-4min.txt").split(separator: "\n").map(String.init)
        let transcript = try await deidentified(lines, finding: ["Lindqvist & Cole": "ORGANIZATION"])
        return HandoffText(format: format, transcript: transcript, minutes: minutes, silent: silent).text
    }

    /// Where two texts part, so that a failure says more than that they do.
    private func compare(_ found: String, _ saved: String, _ what: String, line: UInt = #line) {
        guard found != saved else { return }
        let a = found.components(separatedBy: "\n"), b = saved.components(separatedBy: "\n")
        let i = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(a.count, b.count)
        XCTFail("\(what) differs from the saved example at line \(i + 1): “\(i < a.count ? a[i] : "(ended)")”, not “\(i < b.count ? b[i] : "(ended)")”", line: line)
    }

    func testD2_theTextIsTheSavedExampleInEachFormat() async throws {
        for format in NoteFormat.allCases {
            compare(try await text(format), try fixture("handoff/\(format.rawValue).txt"), format.rawValue)
        }
    }

    func testD2_theSessionLineFollowsTheLength() async throws {
        for (minutes, line) in [(53, "53 minutes, telehealth"), (1, "1 minute, telehealth"), (0, "under 1 minute, telehealth")] {
            let text = try await text(.soap, minutes: minutes)
            XCTAssertTrue(text.contains("\n\(line)\n"), "no line “\(line)”")
        }
    }

    /// That the saved ones are Soapcap's but for two rules is seen in Checks/source.py.
    func testE1_dapAndBirpAreTheSavedPrompts() async throws {
        for format in [NoteFormat.dap, .birp] {
            let instructions = try fixture("prompts/\(format.rawValue).md").trimmingCharacters(in: .newlines)
            let text = try await text(format)
            XCTAssertTrue(text.hasPrefix(instructions + "\n"), "\(format.rawValue) doesn't begin with the saved prompt, unchanged")
        }
    }

    func testE1_soapIsOnePromptWithAllFourSections() async throws {
        let text = try await text(.soap)
        let places = ["SUBJECTIVE:", "OBJECTIVE:", "ASSESSMENT:", "PLAN:"].map { text.range(of: "\n\($0)\n")?.lowerBound }
        XCTAssertFalse(places.contains(nil), "a section is missing from the SOAP prompt")
        XCTAssertEqual(places.compactMap { $0 }, places.compactMap { $0 }.sorted(), "the sections are out of order")
        XCTAssertEqual(text.components(separatedBy: "TRANSCRIPT:\n").count, 2, "the transcript is there once: one prompt, not two")
    }

    func testE2_theSoapInstructionsAreTheApprovedDraft() async throws {
        let instructions = try fixture("prompts/soap.md").trimmingCharacters(in: .newlines)
        let text = try await text(.soap)
        XCTAssertTrue(text.hasPrefix(instructions + "\n"), "the SOAP prompt isn't soap.md, unchanged")
    }

    /// Only that something about the silent side is added, where the AI will
    /// take it as an instruction, and that nothing else is.
    func testD3_aSilentSidesSectionsAreLeftToTheClinician() async throws {
        for format in NoteFormat.allCases {
            let usual = try await text(format)
            for silent in [SpeakerRole.client, .therapist] {
                let text = try await text(format, silent: silent)
                let lead = usual.commonPrefix(with: text), rest = text.dropFirst(lead.count)
                let tail = String(rest.reversed()).commonPrefix(with: String(usual.dropFirst(lead.count).reversed()))
                let added = rest.dropLast(tail.count).lowercased()
                XCTAssertEqual(lead.count + tail.count, usual.count, "\(format): the usual text is all still there")
                XCTAssertTrue(added.contains(silent.rawValue.lowercased()), "\(format): what is added doesn't name the \(silent.rawValue): “\(added)”")
                XCTAssertTrue(added.contains("clinician"), "\(format): what is added doesn't leave it to the clinician: “\(added)”")
                let transcript = try XCTUnwrap(text.range(of: "\nTRANSCRIPT:\n"), "\(format): no transcript")
                XCTAssertLessThan(lead.endIndex, transcript.lowerBound, "\(format): it is added among the session's words")
            }
        }
    }

    func testG3_theTextOfAnHourIsReadyWithinASecond() async throws {
        let transcript = try await deidentified(try fixture("sessions/08-full-session-60min.txt").split(separator: "\n").map(String.init))
        let began = Date()
        let text = HandoffText(format: .soap, transcript: transcript, minutes: 60).text
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
        XCTAssertGreaterThan(text.count, 33_000, "that isn't the whole hour")
    }
}
