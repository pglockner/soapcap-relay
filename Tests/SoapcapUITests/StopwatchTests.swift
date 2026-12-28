import XCTest
@testable import SoapcapUI

final class StopwatchTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    func testTheClockStandsStillWhilePausedAndKnowsHowLongThePauseWas() {
        var watch = Stopwatch()
        XCTAssertEqual(watch.seconds(at: at(5)), 0)                  // not started
        watch.run(at: at(0))
        XCTAssertEqual(watch.seconds(at: at(90)), 90)
        XCTAssertEqual(watch.pause(at: at(100)), 100)
        XCTAssertEqual(watch.seconds(at: at(400)), 100)              // still while paused
        XCTAssertEqual(watch.endPause(at: at(400)), 300)
        XCTAssertNil(watch.endPause(at: at(401)))                    // only once
        watch.run(at: at(400))
        XCTAssertEqual(watch.seconds(at: at(460)), 160)
        XCTAssertEqual(watch.halt(at: at(470)), 170)
        XCTAssertEqual(watch.seconds(at: at(9999)), 170)
    }

    func testAClockSetBackLosesOnlyTheTimeSinceTheLastLook() {
        var watch = Stopwatch()
        watch.run(at: at(0))
        XCTAssertEqual(watch.seconds(at: at(600)), 600)
        XCTAssertEqual(watch.seconds(at: at(300)), 600)              // set back by five minutes
        XCTAssertEqual(watch.seconds(at: at(360)), 660)
        XCTAssertEqual(watch.pause(at: at(100)), 660)                // and again, just before a pause
        XCTAssertEqual(watch.endPause(at: at(40)), 0)                // and during it
        watch.run(at: at(40))
        XCTAssertEqual(watch.halt(at: at(50)), 670)
    }

    func testStoppingWhilePausedCountsNothingMore() {
        var watch = Stopwatch()
        watch.run(at: at(0))
        _ = watch.pause(at: at(60))
        XCTAssertEqual(watch.endPause(at: at(120)), 60)
        XCTAssertEqual(watch.halt(at: at(120)), 60)
    }
}
