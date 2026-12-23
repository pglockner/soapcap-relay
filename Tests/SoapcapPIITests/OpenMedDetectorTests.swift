import XCTest
import OpenMedKit
import SoapcapDeidentify
@testable import SoapcapPII

/// Runs the real model, so it is skipped on a Mac where the model isn't installed.
final class OpenMedDetectorTests: XCTestCase {
    func testTheModelRemovesANameAndAPhoneNumberButNotTheSpeakerLabel() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't installed")
        let result = try await Deidentifier(detector: OpenMedDetector())
            .deidentify("Jordan: My name is Jordan Fitzgerald — call me on 555-0199.", kind: .transcript)
        XCTAssertEqual(result.text, "Jordan: My name is [FIRST_NAME_1] [LAST_NAME_1] — call me on [PHONE_1].")
    }

    func testAFolderWithoutTheModelIsAnErrorNotAnEmptyResult() async {
        let empty = FileManager.default.temporaryDirectory.appending(path: "no-model-\(UUID().uuidString)")
        do {
            _ = try await OpenMedDetector(directory: empty).spans(in: "My name is Jordan.")
            XCTFail("expected a throw")
        } catch {}
    }

    /// A damaged copy can load and pass names through, so the files are
    /// checked first. Runs without the model: these six never load.
    func testFilesThatFailTheirChecksumAreRefusedBeforeTheModelLoads() async throws {
        let junk = FileManager.default.temporaryDirectory.appending(path: "junk-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: junk, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: junk) }
        for file in ModelFiles.pinned { try Data("not the model".utf8).write(to: junk.appending(path: file.name)) }
        do {
            _ = try await OpenMedDetector(directory: junk).spans(in: "My name is Jordan.")
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? ModelCheckError, .damaged(file: "config.json"))
        }
    }

    /// Leaving such a finding out would hand off what it found.
    func testAFindingThatCannotBePlacedIsAFailureNotSomethingToSkip() throws {
        let text = "My name is Jordan."
        func finding(_ start: Int, _ end: Int) -> EntityPrediction {
            EntityPrediction(label: "first_name", text: "Jordan", confidence: 0.9, start: start, end: end)
        }
        XCTAssertEqual(String(text[try OpenMedDetector.span(finding(11, 17), in: text).range]), "Jordan")
        for (start, end) in [(11, 11), (18, 18), (11, 24), (-1, 4)] {
            XCTAssertThrowsError(try OpenMedDetector.span(finding(start, end), in: text), "\(start)..<\(end)")
        }
    }

    /// The tokenizer gives up on a word over 100 letters long, and says
    /// [UNK]. Where the text has those very letters further on, the search
    /// for them jumped there, past every name between.
    func testAWordTooLongToReadHidesNoNameAfterIt() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't installed")
        let long = String(repeating: "ha", count: 60)
        let result = try await Deidentifier(detector: OpenMedDetector())
            .deidentify("Client: \(long). Then Kevin Becker met Dana Whitfield. [UNK]", kind: .transcript)
        XCTAssertEqual(result.text, "Client: \(long). Then [FIRST_NAME_1] [LAST_NAME_1] met [FIRST_NAME_2] [LAST_NAME_2]. [UNK]")
    }
}

/// The samples in Samples/deidentify, which the passes were not chosen on.
/// Runs the real model, so it is skipped where the model isn't installed.
final class HeldOutSampleTests: XCTestCase {
    func testEverythingListedForRemovalIsGone() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't installed")
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Samples/deidentify")
        let samples = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "txt" }
        XCTAssertFalse(samples.isEmpty)
        let deidentifier = Deidentifier(detector: OpenMedDetector())
        for sample in samples {
            let text = try String(contentsOf: sample, encoding: .utf8).trimmingCharacters(in: .newlines)
            let result = try await deidentifier.deidentify(text, kind: .transcript).text
            XCTAssertEqual(result.split(separator: "\n").count, text.split(separator: "\n").count)
            let listed = try String(contentsOf: sample.deletingPathExtension().appendingPathExtension("remove"), encoding: .utf8)
            for line in listed.split(separator: "\n") where !line.hasPrefix("? ") {
                let wholeWord = try NSRegularExpression(pattern: #"(?<!\w)"# + NSRegularExpression.escapedPattern(for: String(line)) + #"(?!\w)"#)
                XCTAssertNil(wholeWord.firstMatch(in: result, range: NSRange(result.startIndex..., in: result)),
                             "\(sample.lastPathComponent) still contains \(line)")
            }
        }
    }
}
