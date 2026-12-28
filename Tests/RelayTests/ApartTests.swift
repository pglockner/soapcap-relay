import SoapcapCore
import SoapcapDeidentify
import XCTest
@testable import SoapcapUI

/// A2: nothing here touches Soapcap, tried on a stand-in Library folder with
/// a made-up Soapcap in it. The real one is watched by check.sh.
@MainActor final class ApartTests: XCTestCase {
    private var root: URL!
    private var library: URL { root.appending(path: "Library") }
    private var systemCache: URL { root.appending(path: "C") }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "relay-apart-\(UUID().uuidString)")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private static let soapcaps = ["Library/Application Support/Soapcap/deidentify-model/weights.safetensors", "Library/Application Support/Soapcap/note-models/a-model.gguf",
                                   "Library/Application Support/Soapcap/note-models/an-old-model.gguf",
                                   "Library/Caches/com.jukenzie.soapcap/Cache.db", "Library/HTTPStorages/com.jukenzie.soapcap/httpstorages.sqlite",
                                   "Library/Saved Application State/com.jukenzie.soapcap.savedState/windows.plist", "Library/Preferences/com.jukenzie.soapcap.plist",
                                   "C/com.jukenzie.soapcap/com.apple.metal/functions.data"]
    private static let relays = ["Library/Application Support/Soapcap Relay/deidentify-model/weights.safetensors", "Library/Caches/com.jukenzie.soapcap-relay/Cache.db",
                                 "C/com.jukenzie.soapcap-relay/com.apple.metal/functions.data"]

    private func write(_ paths: [String]) throws {
        for path in paths {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("made up".utf8).write(to: url)
        }
    }
    private func missing(_ paths: [String]) -> [String] { paths.filter { !FileManager.default.fileExists(atPath: root.appending(path: $0).path) } }

    /// As it is made in the app, with only the places it works on stood in
    /// for: the names in them are its own.
    private func uninstaller(_ dropped: @escaping (String) -> Void = { _ in }) -> Uninstaller {
        let u = Uninstaller(bundleID: AppIdentity(of: bare()).bundleID, library: library, app: root.appending(path: "Relay-stand-in"), systemCache: systemCache,
                            deleteKey: {}, dropSettings: dropped, resetPermissions: dropped)
        return u
    }

    /// A copy with no Info.plist to say who it is.
    private func bare() -> Bundle {
        let folder = root.appending(path: "bare")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return Bundle(url: folder) ?? .main
    }

    func testA1_withoutAnInfoPlistItIsStillRelay() {
        XCTAssertNil(bare().bundleIdentifier)
        XCTAssertEqual(AppIdentity(of: bare()), .released)
        XCTAssertEqual(AppIdentity.released.bundleID, "com.jukenzie.soapcap-relay", "settings and the key go by it")
    }

    /// 0.1.0 is in use: what it downloaded has to be found where it put it.
    func testA1_itsFolderIsItsOwn() {
        XCTAssertTrue(AppIdentity.released.support.path.hasSuffix("/Library/Application Support/Soapcap Relay"), AppIdentity.released.support.path)
        XCTAssertEqual(ModelFiles.ownDirectory.path, AppIdentity.current.support.appending(path: "deidentify-model").path)
        XCTAssertEqual(uninstaller().models.path, library.appending(path: "Application Support/Soapcap Relay").path)
    }

    /// Uninstalling a trial build must not cost the released app its key,
    /// its transcripts or its model.
    func testA1_aTrialBuildHasAFolderOfItsOwn() {
        let trial = AppIdentity(bundleID: "com.jukenzie.soapcap-relay.trial")
        XCTAssertNotEqual(trial.folder, AppIdentity.released.folder)
        XCTAssertFalse(trial.support.path.hasPrefix(AppIdentity.released.support.path + "/"), "it is inside the other's")
        let uninstaller = Uninstaller(bundleID: trial.bundleID, library: library, app: root, systemCache: systemCache, deleteKey: {}, dropSettings: { _ in }, resetPermissions: { _ in })
        XCTAssertEqual(uninstaller.models.lastPathComponent, trial.folder)
        XCTAssertEqual(uninstaller.places.filter { place in Self.relays.contains { root.appending(path: $0).path.hasPrefix(place.path + "/") } }, [], "places of the released app's")
    }

    func testA2_uninstallingLeavesSoapcapAlone() throws {
        try write(Self.soapcaps + Self.relays)
        var dropped: [String] = []
        let uninstaller = uninstaller { dropped.append($0) }
        XCTAssertEqual(uninstaller.places.filter { place in Self.soapcaps.contains { root.appending(path: $0).path.hasPrefix(place.path + "/") } }, [], "places of Soapcap's")
        uninstaller.removeData()
        uninstaller.forget()
        XCTAssertEqual(missing(Self.soapcaps), [], "uninstalling took these of Soapcap's")
        XCTAssertEqual(missing(Self.relays), Self.relays, "and left these of its own")
        XCTAssertEqual(Set(dropped), ["com.jukenzie.soapcap-relay"], "whose settings and permissions are dropped")
    }

    func testA2_launchingLeavesSoapcapAlone() throws {
        try write(Self.soapcaps + Self.relays)
        let delegate = AppDelegate()
        delegate.uninstaller = uninstaller()
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        XCTAssertEqual(missing(Self.soapcaps), [], "launching took these of Soapcap's")
        XCTAssertEqual(missing([Self.relays[0]]), [], "launching took its own model")
    }

    func testA2_removingTheModelLeavesSoapcapsAlone() {
        XCTAssertFalse(ModelFiles.ownDirectory.path.contains("/Soapcap/"), ModelFiles.ownDirectory.path)
    }
}
