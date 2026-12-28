import XCTest
@testable import SoapcapUI

final class UninstallerTests: XCTestCase {
    private var library: URL!
    private var systemCache: URL { library.deletingLastPathComponent().appending(path: "C") }

    override func setUp() {
        library = FileManager.default.temporaryDirectory.appending(path: "soapcap-uninstall-tests-\(UUID().uuidString)/Library")
    }

    private func uninstaller() -> Uninstaller {
        Uninstaller(bundleID: "test.soapcap", library: library, app: library.appending(path: "Soapcap.app"), systemCache: systemCache, deleteKey: {})
    }

    override func tearDown() { try? FileManager.default.removeItem(at: library.deletingLastPathComponent()) }

    private func write(_ path: String, bytes: Int = 10) throws -> URL {
        let url = library.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
        return url
    }

    func testItRemovesWhatTheAppPutThereAndNothingElse() throws {
        let uninstaller = uninstaller()
        XCTAssertEqual(uninstaller.leftovers, [])
        XCTAssertEqual(uninstaller.bytes, 0)

        let config = try write("Application Support/test.soapcap/deidentify-model/config.json", bytes: 3000)
        let pii = try write("Application Support/test.soapcap/deidentify-model/weights.safetensors", bytes: 500)
        let cache = try write("Caches/test.soapcap/Cache.db", bytes: 40)
        let state = try write("Saved Application State/test.soapcap.savedState/windows.plist", bytes: 2)
        let compiled = try write("../C/test.soapcap/com.apple.metal/functions.data", bytes: 7)
        // Not the app's: another app's support folder, and other apps' caches.
        let others = [try write("Application Support/com.example.other/blob"), try write("Caches/com.example.other/Cache.db"),
                      try write("../C/com.example.other/com.apple.metal/functions.data")]

        XCTAssertEqual(uninstaller.leftovers.count, 4)
        XCTAssertEqual(uninstaller.bytes, 3500, "the size shown is the model's alone")
        XCTAssertTrue(uninstaller.summary.contains("then moves Soapcap Relay to the Trash"))
        XCTAssertEqual(uninstaller.removeData(), Uninstaller.Left())
        for gone in [config, pii, cache, state, compiled] { XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path), gone.path) }
        for kept in others { XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path), kept.path) }
        XCTAssertEqual(uninstaller.leftovers, [])
    }

    func testRemovingTheCacheTakesAllOfItAndNothingElse() throws {
        let uninstaller = uninstaller()
        uninstaller.removeCache()       // nothing there yet: no harm done

        // What a version that cached what it fetched left behind.
        let cached = [try write("Caches/test.soapcap/Cache.db"), try write("Caches/test.soapcap/Cache.db-wal"),
                      try write("Caches/test.soapcap/fsCachedData/reply")]
        let kept = [try write("Application Support/test.soapcap/deidentify-model/weights.safetensors"), try write("Caches/com.example.other/Cache.db")]

        uninstaller.removeCache()
        for gone in cached { XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path), gone.path) }
        for there in kept { XCTAssertTrue(FileManager.default.fileExists(atPath: there.path), there.path) }
    }
}
