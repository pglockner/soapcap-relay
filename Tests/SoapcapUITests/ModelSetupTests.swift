import SoapcapDeidentify
import XCTest
@testable import SoapcapUI

/// The de-identification model's state, with its files' check and its
/// download stood in for: nothing here reads or writes the real model.
@MainActor
final class ModelSetupTests: XCTestCase {
    private let offline = ModelInstallError.download(file: "weights.safetensors", detail: "offline")

    func testAFailedCheckIsDamagedAndAFailedDownloadAgainLeavesItSoWithItsError() async {
        let setup = ModelSetup(download: { [offline] _ in throw offline }, verify: { throw ModelCheckError.damaged(file: "weights.safetensors") },
                               isReady: true)
        await setup.verified()
        XCTAssertEqual(setup.state, .damaged(nil))
        setup.install()
        await waitFor("the download to fail") { if case .damaged(.some) = setup.state { true } else { false } }
        XCTAssertEqual(setup.state, .damaged(offline.localizedDescription))
        // Checking again keeps the error beside the state it left.
        await setup.verified()
        XCTAssertEqual(setup.state, .damaged(offline.localizedDescription))
    }

    func testNoFilesAtAllIsNotSetUpRatherThanDamaged() async {
        let setup = ModelSetup(download: { _ in }, verify: { throw ModelCheckError.missing }, isReady: false)
        await setup.verified()
        XCTAssertEqual(setup.state, .missing)
    }

    func testACheckFailureWhileDeidentifyingIsPassedOnAndTurnsTheSetupDamaged() async {
        let setup = ModelSetup(download: { _ in }, verify: {}, isReady: true)
        let deidentifying = ModelDeidentifying(detector: ScriptedDetector(error: ModelCheckError.damaged(file: "config.json")), setup: setup)
        do {
            _ = try await deidentifying.deidentify("Therapist: hi Bob", kind: .transcript)
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? ModelCheckError, .damaged(file: "config.json"))
        }
        XCTAssertEqual(setup.state, .damaged(nil))
    }
}
