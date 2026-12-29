import SoapcapCore
import XCTest
@testable import SoapcapCapture

/// A side that comes up when it is told to, as macOS's sound system may take
/// its time, and that notes what became of it.
private final class HeldSide: CaptureSide, @unchecked Sendable {
    private let lock = NSLock()
    private var paused = false, wasFinished = false
    private let (gate, opener) = AsyncThrowingStream.makeStream(of: Void.self)
    var isPaused: Bool {
        get { lock.withLock { paused } }
        set { lock.withLock { paused = newValue } }
    }
    var isFinished: Bool { lock.withLock { wasFinished } }

    func comeUp(_ error: Error? = nil) { opener.finish(throwing: error) }
    /// Not to be hurried: Core Audio doesn't hear that it was canceled.
    func start() async throws {
        try await Task.detached { [gate] in for try await _ in gate {} }.value
    }
    func endInput() async {}
    func finish() async -> [Segment] { lock.withLock { wasFinished = true }; return [] }
}

final class CaptureStartTests: XCTestCase {
    private func until(_ what: String, line: UInt = #line, _ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), what, line: line)
    }

    /// Whichever side is up first waits, unheard, for the other.
    func testNeitherSideIsTakenInUntilBothAreUpAndItBegins() async throws {
        for first in ["microphone", "call"] {
            let microphone = HeldSide(), call = HeldSide(), session = CaptureSession()
            let start = Task { try await session.bringUp(microphone: microphone, call: call) }
            (first == "microphone" ? microphone : call).comeUp()
            var waits = session.waits.makeAsyncIterator()
            let said = [await waits.next(), await waits.next()]
            XCTAssertEqual(said, [.microphoneAndCallAudio, first == "microphone" ? .callAudio : .microphone])
            XCTAssertTrue(microphone.isPaused && call.isPaused, "the \(first), up first, is heard while the other isn't up")
            (first == "microphone" ? call : microphone).comeUp()
            try await start.value
            XCTAssertTrue(microphone.isPaused && call.isPaused, "it is heard before the screen says so")
            session.begin()
            XCTAssertFalse(microphone.isPaused || call.isPaused)
        }
    }

    /// Given up while macOS is stuck with one side, the start ends at once.
    /// The side that is up is closed, and the stuck one as soon as it comes up.
    func testACanceledStartLeavesNoSideOpen() async throws {
        let microphone = HeldSide(), call = HeldSide(), session = CaptureSession()
        let start = Task { try await session.bringUp(microphone: microphone, call: call) }
        microphone.comeUp()
        var waits = session.waits.makeAsyncIterator()
        while let wait = await waits.next(), wait != .callAudio {}
        start.cancel()
        let ended = await start.result
        XCTAssertThrowsError(try ended.get()) { XCTAssertTrue($0 is CancellationError) }
        await until("the side that is up stays open") { microphone.isFinished }
        XCTAssertFalse(call.isFinished, "it is closed before it is up, and then runs on")
        call.comeUp()
        await until("the late side stays open") { call.isFinished }
        XCTAssertTrue(microphone.isPaused && call.isPaused, "a side that was given up is taken in")
    }

    /// No microphone: that is said right away, not once the call is up too.
    func testASideThatFailsIsSaidWhileTheOtherIsStuck() async throws {
        let microphone = HeldSide(), call = HeldSide(), session = CaptureSession()
        let start = Task { try await session.bringUp(microphone: microphone, call: call) }
        microphone.comeUp(CaptureError.noMicrophone)
        let ended = await start.result
        XCTAssertThrowsError(try ended.get()) { XCTAssertEqual($0 as? CaptureError, .noMicrophone) }
        call.comeUp()
        await until("the other side stays open") { call.isFinished }
    }
}
