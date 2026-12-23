import SoapcapCore
import XCTest
@testable import SoapcapUI

@MainActor
final class TestSessionTests: XCTestCase {
    private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../..").standardized

    /// Lines close in time and alike in words are taken for an echo and
    /// dropped. A made-up session has to arrive whole, with both sides heard.
    func testEveryWordOfEachSessionArrives() throws {
        let sessions = ["Tests/RelayTests/Fixtures/sessions", "Assets/test-sessions"]
            .flatMap { TestSession.all(in: repository.appending(path: $0)) }
        XCTAssertEqual(sessions.count, 9)
        XCTAssertEqual(sessions.last?.name, "Names to catch")
        for session in sessions {
            // With no model the transcript stays as it was heard.
            let none = FakeDeidentifier()
            none.availability = .unready(why: "", fix: nil)
            let m = SessionModel(settings: SessionSettings(defaults: MemoryDefaults()), deidentifying: none, checks: { [] })
            session.load(into: m)
            XCTAssertEqual(words(m.transcript), words(try String(contentsOf: session.id, encoding: .utf8)), session.name)
            XCTAssertNil(m.silentSide, session.name)
            XCTAssertEqual(m.elapsed, session.minutes * 60, session.name)
        }
    }

    /// The words said, whoever said them: lines of one speaker are joined.
    private func words(_ transcript: String) -> [String] {
        transcript.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0 != "Therapist:" && $0 != "Client:" }
    }
}
