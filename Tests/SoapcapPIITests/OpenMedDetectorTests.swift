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

    func testOneFindingThatLostItsPlaceFailsDeidentifyingAsAWhole() async {
        struct OneLost: PIIDetector {
            func spans(in text: String) async throws -> [Span] {
                try OpenMedDetector.spans(in: text, tokens: standInTokens) { _ in
                    [EntityPrediction(label: "first_name", text: "Jordan", confidence: 0.9, start: 0, end: 6),
                     EntityPrediction(label: "first_name", text: "Dana", confidence: 0.9, start: 90, end: 94)]
                }
            }
        }
        do {
            _ = try await Deidentifier(detector: OneLost()).deidentify("Client: Jordan is here.", kind: .transcript)
            XCTFail("expected a throw")
        } catch {
            XCTAssertTrue(error is UnplacedFinding, "\(error)")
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

    func testATokenTypedInTheTextHidesNoPartOfTheNameAfterIt() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't installed")
        let result = try await Deidentifier(detector: OpenMedDetector())
            .deidentify("Client: [MASK] Maskell asked Dana Whitfield.", kind: .transcript)
        XCTAssertEqual(result.text, "Client: [MASK] [LAST_NAME_1] asked [FIRST_NAME_1] [LAST_NAME_2].")
    }

    func testAWordTooLongToReadTakesNoNameOrAddressWithIt() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't installed")
        let deidentifier = Deidentifier(detector: OpenMedDetector())
        let long = String(repeating: "a", count: 120)
        var wrong: [String] = []
        for (what, text, expected) in [
            ("a name joined to it", "Client: \(long),Dana Whitfield met Kevin Becker.",
             "Client: \(long),[FIRST_NAME_1] [LAST_NAME_1] met [FIRST_NAME_2] [LAST_NAME_2]."),
            ("an address around it", "Client: Visit https://example.com/\(long)/Dana-Whitfield today.",
             "Client: Visit [URL_1] today."),
        ] {
            let result = try await deidentifier.deidentify(text, kind: .transcript).text
            if result != expected { wrong.append("\(what): \(result)") }
        }
        XCTAssertEqual(wrong, [])
    }
}

/// What the real tokenizer does that matters here: it cuts at spaces and
/// punctuation, and gives up on a word with a character it doesn't know (an
/// emoji or Korean, here) or one over 100 letters long.
private func standInTokens(_ text: String) -> [String] {
    var tokens: [String] = [], word = ""
    func end() {
        guard !word.isEmpty else { return }
        let unknown = word.count > 100 || word.unicodeScalars.contains { $0.value > 0x2FFF }
        tokens.append(unknown ? "[UNK]" : word.lowercased())
        word = ""
    }
    for character in text {
        if character.isWhitespace {
            end()
        } else if character.isPunctuation || character.isASCII && !character.isLetter && !character.isNumber {
            end()
            tokens.append(String(character))
        } else {
            word.append(character)
        }
    }
    end()
    return tokens
}

/// The copy the model reads and the addresses found beside it. These need no
/// model, so they run wherever the tests do.
final class LegibleTests: XCTestCase {
    private let long = String(repeating: "a", count: 101)

    func testWhatCannotBeReadIsASpaceAndNothingElseMoves() {
        XCTAssertEqual(Legible.copy(of: "Dana😀Whitfield 한 came.", tokens: standInTokens), "Dana Whitfield   came.")
    }

    /// OpenMedKit gives these tokens no place, so it looked for the start of
    /// the next word inside them.
    func testATokenTypedInTheTextIsReadWithoutItsBrackets() {
        XCTAssertEqual(Legible.copy(of: "[MASK] Maskell [SEP][CLS] [PAD] [sic] [UNK]", tokens: standInTokens),
                       " MASK  Maskell  SEP  CLS   PAD  [sic] [UNK]")
    }

    func testOfAWordTooLongOnlyThePieceThatCannotBeReadIsBlanked() {
        let gone = String(repeating: " ", count: long.count)
        XCTAssertEqual(Legible.copy(of: "\(long),Dana Dana.\(long)—Whitfield", tokens: standInTokens),
                       "\(gone),Dana Dana.\(gone)—Whitfield")
    }

    /// A space inside an address cuts it in two for the patterns that find
    /// addresses, so those are matched in the text as written.
    func testAnAddressWithSomethingBlankedInItIsStillFoundWhole() {
        let url = "https://example.com/\(long)/Dana-Whitfield"
        let email = "dana.\(long)@example.com"
        let emoji = "www.example.com/😀/dana-whitfield"
        let text = "See \(url), \(email) or \(emoji). Not example.org, where nothing was blanked."
        let found = Legible.addresses(in: text, copiedAs: Legible.copy(of: text, tokens: standInTokens))
        XCTAssertEqual(SpanFilter.mergingOverlaps(found).map { "\($0.label) \(text[$0.range])" },
                       ["URL \(url)", "EMAIL \(email)", "URL \(emoji)"])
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
