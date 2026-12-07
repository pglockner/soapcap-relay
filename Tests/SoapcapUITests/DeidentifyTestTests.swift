import SoapcapCore
import SoapcapDeidentify
import XCTest
@testable import SoapcapUI

/// The Test de-identification button, through the app's own de-identifying
/// with a scripted detector: nothing here reads the real model.
@MainActor
final class DeidentifyTestTests: XCTestCase {
    private struct Broken: Error, LocalizedError { var errorDescription: String? { "The model stopped." } }

    /// The verdict a detector earns, and the setup's state after it.
    private func verdict(_ detector: ScriptedDetector) async -> (DeidentifyTest.State, ModelSetup.State) {
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        let test = DeidentifyTest(deidentifying: ModelDeidentifying(detector: detector, setup: setup))
        test.start()
        XCTAssertFalse(test.canStart)
        await waitFor("a verdict") { test.state != .running }
        return (test.state, setup.state)
    }

    func testOnlyBothNamesGoneWithTheSentenceKeptIsGood() async {
        let good = await verdict(ScriptedDetector(words: ["Jordan": "FIRST_NAME", "Fitzgerald": "LAST_NAME"]))
        XCTAssertEqual(good.0, .good)
        let nameLeft = await verdict(ScriptedDetector(words: ["Jordan": "FIRST_NAME"]))
        XCTAssertEqual(nameLeft.0, .missedName)
        let sentenceEaten = await verdict(ScriptedDetector(words: ["My name is Jordan Fitzgerald": "OTHER"]))
        XCTAssertEqual(sentenceEaten.0, .missedName)
        // A Problem is the test's verdict only: the model stays ready to use.
        XCTAssertEqual(nameLeft.1, .ready)
        let broken = await verdict(ScriptedDetector(error: Broken()))
        XCTAssertEqual(broken.0, .failed("The model stopped."))
        XCTAssertEqual(broken.1, .ready)
    }

    func testFilesThatFailTheirCheckAreNoVerdictButADamagedModel() async {
        let (test, setup) = await verdict(ScriptedDetector(error: ModelCheckError.damaged(file: "weights.safetensors")))
        XCTAssertEqual(test, .idle)
        XCTAssertEqual(setup, .damaged(nil))
    }

    func testAProblemLeavesDeidentifyAvailableAndNoTestRunsWhileRecording() async {
        let settings = SessionSettings(defaults: MemoryDefaults())
        settings.deidentify = false
        let scratch = NSPasteboard.withUniqueName()
        defer { scratch.releaseGlobally() }
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture(hello) }, settings: settings, drafting: FakeDrafter(),
                             deidentifying: FakeDeidentifier())
        m.deidentifyTest.start()
        await waitFor("a verdict") { m.deidentifyTest.state != .running }
        XCTAssertEqual(m.deidentifyTest.state, .missedName)      // the stand-in only replaces "Bob"
        XCTAssertTrue(m.canDeidentify)
        m.start()
        await waitFor("recording") { m.phase == .recording }
        XCTAssertFalse(m.deidentifyTest.canStart)
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertTrue(m.deidentifyTest.canStart)
    }
}
