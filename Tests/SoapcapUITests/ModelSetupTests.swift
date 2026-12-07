import SoapcapCore
import SoapcapDeidentify
import XCTest
@testable import SoapcapUI

/// The de-identification model's state, with its files' check, its
/// download and the app's settings stood in for: nothing here reads or
/// writes the real model or the real settings.
@MainActor
final class ModelSetupTests: XCTestCase {
    private let offline = ModelInstallError.download(file: "weights.safetensors", detail: "offline")

    func testAFailedCheckIsDamagedAndAFailedDownloadAgainLeavesItSoWithItsError() async {
        let setup = ModelSetup(download: { [offline] _ in throw offline }, verify: { throw ModelCheckError.damaged(file: "weights.safetensors") },
                               presence: { .complete }, defaults: MemoryDefaults(), delete: {})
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
        let setup = ModelSetup(download: { _ in }, verify: { throw ModelCheckError.missing }, presence: { .absent }, defaults: MemoryDefaults(), delete: {})
        await setup.verified()
        XCTAssertEqual(setup.state, .missing)
    }

    func testACheckFailureWhileDeidentifyingIsPassedOnAndTurnsTheSetupDamaged() async {
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        let deidentifying = ModelDeidentifying(detector: ScriptedDetector(error: ModelCheckError.damaged(file: "config.json")), setup: setup)
        do {
            _ = try await deidentifying.deidentify("Therapist: hi Bob", kind: .transcript)
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? ModelCheckError, .damaged(file: "config.json"))
        }
        XCTAssertEqual(setup.state, .damaged(nil))
    }

    /// Whether the settings say the model was installed.
    private func flag(_ defaults: UserDefaults) -> Bool? {
        defaults.object(forKey: SessionSettings.Key.deidentifyModelInstalled) as? Bool
    }

    func testTheModelCountsAsInstalledOnceDownloadedOrFoundWorkingAndOnlyTheAppsOwn() async {
        // Found missing or damaged, or a download that fails: nothing is written.
        let defaults = MemoryDefaults()
        let failing = ModelSetup(download: { [offline] _ in throw offline }, verify: { throw ModelCheckError.missing },
                                 presence: { .absent }, defaults: defaults, delete: {})
        await failing.verified()
        failing.install()
        await waitFor("the download to fail") { if case .failed = failing.state { true } else { false } }
        let damaged = ModelSetup(download: { _ in }, verify: { throw ModelCheckError.damaged(file: "config.json") },
                                 presence: { .complete }, defaults: defaults, delete: {})
        await damaged.verified()
        XCTAssertNil(flag(defaults))
        XCTAssertFalse(damaged.wasInstalled)

        // A check that finds it working: an install from before this was kept.
        let found = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: defaults, delete: {})
        await found.verified()
        XCTAssertEqual(flag(defaults), true)
        XCTAssertTrue(found.wasInstalled)

        // A download that succeeds.
        let downloads = MemoryDefaults()
        let fresh = ModelSetup(download: { _ in }, verify: {}, presence: { .absent }, defaults: downloads, delete: {})
        fresh.install()
        await waitFor("the model") { fresh.state == .ready }
        XCTAssertEqual(flag(downloads), true)

        // SOAPCAP_DEIDENTIFY_MODEL's folder is used, never counted.
        let elsewhere = MemoryDefaults()
        let other = ModelSetup(download: { _ in }, verify: {}, presence: { .absent }, ownCopy: false, defaults: elsewhere, delete: {})
        other.install()
        await waitFor("the model") { other.state == .ready }
        await other.verified()
        XCTAssertNil(flag(elsewhere))
        XCTAssertFalse(other.wasInstalled)
    }

    func testAQuickLookSeesFilesThatWentButNotADamagedModelMended() {
        var presence = ModelFiles.Presence.complete
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { presence }, defaults: MemoryDefaults(), delete: {})
        presence = .partial
        setup.look()
        XCTAssertEqual(setup.state, .damaged(nil))
        presence = .complete                        // all there again, but not checked
        setup.look()
        XCTAssertEqual(setup.state, .damaged(nil))
        presence = .absent
        setup.look()
        XCTAssertEqual(setup.state, .missing)
    }
}
