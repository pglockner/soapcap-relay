import SoapcapDeidentify
import SoapcapPII
import XCTest

/// What de-identifying hands on, and what it leaves alone. That nothing else
/// can make a de-identified transcript is checked on the built modules, in
/// Checks/source.py.
final class DeidentifyTests: XCTestCase {
    private let roles = Set(SpeakerRole.allCases.map { $0.rawValue.lowercased() } + ["therapist", "client", "clinician"])

    func testC1_theTranscriptIsWhatDeidentifyingLeft() async throws {
        let made = try await deidentified(["Therapist: Hi Bob, call 555-0133-99.", "Client: Bob's fine, in March."], finding: ["Bob": "FIRST_NAME"])
        XCTAssertEqual(made.text, "Therapist: Hi [FIRST_NAME_1], call [ID_NUM_1].\nClient: [FIRST_NAME_1]'s fine, in [DATE_1].")
        XCTAssertEqual(made.lines.map(\.speaker), [.therapist, .client])
        XCTAssertTrue(made.namesFound)
        XCTAssertFalse(made.summary.isEmpty)
    }

    func testC1_aFailingModelGivesNoTranscript() async {
        let detector = WordDetector(["Bob": "FIRST_NAME"])
        detector.fail(with: Stopped())
        do {
            let made = try await Deidentifier(detector: detector).transcript("Therapist: Hi Bob")
            XCTFail("a model that failed still gave “\(made.text)”")
        } catch {}
    }

    /// A label isn't read by the model, so one that isn't a role mustn't
    /// pass for a label.
    func testC6_aNameInTheLabelsPlaceIsNotLeftIn() async throws {
        let made = try await deidentified(["Dana Whitlock: Hi there.", "Client: She said: Dana Whitlock did."],
                                          finding: ["Dana": "FIRST_NAME", "Whitlock": "LAST_NAME"])
        XCTAssertFalse(made.text.isEmpty)
        XCTAssertFalse(made.text.contains("Dana") || made.text.contains("Whitlock"), made.text)
        XCTAssertEqual(made.lines.last?.speaker, .client)
        XCTAssertTrue(made.text.contains("Hi there."), "the words are kept: \(made.text)")
    }

    func testC7_roleWordsAreNotSomeonesOccupation() async throws {
        for role in roles.sorted() {
            for said in [role, role.capitalized, role + "s"] {
                let line = "Client: My \(said) was a plumber once."
                let made = try await deidentified([line], finding: [said: "OCCUPATION", "plumber": "OCCUPATION"])
                XCTAssertEqual(made.text, "Client: My \(said) was a [OCCUPATION_1] once.")
            }
        }
    }

    func testC7_aRealOccupationStillGoes() async throws {
        // One with a role word in it is a real one too.
        for job in ["nurse", "warehouse manager", "massage therapist", "client services manager"] {
            let made = try await deidentified(["Client: I'm a \(job), and my therapist knows."], finding: [job: "OCCUPATION"])
            XCTAssertEqual(made.text, "Client: I'm a [OCCUPATION_1], and my therapist knows.")
        }
    }

    /// The same with the model itself, on words it was seen to take for an
    /// occupation. It only reads the model, wherever SOAPCAP_DEIDENTIFY_MODEL says.
    func testC7_withTheRealModel() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't on this Mac")
        let lines = ["Therapist: As your therapist I'd like to check in. You told Jordan Fitzgerald you work as a plumber?",
                     "Client: Yes, I'm a plumber. My last therapist was a clinician at a clinic, and every client there knew the therapist."]
        let made = try await Deidentifier(detector: OpenMedDetector()).transcript(lines.joined(separator: "\n"))
        for role in ["therapist", "clinician", "client"] {
            let there = lines.joined(separator: "\n").lowercased().components(separatedBy: role).count
            XCTAssertEqual(made.text.lowercased().components(separatedBy: role).count, there, "“\(role)” was replaced: \(made.text)")
        }
        XCTAssertFalse(made.text.contains("plumber"), made.text)
        XCTAssertFalse(made.text.contains("Jordan") || made.text.contains("Fitzgerald"), made.text)
    }
}
