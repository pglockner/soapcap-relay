import AppKit
import XCTest
@testable import SoapcapUI

/// I14: only one copy of Relay runs at a time. Copies are stood in for by
/// claims on a lock of the test's own; that `main.swift` claims before
/// anything else is read in the source.
@MainActor final class OnlyCopyTests: XCTestCase {
    private var folder: URL!
    private var lock: URL { folder.appending(path: "com.example.relay/open") }
    private var broughtUp = 0

    override func setUp() async throws { folder = FileManager.default.temporaryDirectory.appending(path: "relay-only-\(UUID().uuidString)") }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func copy(another isOpen: Bool) -> OnlyCopy {
        OnlyCopy(lock: lock, other: { isOpen ? { self.broughtUp += 1 } : nil })
    }

    func testI14_aSecondCopySaysSoAndDoesNotGoOn() throws {
        let watch = QuitWatch(yes: true)
        defer { watch.stop() }
        XCTAssertTrue(copy(another: false).claim(), "the only one doesn't open")
        XCTAssertEqual(watch.questions, [], "the only one says something")

        // One that has come as far as macOS knows it, and one that hasn't yet.
        for known in [true, false] {
            XCTAssertFalse(copy(another: known).claim(), "a second copy opens (the first \(known ? "known" : "not known yet") to macOS)")
        }
        XCTAssertEqual(broughtUp, 1, "the one that is open doesn't come up")
        XCTAssertEqual(watch.questions.count, 2, "it goes without a word")
        let said = zip(watch.questions, watch.details).map { "\($0) \($1)" }.first ?? ""
        XCTAssertTrue(said.contains("already open"), said)
        XCTAssertTrue(said.localizedCaseInsensitiveContains("quit"), "it doesn't say what to do: \(said)")
    }

    /// 0.1.0 is in use and holds no lock.
    func testI14_anOlderCopyThatHoldsNoLockCountsToo() {
        let watch = QuitWatch(yes: true)
        defer { watch.stop() }
        XCTAssertFalse(copy(another: true).claim())
        XCTAssertEqual(broughtUp, 1)
        // It has let go of what it held, so that it isn't in the way itself.
        XCTAssertTrue(copy(another: false).claim(), "with the older one gone, none opens")
    }

    func testI14_ofTwoStartedAtTheSameMomentOneStays() throws {
        for _ in 0..<20 {
            let place = folder.appending(path: UUID().uuidString)
            let held = Held()
            DispatchQueue.concurrentPerform(iterations: 8) { _ in held.add(OnlyCopy.hold(place)) }
            XCTAssertEqual(held.count, 1, "of eight at once, so many stay")
        }
    }

    /// Where no lock can be had, Relay opens all the same.
    func testI14_withoutAPlaceForTheLockItStillOpens() throws {
        try Data().write(to: { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); return lock.deletingLastPathComponent() }())
        XCTAssertTrue(copy(another: false).claim())
    }

    private final class Held: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [OnlyCopy.Hold] = []
        func add(_ hold: OnlyCopy.Hold?) { lock.withLock { if let hold { all.append(hold) } } }
        var count: Int { lock.withLock { all.count } }
    }
}
