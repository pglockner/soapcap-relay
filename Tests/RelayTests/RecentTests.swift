import CryptoKit
import SoapcapCore
import SoapcapDeidentify
import SoapcapPII
import SwiftUI
import XCTest
@testable import SoapcapCapture
@testable import SoapcapUI

/// Section I: sessions that are kept once they have stopped, under whatever
/// screens show them. The call, the model, the clock, the keychain and the
/// folder are stand-ins.
@MainActor final class RecentTests: XCTestCase {
    private let day: TimeInterval = 86_400
    private static let second = ["Therapist: Hi Bob, did you get to Marrakesh?", "Client: No. Zebulon was ill."]

    private func pause(_ seconds: Double = 0.1) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// The transcripts there are, oldest first.
    private func texts(_ desk: Desk) -> [String] { desk.model.recent.sessions.reversed().map { $0.transcript?.text ?? $0.heard } }

    private func ids(_ desk: Desk) -> Set<UUID> { Set(desk.model.recent.sessions.map(\.id)) }

    /// Hands off one of them as it is done: opened, copied, and left.
    private func handOff(_ id: UUID, _ desk: Desk, line: UInt = #line) {
        let m = desk.model!
        m.service = .copyOnly
        m.open(id)
        m.go(to: .handoff)
        m.handOff()
        XCTAssertTrue(m.isHandedOff, "it wasn't handed off", line: line)
        m.newSession()
    }

    // MARK: I1: the next session

    func testI1_theNextSessionStartsWhileNamesAreStillBeingRemoved() async throws {
        let desk = Desk()
        let m = desk.model!
        desk.detector.hold(true)
        await desk.another()
        let first = try XCTUnwrap(m.session?.id)
        XCTAssertEqual(m.recent.sessions.map { m.recent.state(of: $0) }, [.removingNames])
        XCTAssertNil(m.handoffText)
        XCTAssertTrue(m.canStart, "the next session has to wait for the last one's names")

        // Straight from the transcript.
        desk.call.segments = FakeCall.segments(Self.second)
        m.start()
        await waitUntil("the next session") { m.phase == .recording }
        desk.now += 30
        m.tick()
        desk.call.hear(LiveLine(speaker: "Client", text: "Zebulon was", isFinal: false))
        await waitUntil("what it hears") { m.liveLines.count == 1 }
        let screen = await desk.screen()
        let before = screen.text

        desk.detector.hold(false)
        await waitUntil("the first one's names to be out") { m.recent.sessions.first?.transcript != nil }
        await desk.isKept()
        await screen.settle(0.2)
        XCTAssertEqual(m.phase, .recording, "it took the session being heard off the screen")
        XCTAssertNil(m.session)
        XCTAssertNil(m.removal, "a transcript is open during a recording")
        XCTAssertEqual(m.elapsed, 30)
        XCTAssertEqual(screen.text, before, "it changed what is on the screen")
        XCTAssertEqual(desk.call.stops, 1, "it stopped the listening")

        desk.now += 90
        m.stop()
        await waitUntil("its own transcript") { m.phase == .transcript && m.removal != nil }
        XCTAssertNotEqual(m.session?.id, first)
        XCTAssertEqual(m.session?.details.seconds, 120)
        XCTAssertEqual(texts(desk), ["Therapist: Hi [FIRST_NAME_1], how was the week with Sam?\nClient: Fine. Sam came on Sunday, and [FIRST_NAME_1]'s sister too.",
                                     "Therapist: Hi [FIRST_NAME_1], did you get to Marrakesh?\nClient: No. Zebulon was ill."], "each has its own words, the newest first")
        XCTAssertFalse(desk.call.overlapped)
    }

    func testI1_twoCapturesNeverOverlap() async {
        let desk = Desk()
        let m = desk.model!
        m.start()
        await waitUntil("recording") { m.phase == .recording }
        // Given up while the call takes its time to end, and begun again at once.
        desk.call.isSlowToStop = true
        m.newSession()
        await waitUntil("the call to be stopping") { desk.call.stops == 1 }
        m.start()
        await pause(0.2)
        XCTAssertEqual(desk.call.starts, 1, "the next one listens before the last has ended")
        XCTAssertNotEqual(m.phase, .recording)
        desk.call.isSlowToStop = false
        await waitUntil("the next session, once it has") { m.phase == .recording }
        XCTAssertEqual(desk.call.starts, 2)

        // Nor is there a way to start while one is heard or transcribed.
        desk.call.isSlowToStop = true
        for state in ["recording", "transcribing"] {
            if state == "transcribing" { m.stop(); await waitUntil("the call to be stopping") { desk.call.stops == 2 } }
            XCTAssertFalse(m.canStart, state)
            m.start()
            await pause()
            XCTAssertEqual(desk.call.starts, 2, state)
        }
        desk.call.isSlowToStop = false
        await waitUntil("its transcript") { m.phase == .transcript }
        XCTAssertFalse(desk.call.overlapped)
    }

    func testI1_bothSidesEndBeforeEitherIsTranscribed() async {
        final class Log: @unchecked Sendable {
            private let lock = NSLock()
            private var all: [String] = []
            var lines: [String] { lock.withLock { all } }
            func add(_ line: String) { lock.withLock { all.append(line) } }
        }
        final class Side: CaptureSide, @unchecked Sendable {
            let name: String, log: Log
            var isPaused = false
            init(_ name: String, _ log: Log) { self.name = name; self.log = log }
            func endInput() async {
                try? await Task.sleep(nanoseconds: 20_000_000)
                log.add("end")
            }
            func finish() async -> [Segment] {
                log.add("finish")
                return [Segment(speaker: name, start: 0, end: 1, id: 1, text: "hi")]
            }
        }
        let log = Log()
        let segments = await CaptureSession(sides: [Side("Therapist", log), Side("Client", log)]).stop()
        XCTAssertEqual(log.lines, ["end", "end", "finish", "finish"], "one side is still heard while the other is transcribed")
        XCTAssertEqual(segments.map(\.speaker), ["Therapist", "Client"], "both sides come back")
    }

    func testI1_namesAreRemovedOneSessionAtATimeInOrder() async {
        let desk = Desk()
        let m = desk.model!
        desk.detector.hold(true)
        for word in ["Alder", "Birch", "Cedar"] { await desk.another(["Therapist: \(word), then?", "Client: Bob knows \(word)."]) }
        await pause()
        XCTAssertEqual(m.recent.sessions.map { m.recent.state(of: $0) }, [.removingNames, .removingNames, .removingNames])
        desk.detector.hold(false)
        await desk.isKept()
        XCTAssertEqual(desk.detector.atOnce, 1, "the model reads more than one at once")
        let order = desk.detector.texts.compactMap { read in ["Alder", "Birch", "Cedar"].first { read.contains($0) } }
        XCTAssertEqual(order.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }, ["Alder", "Birch", "Cedar"], "in the order they stopped")
        XCTAssertFalse(texts(desk).joined().contains("Bob"))
    }

    // MARK: I2: what is kept

    func testI2_aFileHoldsWhatItShouldAndNothingElse() async throws {
        let desk = Desk(["Therapist: Hi Bob, how is Sam?", "Client: Sam met Quillon in Marrakesh."], now: Date())
        let m = desk.model!, began = desk.now
        m.start()
        await waitUntil("recording") { m.phase == .recording }
        desk.now += 60
        m.pause()
        desk.now += 30
        m.resume()
        desk.now += 120
        m.stop()
        await waitUntil("the transcript") { m.phase == .transcript && m.removal != nil }
        let id = try XCTUnwrap(m.session?.id)
        m.recent.addTag("Zebra crossing", to: id)
        m.removal?.type("Quillon"); m.removal?.remove()
        m.removal?.type("Sam"); m.removal?.remove(); m.removal?.undo()
        m.removal?.type("Marrakesh")
        m.go(to: .handoff); m.service = .copyOnly; m.handOff()
        await desk.isKept()

        let file = try XCTUnwrap(desk.drawer.files.first)
        XCTAssertEqual(desk.drawer.files.count, 1)
        XCTAssertNotNil(UUID(uuidString: file.deletingPathExtension().lastPathComponent), "its name says something: \(file.lastPathComponent)")
        let raw = try Data(contentsOf: file)
        let held = try desk.drawer.contents(of: file)
        let all = String(decoding: try JSONSerialization.data(withJSONObject: held), as: UTF8.self)
        // Two or three letters turn up in sealed bytes by chance now and then.
        for word in ["how is", "Marrakesh", "Therapist", "Zebra crossing", "FIRST_NAME", "REMOVED"] {
            XCTAssertTrue(all.contains(word), "it doesn't hold “\(word)”, so this shows nothing")
            XCTAssertNil(raw.range(of: Data(word.utf8)), "“\(word)” can be read in the file")
        }
        for word in ["Bob", "Quillon"] { XCTAssertFalse(all.contains(word), "“\(word)” is in the file, though it was taken out") }
        XCTAssertEqual(Set(held.keys), ["transcript", "details"])
        XCTAssertEqual(Set((held["transcript"] as? [String: Any] ?? [:]).keys), ["lines", "summary", "namesFound"])
        let details = Set((held["details"] as? [String: Any] ?? [:]).keys)
        XCTAssertTrue(details.isSubset(of: ["began", "stopped", "seconds", "lineTimes", "pauses", "silentSide", "oneSidedNotice", "tags", "handedOff"]), "\(details)")

        let kept = try XCTUnwrap(m.session?.details)
        XCTAssertEqual(kept.began, began)
        XCTAssertEqual(kept.stopped, desk.now)
        XCTAssertEqual(kept.seconds, 180)
        XCTAssertEqual(kept.pauses, [SessionPause(at: 60, length: 30)])
    }

    func testI2_itIsWrittenOnceTheNamesAreOutAndNotBefore() async {
        let desk = Desk()
        desk.detector.hold(true)
        await desk.another()
        await pause(0.2)
        XCTAssertEqual(desk.drawer.files, [], "it is on the disk with its names in")
        XCTAssertNotEqual(desk.model.session?.heard, "")
        desk.detector.hold(false)
        await desk.isKept()
        XCTAssertEqual(desk.model.session?.heard, "", "what was heard is still in memory")
        XCTAssertEqual(desk.drawer.files.count, 1)
    }

    /// Straight after the change, not at some later time: Relay may be quit.
    func testI2_theFileFollowsEachRemovalUndoAndTag() async throws {
        let desk = Desk()
        await desk.another()
        await desk.isKept()
        let m = desk.model!, id = try XCTUnwrap(m.session?.id)
        func words() throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: try desk.drawer.contents(of: try XCTUnwrap(desk.drawer.files.first))), as: UTF8.self) }
        XCTAssertTrue(try words().contains("Sam"))
        m.removal?.type("Sam"); m.removal?.remove()
        XCTAssertFalse(try words().contains("Sam"), "a word removed by hand is still on the disk")
        m.removal?.undo()
        XCTAssertTrue(try words().contains("Sam"))
        m.recent.addTag("Intake", to: id)
        XCTAssertTrue(try words().contains("Intake"))
        m.recent.removeTag("Intake", from: id)
        XCTAssertFalse(try words().contains("Intake"))
        XCTAssertEqual(desk.drawer.files.count, 1)
    }

    private func refuseNewFiles(_ refuse: Bool, _ desk: Desk) throws { try deny("add_file", refuse, desk) }

    private func deny(_ right: String, _ deny: Bool, _ desk: Desk) throws {
        let chmod = try Process.run(URL(filePath: "/bin/chmod"), arguments: [deny ? "+a" : "-a", "everyone deny \(right)", desk.drawer.folder.path])
        chmod.waitUntilExit()
        XCTAssertEqual(chmod.terminationStatus, 0)
    }

    /// As on a full disk: a file can be deleted, and none can be written.
    func testI2_aRemovedWordGoesFromTheDiskEvenIfNothingCanBeWritten() async throws {
        let desk = Desk()
        await desk.another()
        await desk.isKept()
        try refuseNewFiles(true, desk)
        let m = desk.model!
        m.removal?.type("Sam"); m.removal?.remove()
        XCTAssertEqual(desk.drawer.files, [], "the file with the removed word is still there")
        XCTAssertEqual(kinds(desk), [.notWritten])
        XCTAssertTrue(m.wouldLoseSession, "quitting doesn't ask")
        try refuseNewFiles(false, desk)
        m.recent.sweep()
        XCTAssertEqual(desk.drawer.files.count, 1)
        XCTAssertFalse(m.wouldLoseSession)
    }

    /// Putting a word back takes nothing out of the file, so it is still good.
    func testI2_undoThatCannotBeWrittenLeavesTheFile() async throws {
        let desk = Desk()
        await desk.another()
        await desk.isKept()
        let m = desk.model!
        m.removal?.type("Sam"); m.removal?.remove()
        let file = try XCTUnwrap(desk.drawer.files.first), before = try Data(contentsOf: file)
        try refuseNewFiles(true, desk)
        m.removal?.undo()
        XCTAssertEqual(try? Data(contentsOf: file), before, "the file is gone, and with it the transcript")
        XCTAssertEqual(quitQuestion(desk)?.asks.contains("lose 1 transcript"), false, "it is still kept but for the last change")
        try refuseNewFiles(false, desk)
        m.recent.sweep()
        XCTAssertTrue("\(try desk.drawer.contents(of: file))".contains("Sam"))
        XCTAssertNil(quitQuestion(desk))
    }

    /// But not while the file still has another word that was removed.
    func testI2_undoDoesNotSaveAFileWithAnotherRemovedWord() async throws {
        let desk = Desk()
        await desk.another()
        await desk.isKept()
        let m = desk.model!
        // Neither written nor deleted.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: desk.drawer.folder.path)
        for word in ["Sam", "Sunday"] { m.removal?.type(word); m.removal?.remove() }
        m.removal?.undo()
        m.recent.addTag("Intake", to: try XCTUnwrap(m.session?.id))
        XCTAssertEqual(desk.drawer.files.count, 1)
        // Now it can be deleted.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: desk.drawer.folder.path)
        try refuseNewFiles(true, desk)
        m.recent.sweep()
        XCTAssertEqual(desk.drawer.files, [], "the file with the removed word is still there")
        m.removal?.undo()
        XCTAssertEqual(quitQuestion(desk)?.asks.contains("lose 1 transcript"), true, "nothing of it is on the disk")
    }

    func testI2_nobodyElseOnThisMacCanLookIntoTheFolder() async throws {
        let desk = Desk()
        await desk.sessions(1)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: desk.drawer.folder.path)[.posixPermissions] as? Int, 0o700)
    }

    func testI2_openedAgainItIsAsItWasLeftButForUndo() async throws {
        let desk = Desk(["Therapist: Hi Bob, how is Sam?", "Client: Sam met Quillon. Quillon was well."], now: Date())
        await desk.another()
        let m = desk.model!
        await waitUntil("the names to be out") { m.removal != nil }
        let id = try XCTUnwrap(m.session?.id)
        m.recent.addTag("Intake", to: id)
        for word in ["Sam", "Quillon"] { m.removal?.type(word); m.removal?.remove() }
        m.go(to: .handoff); m.service = .copyOnly; m.handOff()
        await desk.isKept()
        let text = m.transcript, details = m.session?.details, handoff = m.handoffText?.text

        for way in ["left and opened", "after a new launch"] {
            if way == "after a new launch" { await desk.reopen() } else { desk.model.newSession() }
            let m = desk.model!
            XCTAssertEqual(m.phase, .idle, "\(way): Relay opens on it by itself")
            XCTAssertEqual(m.recent.sessions.map(\.id), [id], way)
            m.open(id)
            XCTAssertEqual(m.phase, .transcript, way)
            XCTAssertEqual(m.transcript, text, way)
            XCTAssertEqual(m.session?.details, details, way)
            XCTAssertEqual(m.handoffText?.text, handoff, "\(way): what would be handed off is another text")
            XCTAssertTrue(m.isHandedOff, way)
            XCTAssertEqual(m.removal?.canUndo, false, "\(way): what was removed is still held")
            XCTAssertEqual(m.removal?.removedCount, 4, "\(way): how many were removed")
            XCTAssertEqual(m.summary?.contains("4 more by you"), true, way)
        }
        let again = desk.model!
        again.removal?.type("well"); again.removal?.remove()
        XCTAssertTrue(again.transcript.contains("[REMOVED_2] was [REMOVED_3]."), "it takes a number used before: \(again.transcript)")
        XCTAssertEqual(again.removal?.removedCount, 5)
        again.removal?.undo()
        XCTAssertEqual(again.transcript, text)
    }

    /// A file as the first version that kept transcripts wrote it, with
    /// everything a session can have. Every later one has to open it. If this
    /// fails after a change to what is kept, mend the reading, not the file.
    func testI2_aFileOfTheFirstVersionIsStillOpened() async throws {
        let stopped = Date(timeIntervalSince1970: 1_798_900_000), id = "0B5E55ED-0000-4000-8000-000000000001"
        let drawer = Drawer()
        drawer.keys.put(SymmetricKey(data: Data(0..<32)))
        try FileManager.default.createDirectory(at: drawer.folder, withIntermediateDirectories: true)
        let kept = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/kept/format-1.sealed")
        try FileManager.default.copyItem(at: kept, to: drawer.folder.appending(path: "\(id).sealed"))
        let desk = Desk(drawer: drawer, now: stopped + 3600)
        await desk.model.recent.load()
        XCTAssertEqual(kinds(desk), [])
        let session = try XCTUnwrap(desk.model.recent.sessions.first, "it can't be opened")
        XCTAssertEqual(session.id.uuidString, id)
        XCTAssertEqual(session.transcript?.text, "Therapist: Hi [FIRST_NAME_1], how is [REMOVED_1]?\nTherapist: Take your time.")
        XCTAssertEqual(session.transcript?.summary, "1 identifying detail replaced (first name)")
        XCTAssertEqual(session.transcript?.namesFound, true)
        XCTAssertEqual(session.details, KeptSession.Details(
            began: stopped - 3000, stopped: stopped, seconds: 2880, lineTimes: [3, 65], pauses: [SessionPause(at: 40, length: 120)], silentSide: .client,
            oneSidedNotice: "Nothing was heard from the client.", tags: ["Intake", "Evening"], handedOff: stopped + 600))
        XCTAssertTrue(session.isStored)
    }

    /// What a later version adds isn't in a file of this one's: whatever has
    /// a value to begin with may be missing.
    func testI2_whatAFileDoesNotSayIsAsItBegins() async throws {
        struct Fewest: Encodable { let began, stopped: Date; let seconds: Int }
        let desk = Desk(now: Date(timeIntervalSince1970: 1_798_900_000)), began = desk.now - 3000, stopped = desk.now
        let files = SealedFiles(folder: desk.drawer.folder, keys: desk.drawer.keys)
        await files.unlock(toWrite: true)
        try files.save(try await deidentified(["Client: Fine."]), Fewest(began: began, stopped: stopped, seconds: 2880), as: UUID())
        await desk.reopen()
        XCTAssertEqual(kinds(desk), [], "it is taken for damaged")
        XCTAssertEqual(desk.model.recent.sessions.first?.details, KeptSession.Details(began: began, stopped: stopped, seconds: 2880))
    }

    // MARK: I3: seven days

    /// Back after a break: what went that was never handed off is said once,
    /// in Recent, until it has been read.
    func testI3_whatWentWithoutEverBeingHandedOffIsSaid() async throws {
        let desk = Desk(now: Date())
        await desk.sessions(4)
        desk.model.newSession()
        handOff(desk.model.recent.sessions[3].id, desk)
        desk.model.recent.addTag("Intake", to: desk.model.recent.sessions[0].id)
        desk.model.delete(desk.model.recent.sessions[2].id)
        XCTAssertEqual(desk.model.recent.missed, 0, "one deleted by hand counts")
        await desk.isKept()

        desk.now += 8 * day
        // It outlasts a look that didn't go as far as Recent.
        for launch in 1...2 {
            await desk.reopen()
            XCTAssertEqual(desk.model.recent.sessions, [])
            XCTAssertEqual(desk.model.recent.missed, 2, "launch \(launch): two of four weren't handed off or deleted by hand")
        }
        XCTAssertEqual(kinds(desk), [], "it isn't trouble")
        desk.model.showRecent()
        let screen = await desk.screen()
        let line = screen.text.split(separator: "\n").first { $0.contains("handed off") && $0.contains("2 ") }.map(String.init) ?? ""
        XCTAssertTrue(line.contains("deleted") && line.contains("7 days"), "Recent doesn't say so: \(screen.text)")
        XCTAssertFalse(screen.text.contains("Intake"), "a tag is still known")
        await screen.pressExpected("Dismiss")
        XCTAssertEqual(desk.model.recent.missed, 0)
        XCTAssertFalse(screen.text.contains(line), "it is still there")
        await desk.reopen()
        XCTAssertEqual(desk.model.recent.missed, 0, "it is back after it was read")
    }

    /// Whoever is back from a break may record before looking at the list.
    func testI3_whatWentIsStillSaidOnceTheNextOneIsKept() async throws {
        let desk = Desk(now: Date())
        await desk.sessions(1)
        desk.now += 8 * day
        XCTAssertEqual(desk.model.recent.missed, 0)
        desk.model.newSession()     // it was open until now
        XCTAssertEqual(desk.model.recent.missed, 1)
        await desk.another()
        await desk.isKept()
        XCTAssertEqual(desk.model.recent.missed, 1, "it is gone before anyone saw it")
        await desk.reopen()
        XCTAssertEqual(desk.model.recent.missed, 1)
        desk.model.showRecent()
        let screen = await desk.screen()
        XCTAssertTrue(screen.text.contains("1 transcript you hadn’t handed off was deleted after 7 days."), screen.text)
        await screen.pressExpected("Dismiss")
        XCTAssertEqual(desk.model.recent.missed, 0)
        XCTAssertEqual(desk.model.recent.sessions.count, 1)
    }

    /// One whose names are still in it isn't encrypted, or on the disk at all.
    func testF3_theListClaimsNothingThatIsUntrueOfAnEntry() async throws {
        let desk = Desk()
        await desk.sessions(1)
        desk.detector.fail(with: Stopped())
        await desk.another()
        let m = desk.model!
        await waitUntil("it to fail") { m.recent.sessions.first.map { m.recent.state(of: $0) } == .namesLeft }
        for deletesHandedOff in [false, true] {
            desk.defaults.set(deletesHandedOff, forKey: SessionSettings.Key.deletesHandedOff)
            m.showRecent()
            let said = await desk.screen().text
            XCTAssertTrue(said.contains("Names not removed"), "the entry isn't there, so this shows nothing: \(said)")
            XCTAssertFalse(said.contains("Names removed"), said)
            XCTAssertTrue(said.contains("encrypted"), said)
            XCTAssertTrue(said.contains("If Relay is closed then"), said)
        }
    }

    func testI3_everyTranscriptGoesSevenDaysAfterStop() async throws {
        for handedOff in [false, true] {
            for when in ["at launch", "while Relay runs", "as the Mac wakes"] {
                let what = "\(when)\(handedOff ? ", handed off" : "")"
                let desk = Desk(now: Date())
                desk.lookEvery = when == "while Relay runs" ? 0.05 : 600
                await desk.reopen()
                await desk.sessions(2)
                desk.model.newSession()
                let first = desk.model.recent.sessions[1], second = desk.model.recent.sessions[0]
                if handedOff { handOff(first.id, desk) }
                XCTAssertEqual(desk.model.recent.goes(first), first.details.stopped + 7 * day, what)

                func look() async {
                    switch when {
                    case "at launch": await desk.reopen()
                    case "while Relay runs": await pause(0.3)
                    default: NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil); await pause()
                    }
                }
                desk.now = first.details.stopped + 7 * day - 1
                await look()
                XCTAssertEqual(ids(desk), [first.id, second.id], "\(what): it goes too soon")
                desk.now += 1
                await look()
                XCTAssertEqual(ids(desk), [second.id], "\(what): it is still there")
                XCTAssertEqual(desk.drawer.files.count, 1, "\(what): its file is still there")
            }
        }
    }

    func testI3_theOneOnTheScreenGoesWhenItIsLeft() async throws {
        for way in ["a new session", "the next session started", "another opened"] {
            let desk = Desk(now: Date())
            await desk.sessions(2)
            let m = desk.model!, old = m.recent.sessions[1], new = m.recent.sessions[0]
            m.open(old.id)
            let text = m.transcript
            desk.now = old.details.stopped + 7 * day + 60
            m.recent.sweep()
            XCTAssertEqual(m.phase, .transcript, "\(way): it was taken off the screen")
            XCTAssertEqual(m.transcript, text, way)
            // Its other step, and the checks, aren't leaving it.
            m.go(to: .handoff)
            m.recent.sweep()
            XCTAssertNotNil(m.handoffText, way)
            switch way {
            case "a new session": m.newSession()
            case "the next session started": m.start()
            default: m.open(new.id)
            }
            XCTAssertEqual(ids(desk), [new.id], "\(way): it is still there")
            XCTAssertEqual(desk.drawer.files.count, 1, way)
        }
    }

    /// One whose names are still in it is as old as any other.
    func testI3_oneInMemoryGoesToo() async {
        let desk = Desk()
        desk.detector.fail(with: Stopped())
        await desk.session()
        desk.model.newSession()
        desk.now += 7 * day
        desk.model.recent.sweep()
        XCTAssertEqual(desk.model.recent.sessions, [])
    }

    func testI3_filesThatCannotBeOpenedGoByWhenTheyWereWritten() async throws {
        for (what, spoil) in [("damaged", { try Data("Soapcap Relay transcript 1\nnonsense".utf8).write(to: $0.files[0]) }),
                              ("the key gone", { try $0.keys.deleteKey() }),
                              ("the keychain locked", { $0.keys.fail(with: .refused("Locked.")) })] as [(String, (Drawer) throws -> Void)] {
            let desk = Desk(now: Date())
            await desk.sessions(1)
            try spoil(desk.drawer)
            let written = desk.now
            for file in desk.drawer.files { try desk.drawer.date(file, written) }
            desk.now = written + 7 * day - 10
            await desk.reopen()
            XCTAssertEqual(desk.drawer.files.count, 1, "\(what): it goes too soon")
            XCTAssertEqual(desk.model.recent.sessions, [], what)
            desk.now += 20
            desk.model.recent.sweep()
            XCTAssertEqual(desk.drawer.files, [], "\(what): it is still there")
        }
    }

    // MARK: I4: fifteen

    func testI4_savingANewOneTakesTheOldestHandedOffDownToFifteen() async throws {
        XCTAssertEqual(RecentSessions.limit, 15)
        let desk = Desk()
        await desk.sessions(17)
        desk.model.newSession()
        let m = desk.model!, oldest = Array(m.recent.sessions.reversed())
        XCTAssertEqual(oldest.count, 17, "one still to be handed off went to make room")
        for i in [1, 3, 4, 6] { handOff(oldest[i].id, desk) }
        m.recent.sweep()
        XCTAssertEqual(m.recent.sessions.count, 17, "one goes at the moment of its hand-off: the copy may have come out wrong")

        // Three have to go to make fifteen of eighteen: the three oldest that were handed off.
        XCTAssertEqual(m.recent.nextToGo.map(\.id), [1, 3, 4].map { oldest[$0].id }, "what the next save would take")
        await desk.sessions(1)
        XCTAssertEqual(m.recent.sessions.count, 15)
        XCTAssertEqual(Set(oldest.map(\.id)).subtracting(ids(desk)), Set([1, 3, 4].map { oldest[$0].id }))
        XCTAssertEqual(desk.drawer.files.count, 15)
    }

    func testI4_theOpenOneIsPassedOver() async throws {
        let desk = Desk()
        await desk.sessions(14)
        // Its names take a while, and meanwhile an older one is opened.
        desk.model.newSession()
        let m = desk.model!, oldest = Array(m.recent.sessions.reversed())
        for i in 0...2 { handOff(oldest[i].id, desk) }
        desk.detector.hold(true)
        for _ in 0..<2 { await desk.another() }
        m.open(oldest[0].id)
        desk.detector.hold(false)
        await desk.isKept()
        XCTAssertEqual(m.session?.id, oldest[0].id, "it was taken off the screen")
        XCTAssertEqual(Set(oldest.map(\.id)).subtracting(ids(desk)), [oldest[1].id], "the next one in line goes instead")
        m.newSession()
        XCTAssertTrue(ids(desk).contains(oldest[0].id), "leaving it isn't saving a new one")
    }

    func testI4_oneWithItsNamesInDoesNotCount() async throws {
        let desk = Desk()
        desk.detector.fail(with: Stopped())
        for _ in 0..<2 { await desk.another() }
        await waitUntil("both to have failed") { desk.model.recent.sessions.allSatisfy { desk.model.recent.state(of: $0) == .namesLeft } }
        desk.detector.fail(with: nil)
        for _ in 0..<15 { await desk.another() }
        let m = desk.model!
        await waitUntil("fifteen to be kept") { m.recent.sessions.filter(\.isStored).count == 15 }
        m.newSession()
        // More are handed off than have to go, or a wrong count wouldn't show.
        let kept = m.recent.sessions.filter(\.isStored), first = kept[14]
        for one in kept.suffix(4) { handOff(one.id, desk) }
        XCTAssertEqual(m.recent.sessions.count, 17)
        XCTAssertEqual(m.recent.nextToGo.map(\.id), [first.id])
        m.tryAgain(try XCTUnwrap(m.recent.sessions.last { !$0.isStored }).id)
        await waitUntil("a sixteenth") { !m.recent.sessions.contains { $0.id == first.id } }
        XCTAssertEqual(m.recent.sessions.filter(\.isStored).count, 15)
    }

    /// Only a transcript that was never on the disk makes one more.
    func testI4_writingOneAgainMakesNoRoom() async throws {
        let desk = Desk()
        await desk.sessions(16)
        let m = desk.model!, oldest = m.recent.sessions[15].id, newest = m.recent.sessions[0].id
        handOff(oldest, desk)
        try refuseNewFiles(true, desk)
        m.open(newest)
        m.removal?.type("Sam"); m.removal?.remove()
        m.newSession()
        try refuseNewFiles(false, desk)
        m.recent.sweep()
        await desk.isKept()
        XCTAssertEqual(m.recent.sessions.count, 16)
        XCTAssertTrue(ids(desk).contains(oldest), "it went though no new transcript was saved")
        await desk.another()
        await desk.isKept()
        XCTAssertFalse(ids(desk).contains(oldest), "and with a new one it still goes")
    }

    // MARK: I5: one day after its hand-off

    func testI5_theSettingIsOffAtFirstAndThenTakesThemADayAfterTheLastHandOff() async throws {
        let desk = Desk(now: Date())
        await desk.sessions(3)
        desk.model.newSession()
        let m = desk.model!, waiting = m.recent.sessions[2], once = m.recent.sessions[1], twice = m.recent.sessions[0]
        handOff(once.id, desk); handOff(twice.id, desk)
        let first = desk.now
        desk.now = first + day / 2
        handOff(twice.id, desk)
        desk.now = first + day
        m.recent.sweep()
        XCTAssertEqual(m.recent.sessions.count, 3, "it is on, though nobody chose it")

        // What turning it on would take there and then, for the question that asks first.
        XCTAssertEqual(m.recent.dueUnderSetting.map(\.id), [once.id])
        desk.defaults.set(true, forKey: SessionSettings.Key.deletesHandedOff)
        func goes(_ id: UUID) -> Date? { m.recent.sessions.first { $0.id == id }.map(m.recent.goes) }
        XCTAssertEqual(goes(twice.id), first + day * 1.5, "counted from the last copy or save")
        XCTAssertEqual(goes(waiting.id), waiting.details.stopped + 7 * day)
        m.recent.sweep()
        XCTAssertEqual(ids(desk), [waiting.id, twice.id])
        desk.now = first + day * 1.5 - 1
        m.recent.sweep()
        XCTAssertEqual(ids(desk), [waiting.id, twice.id], "too soon")

        // The one on the screen goes when it is left.
        m.open(twice.id)
        desk.now += 1
        m.recent.sweep()
        XCTAssertEqual(m.session?.id, twice.id, "it was taken off the screen")
        m.newSession()
        XCTAssertEqual(ids(desk), [waiting.id])
        XCTAssertEqual(desk.drawer.files.count, 1)
    }

    func testI5_neverPastTheSevenDays() async {
        let desk = Desk(now: Date())
        desk.defaults.set(true, forKey: SessionSettings.Key.deletesHandedOff)
        await desk.sessions(1)
        let m = desk.model!, one = m.recent.sessions[0]
        m.newSession()
        desk.now = one.details.stopped + 6.5 * day
        handOff(one.id, desk)
        XCTAssertEqual(m.recent.goes(m.recent.sessions[0]), one.details.stopped + 7 * day)
        desk.now = one.details.stopped + 7 * day
        m.recent.sweep()
        XCTAssertEqual(m.recent.sessions, [])
    }

    // MARK: I6: names not removed

    func testI6_itIsInMemoryOnlyAndCanBeTriedAgain() async throws {
        for (what, isMissing) in [("failing", false), ("no model", true)] {
            let desk = Desk(files: isMissing ? .absent : .complete)
            if !isMissing { desk.detector.fail(with: Stopped()) }
            await desk.session()
            let m = desk.model!, id = try XCTUnwrap(m.session?.id), heard = m.transcript
            XCTAssertEqual(m.recent.sessions.map { m.recent.state(of: $0) }, [.namesLeft], what)
            XCTAssertEqual(desk.drawer.files, [], "\(what): it is on the disk")
            m.newSession()

            // The next one is no worse for it.
            m.open(id)
            XCTAssertEqual(m.transcript, heard, "\(what): it can't be read")
            XCTAssertNotNil(m.blocked, what)
            XCTAssertNil(m.handoffText, what)
            m.go(to: .handoff)
            XCTAssertEqual(m.phase, .transcript, "\(what): it can be handed off")
            m.newSession()

            // From the list, without being opened.
            desk.detector.fail(with: nil)
            if isMissing { desk.setup.install() } else { m.tryAgain(id) }
            await waitUntil("\(what): its names to be out") { m.recent.sessions.first.map { m.recent.state(of: $0) } == .toHandOff }
            await desk.isKept()
            XCTAssertEqual(m.phase, .idle, "\(what): it came up by itself")
            XCTAssertEqual(desk.drawer.files.count, 1, what)
            XCTAssertEqual(m.recent.sessions.first?.heard, "", "\(what): what was heard is still held")
        }
    }

    func testI6_oneThatFailsHoldsUpNoOther() async {
        let desk = Desk()
        let m = desk.model!
        desk.detector.fail(with: Stopped())
        await desk.another()
        await waitUntil("it to fail") { m.recent.sessions.first.map { m.recent.state(of: $0) } == .namesLeft }
        desk.detector.fail(with: nil)
        await desk.another(Self.second)
        await waitUntil("the second") { m.recent.sessions.first?.isStored == true }
        XCTAssertEqual(m.recent.sessions.map { m.recent.state(of: $0) }, [.toHandOff, .namesLeft], "the first is tried again without being asked for")
    }

    // MARK: I7: when storage fails

    private func kinds(_ desk: Desk) -> [RecentSessions.Notice.Kind] { desk.model.recent.notices.map(\.kind) }

    /// What Quit asks, and says below it; answered with Cancel. Nil if it
    /// doesn't ask.
    private func quitQuestion(_ desk: Desk) -> (asks: String, says: String)? {
        let watch = QuitWatch(yes: false)
        AppDelegate.session = desk.model
        defer { AppDelegate.session = nil; watch.stop() }
        _ = AppDelegate().applicationShouldTerminate(.shared)
        return watch.questions.first.map { ($0, watch.details.first ?? "") }
    }

    /// It would reassure wrongly: neither a file that Relay deleted nor one
    /// that can't be seen counts as kept.
    func testI7_quitDoesNotCallKeptWhatIsGoneOrCannotBeSeen() async throws {
        for what in ["its file was deleted", "its file can't be seen"] {
            let desk = Desk()
            await desk.another()
            await desk.isKept()
            let m = desk.model!
            try refuseNewFiles(true, desk)
            if what == "its file was deleted" {
                m.removal?.type("Sam"); m.removal?.remove()
            } else {
                m.recent.addTag("Intake", to: try XCTUnwrap(m.session?.id))
            }
            XCTAssertEqual(desk.drawer.files.isEmpty, what == "its file was deleted")
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: desk.drawer.folder.path)
            m.recent.sweep()
            XCTAssertEqual(kinds(desk), [.unreadable], "\(what): one notice is enough")
            let question = try XCTUnwrap(quitQuestion(desk), what)
            XCTAssertTrue(question.asks.contains("lose 1 transcript"), "\(what): \(question)")
            XCTAssertFalse(question.says.contains("is kept"), "\(what): \(question)")
        }
    }

    /// Whatever else is lost, a change that couldn't be saved is too.
    func testI7_quitSaysThatChangesAreLostBesideTheRest() async throws {
        for (recording, another) in [(true, false), (false, true), (true, true)] {
            let desk = Desk(), what = "recording: \(recording), another transcript: \(another)"
            await desk.sessions(1)
            let m = desk.model!, id = m.recent.sessions[0].id
            try refuseNewFiles(true, desk)
            if another {
                await desk.another(Self.second)
                await waitUntil("its names to be out") { m.removal != nil }
            }
            if recording {
                m.start()
                await waitUntil("recording") { m.phase == .recording }
            }
            let without = quitQuestion(desk)
            XCTAssertEqual(without?.says.contains("last changed"), false, "\(what): \(String(describing: without))")
            m.recent.addTag("Intake", to: id)
            let with = try XCTUnwrap(quitQuestion(desk))
            XCTAssertEqual(with.asks, without?.asks, what)
            XCTAssertTrue(with.says.contains("last changed"), "\(what): \(with)")
            m.endEverything()
        }
    }

    func testI7_aLockedKeychainLosesNothingAndMakesNoNewKey() async throws {
        let desk = Desk()
        await desk.sessions(1)
        let old = ids(desk), key = desk.drawer.keys.current
        desk.drawer.keys.fail(with: .refused("The keychain is locked."))
        await desk.reopen()
        let m = desk.model!
        XCTAssertEqual(kinds(desk), [.refused])
        XCTAssertEqual(m.recent.notices.first?.text.isEmpty, false)
        XCTAssertEqual(m.recent.sessions, [])
        await desk.another(Self.second)
        await waitUntil("its names to be out") { m.removal != nil }
        await pause()
        XCTAssertEqual(m.recent.sessions.map(\.isStored), [false], "it says it is kept")
        XCTAssertEqual(desk.drawer.files.count, 1)
        XCTAssertEqual(desk.drawer.keys.made, 1, "a new key would lose every transcript kept")

        // Let in again.
        desk.drawer.keys.fail(with: nil)
        XCTAssertNotNil(m.recent.notices.first?.fix, "there is no way to try again")
        await m.recent.fix(.refused)
        await desk.isKept()
        XCTAssertTrue(old.isSubset(of: ids(desk)), "the earlier ones don't come back")
        XCTAssertEqual(m.recent.sessions.count, 2)
        XCTAssertEqual(desk.drawer.files.count, 2)
        XCTAssertEqual(kinds(desk), [])
        XCTAssertEqual(desk.drawer.keys.current, key)
    }

    /// One question, one answer: also for a session that was waiting for the
    /// key while macOS asked, and for a second click on the button.
    func testI7_onceRefusedTheKeychainIsNotAskedAgainUntilTheButtonIsPressed() async throws {
        let desk = Desk(), keys = desk.drawer.keys
        await desk.sessions(1)
        keys.fail(with: .refused("The person said no."))
        keys.hold(true)
        let looks = keys.looks
        let opening = Task { await desk.reopen() }
        await waitUntil("macOS to ask") { keys.looks == looks + 1 }
        for _ in 0..<2 { await desk.another() }
        await waitUntil("the names to be out") { desk.model.recent.sessions.count == 2 && desk.model.recent.sessions.allSatisfy { $0.transcript != nil } }
        await pause()
        keys.hold(false)
        await opening.value
        await pause()
        desk.model.recent.sweep()
        await desk.another()
        await waitUntil("the names to be out") { desk.model.removal != nil }
        await pause()
        XCTAssertEqual(keys.looks, looks + 1, "macOS asks again after a no")
        XCTAssertEqual(kinds(desk), [.refused])

        keys.hold(true)
        let clicks = (0..<2).map { _ in Task { await desk.model.recent.fix(.refused) } }
        await waitUntil("macOS to ask") { keys.looks > looks + 1 }
        await pause()
        keys.hold(false)
        for click in clicks { await click.value }
        XCTAssertEqual(keys.looks, looks + 2, "a second click asks a second time")

        keys.fail(with: nil)
        await desk.model.recent.fix(.refused)
        await desk.isKept()
        XCTAssertEqual(desk.drawer.files.count, 4)
    }

    /// "It is gone" is an answer too, also for a session that was waiting for it.
    func testI7_aKeyThatIsGoneIsLookedForOnce() async throws {
        let desk = Desk(), keys = desk.drawer.keys
        await desk.sessions(1)
        try keys.deleteKey()
        keys.hold(true)
        let looks = keys.looks
        let opening = Task { await desk.reopen() }
        await waitUntil("macOS to ask") { keys.looks == looks + 1 }
        await desk.another()
        await waitUntil("its names to be out") { desk.model.removal != nil }
        await pause()
        keys.hold(false)
        await opening.value
        await pause()
        XCTAssertEqual(keys.looks, looks + 1, "macOS asks again")
        XCTAssertEqual(kinds(desk), [.keyGone])
        XCTAssertEqual(keys.made, 1)
    }

    /// Whoever removed the files that needed it, the next session is kept,
    /// and not only at the next minute's look.
    func testI7_withNoFilesLeftAKeyThatIsGoneIsReplaced() async throws {
        let desk = Desk()
        await desk.sessions(1)
        try desk.drawer.keys.deleteKey()
        await desk.reopen()
        XCTAssertEqual(kinds(desk), [.keyGone])
        for file in desk.drawer.files { try FileManager.default.removeItem(at: file) }
        await desk.another()
        await desk.isKept()
        XCTAssertEqual(kinds(desk), [])
        XCTAssertEqual(desk.drawer.files.count, 1)
    }

    /// The files can be read, but not removed.
    func testI7_removingThatDidNotWorkIsSaid() async throws {
        let desk = Desk()
        await desk.sessions(1)
        try desk.drawer.keys.deleteKey()
        await desk.reopen()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: desk.drawer.folder.path)
        await desk.model.recent.fix(.keyGone)
        XCTAssertEqual(desk.drawer.files.count, 1)
        XCTAssertEqual(kinds(desk), [.keyGone, .notWritten])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: desk.drawer.folder.path)
        await desk.model.recent.fix(.notWritten)
        XCTAssertEqual(desk.drawer.files, [])
        XCTAssertEqual(kinds(desk), [])
    }

    /// The button is done when the answer is there, and until then the
    /// notice stays.
    func testI7_tryingTheFolderAgainWaitsForWhatIsInIt() async throws {
        let desk = Desk(), keys = desk.drawer.keys
        await desk.sessions(1)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: desk.drawer.folder.path)
        await desk.reopen()
        let m = desk.model!
        await desk.another()
        await waitUntil("its names to be out") { m.removal != nil }
        XCTAssertEqual(kinds(desk), [.unreadable])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: desk.drawer.folder.path)
        keys.hold(true)
        let looks = keys.looks
        var isDone = false
        let click = Task { await m.recent.fix(.unreadable); isDone = true }
        await waitUntil("macOS to ask") { keys.looks == looks + 1 }
        m.recent.sweep()
        await pause()
        XCTAssertFalse(isDone, "the button is done before anything is known")
        XCTAssertEqual(kinds(desk), [.unreadable], "the notice goes before anything is known")
        keys.hold(false)
        await click.value
        XCTAssertEqual(m.recent.sessions.map(\.isStored), [true, true])
        XCTAssertEqual(kinds(desk), [])
    }

    /// A folder that can't be looked into isn't an empty one.
    func testI7_aFolderThatCannotBeReadIsNotTakenForAnEmptyOne() async throws {
        func close(_ desk: Desk, _ closed: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: closed ? 0 : 0o700], ofItemAtPath: desk.drawer.folder.path)
        }
        for (what, lose) in [("the key gone", { try $0.deleteKey() }), ("a useless key", { $0.fail(with: .useless) }), ("the key there", { _ in })] as [(String, (FakeKeys) throws -> Void)] {
            let desk = Desk()
            await desk.sessions(1)
            let old = ids(desk)
            try lose(desk.drawer.keys)
            try close(desk, true)
            await desk.reopen()
            let m = desk.model!
            XCTAssertFalse(m.recent.notices.isEmpty, "\(what): it doesn't say so")
            XCTAssertNotNil(m.recent.notices.first?.fix, what)
            await desk.another()
            await waitUntil("its names to be out") { m.removal != nil }
            m.recent.sweep()
            await pause()
            XCTAssertEqual(desk.drawer.keys.made, 1, "\(what): a new key was made while there are files")
            XCTAssertTrue(m.wouldLoseSession, what)
            // It comes right by itself, at the minute's look.
            try close(desk, false)
            m.recent.sweep()
            if what == "the key there" {
                await waitUntil("\(what): both to be kept") { m.recent.sessions.count == 2 && m.recent.unsaved.isEmpty }
                XCTAssertTrue(old.isSubset(of: ids(desk)), "\(what): the earlier one doesn't come back")
                XCTAssertEqual(kinds(desk), [], what)
            } else {
                await waitUntil("\(what): it to say so") { self.kinds(desk) == [.keyGone] }
                XCTAssertEqual(desk.drawer.files.count, 1, what)
            }
            XCTAssertEqual(desk.drawer.keys.made, 1, what)
        }

        // And while Relay runs, what was said of the files still holds.
        for keyIsGone in [false, true] {
            let desk = Desk()
            await desk.sessions(1)
            for text in ["Soapcap Relay transcript 1\nbroken", "Soapcap Relay transcript 2\nwho knows"] {
                try Data(text.utf8).write(to: desk.drawer.folder.appending(path: "\(UUID().uuidString).sealed"))
            }
            if keyIsGone { try desk.drawer.keys.deleteKey() }
            await desk.reopen()
            let said = kinds(desk), wanted: [RecentSessions.Notice.Kind] = keyIsGone ? [.keyGone, .newer] : [.damaged, .newer]
            XCTAssertEqual(said, wanted)
            try close(desk, true)
            desk.model.recent.sweep()
            await pause()
            XCTAssertTrue(Set(kinds(desk)).isSuperset(of: said), "it says no more of \(said), only \(kinds(desk))")
            try close(desk, false)
            desk.model.recent.sweep()
            await waitUntil("it to say what it said") { self.kinds(desk) == said }
            XCTAssertEqual(desk.drawer.files.count, 3)
        }
    }

    /// What was added is lost if it can't be written, so Quit asks. But the
    /// file is still good, and stays.
    func testI7_aTagOrAHandOffThatCannotBeWrittenIsAskedAboutAndCostsNoFile() async throws {
        for what in ["a tag", "a hand-off"] {
            let desk = Desk()
            await desk.sessions(1)
            let m = desk.model!, id = m.recent.sessions[0].id, file = try XCTUnwrap(desk.drawer.files.first), before = try Data(contentsOf: file)
            try refuseNewFiles(true, desk)
            if what == "a tag" { m.recent.addTag("Intake", to: id) } else { handOff(id, desk) }
            XCTAssertEqual(try? Data(contentsOf: file), before, "\(what): the file is gone, and with it the transcript")
            XCTAssertEqual(kinds(desk), [.notWritten], what)
            XCTAssertEqual(m.recent.unsaved.map(\.id), [id], what)
            let watch = QuitWatch(yes: false)
            AppDelegate.session = m
            XCTAssertEqual(AppDelegate().applicationShouldTerminate(.shared), .terminateCancel, "\(what): quitting doesn't ask")
            AppDelegate.session = nil
            watch.stop()
            XCTAssertFalse(watch.questions.joined().contains("lose 1 transcript"), "\(what): the transcript itself isn't lost: \(watch.questions)")
            try refuseNewFiles(false, desk)
            m.recent.sweep()
            XCTAssertFalse(m.wouldLoseSession, what)
            let details = m.recent.sessions.map(\.details)
            await desk.reopen()
            XCTAssertEqual(desk.model.recent.sessions.map(\.details), details, what)
        }
    }

    func testI7_withoutTheirKeyTheFilesStayUntilRemovingThemIsChosen() async throws {
        for (what, lose) in [("gone", { try $0.deleteKey() }), ("no longer works", { $0.fail(with: .useless) })] as [(String, (FakeKeys) throws -> Void)] {
            let desk = Desk()
            await desk.sessions(2)
            try lose(desk.drawer.keys)
            await desk.reopen()
            let m = desk.model!
            XCTAssertEqual(kinds(desk), [.keyGone], what)
            XCTAssertNotNil(m.recent.notices.first?.fix, what)
            await desk.another()
            await waitUntil("its names to be out") { m.removal != nil }
            await pause()
            XCTAssertEqual(m.recent.sessions.map(\.isStored), [false], what)
            XCTAssertEqual(desk.drawer.files.count, 2, "\(what): they were removed without asking")
            XCTAssertEqual(desk.drawer.keys.made, 1, "\(what): a new key was made")

            await m.recent.fix(.keyGone)
            await desk.isKept()
            XCTAssertEqual(kinds(desk), [], what)
            XCTAssertEqual(desk.drawer.files.count, 1, what)
            XCTAssertEqual(desk.drawer.keys.made, 2, what)
            let kept = texts(desk)
            await desk.reopen()
            XCTAssertEqual(texts(desk), kept, "\(what): the new one can't be opened")
        }
    }

    func testI7_aDamagedFileCostsOnlyItselfAndIsNotDeletedSilently() async throws {
        let whole = Desk()
        await whole.sessions(2)
        let sound = try Data(contentsOf: whole.drawer.files[0]), other = try Data(contentsOf: whole.drawer.files[1])
        var changed = sound
        changed[changed.count - 20] ^= 1
        for (what, bytes) in [("a byte changed", changed), ("cut short", sound.prefix(sound.count / 2)), ("empty", Data()), ("something else", Data("a shopping list".utf8)),
                              ("another number in the first line", Data("Soapcap Relay transcript 0\n".utf8) + sound.dropFirst(27)),
                              ("the first line written another way", Data("Soapcap Relay transcript 01\n".utf8) + sound.dropFirst(27)),
                              // One session's words mustn't come up as another's.
                              ("another's in its place", other)] {
            try sound.write(to: whole.drawer.files[0])
            let desk = Desk(drawer: whole.drawer), file = whole.drawer.files[0]
            try bytes.write(to: file)
            await desk.reopen()
            XCTAssertEqual(desk.model.recent.sessions.count, 1, "\(what): the other one")
            XCTAssertEqual(kinds(desk), [.damaged], what)
            XCTAssertEqual(try? Data(contentsOf: file), bytes, "\(what): it was deleted or changed")
        }
        // Removed once that is chosen, and the other left.
        let desk = Desk(drawer: whole.drawer)
        await desk.reopen()
        await desk.model.recent.fix(.damaged)
        XCTAssertEqual(desk.drawer.files.count, 1)
        XCTAssertEqual(desk.model.recent.sessions.count, 1)
        XCTAssertEqual(kinds(desk), [])
    }

    func testI7_aNewerRelaysFileIsLeftAlone() async throws {
        let desk = Desk(now: Date())
        await desk.sessions(1)
        let file = desk.drawer.folder.appending(path: "\(UUID().uuidString).\(desk.drawer.files[0].pathExtension)"), newer = Data("Soapcap Relay transcript 2\nwho knows".utf8)
        try newer.write(to: file)
        await desk.reopen()
        XCTAssertEqual(kinds(desk), [.newer])
        XCTAssertNil(desk.model.recent.notices.first?.fix, "it offers to remove it")
        XCTAssertEqual(desk.model.recent.sessions.count, 1)
        desk.now += 30 * day
        try desk.drawer.date(file, desk.now - 29 * day)
        desk.model.recent.sweep()
        XCTAssertEqual(desk.drawer.files.map(\.lastPathComponent), [file.lastPathComponent], "only the other is due")
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }

    /// Also when the key is gone, and removing the files that needed it is chosen.
    func testI7_aNewerRelaysFileStaysWhenTheKeyIsGone() async throws {
        let desk = Desk()
        await desk.sessions(2)
        let file = desk.drawer.folder.appending(path: "\(UUID().uuidString).sealed"), newer = Data("Soapcap Relay transcript 2\nwho knows".utf8)
        try newer.write(to: file)
        try desk.drawer.keys.deleteKey()
        await desk.reopen()
        XCTAssertEqual(kinds(desk), [.keyGone, .newer])
        let said = desk.model.recent.notices.first?.text ?? ""
        XCTAssertTrue(said.contains("2 transcripts"), "it counts the newer one: \(said)")
        await desk.model.recent.fix(.keyGone)
        XCTAssertEqual(desk.drawer.files.map(\.lastPathComponent), [file.lastPathComponent])
        XCTAssertEqual(try? Data(contentsOf: file), newer)
        XCTAssertEqual(kinds(desk), [.newer])
        await desk.another()
        await desk.isKept()
        XCTAssertEqual(try? Data(contentsOf: file), newer)
    }

    func testI7_aDiskThatCannotBeWrittenToIsSaidAndTriedAgain() async throws {
        let desk = Desk()
        await desk.sessions(1)
        let m = desk.model!, first = m.recent.sessions[0].id
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: desk.drawer.folder.path)
        await desk.another(Self.second)
        await waitUntil("its names to be out") { m.removal != nil }
        await waitUntil("it to say so") { self.kinds(desk) == [.notWritten] }
        let said = m.recent.notices[0].text
        XCTAssertTrue(said.contains("permission"), "it doesn't say why: \(said)")
        for name in [".sealed", desk.drawer.folder.lastPathComponent + "”", desk.drawer.folder.path] + m.recent.sessions.map(\.id.uuidString) {
            XCTAssertFalse(said.contains(name), "“\(name)” means nothing to whoever reads it: \(said)")
        }
        XCTAssertEqual(m.recent.sessions.map(\.isStored), [false, true])
        // A word taken out of one that was kept can't be taken out of its file: it isn't as it says.
        m.open(first)
        m.removal?.type("Sam"); m.removal?.remove()
        XCTAssertEqual(m.recent.sessions.map(\.isStored), [false, false], "the file still has the word that was removed")

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: desk.drawer.folder.path)
        m.recent.sweep()
        await desk.isKept()
        XCTAssertEqual(kinds(desk), [])
        XCTAssertEqual(desk.drawer.files.count, 2)
        for file in desk.drawer.files { XCTAssertFalse("\(try desk.drawer.contents(of: file))".contains("Sam")) }
    }

    func testI7_twoCopiesLeaveEachOthersSessionsAlone() async throws {
        let drawer = Drawer()
        let one = Desk(drawer: drawer), two = Desk(Self.second, drawer: drawer)
        await one.sessions(2)
        await two.sessions(2)
        one.model.recent.addTag("Intake", to: one.model.recent.sessions[0].id)
        XCTAssertEqual(drawer.keys.made, 1, "the second made a key of its own")
        XCTAssertEqual(drawer.files.count, 4)
        let all = Set(texts(one) + texts(two))
        let three = Desk(drawer: drawer)
        await three.model.recent.load()
        XCTAssertEqual(three.model.recent.sessions.count, 4)
        XCTAssertEqual(Set(texts(three)), all)

        // What one deletes, the other neither shows for long nor writes again.
        let gone = one.model.recent.sessions[0].id
        three.model.delete(gone)
        one.model.newSession()
        one.model.recent.sweep()
        one.model.recent.addTag("Urgent", to: gone)
        XCTAssertFalse(ids(one).contains(gone))
        XCTAssertEqual(drawer.files.count, 3)
    }

    // MARK: I8

    func testI8_noEarlierTranscriptOpensDuringARecording() async throws {
        let desk = Desk()
        await desk.sessions(1)
        let m = desk.model!, earlier = m.recent.sessions[0].id
        XCTAssertTrue(m.canOpen)
        m.start()
        XCTAssertNil(m.session, "it is still open as the next one starts")
        await waitUntil("recording") { m.phase == .recording }
        desk.call.isSlowToStop = true
        for state in ["recording", "paused", "transcribing"] {
            if state == "paused" { m.pause() }
            if state == "transcribing" { m.stop(); await waitUntil("the call to be stopping") { desk.call.stops == 2 } }
            let phase = m.phase
            XCTAssertFalse(m.canOpen, state)
            m.open(earlier)
            XCTAssertEqual(m.phase, phase, state)
            XCTAssertNil(m.session, state)
            XCTAssertNil(m.removal, state)
            XCTAssertEqual(m.transcript, "", state)
        }
        desk.call.isSlowToStop = false
        await waitUntil("its transcript") { m.phase == .transcript }
        XCTAssertTrue(m.canOpen)
        m.open(earlier)
        XCTAssertEqual(m.session?.id, earlier)
    }

    // MARK: I9: backups

    func testI9_theFilesAreLeftOutOfBackups() async throws {
        let desk = Desk()
        await desk.sessions(1)
        func isLeftOut() throws -> Bool? {
            var folder = desk.drawer.folder
            folder.removeAllCachedResourceValues()
            return try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        }
        XCTAssertEqual(try isLeftOut(), true)
        // Whatever has become of that since, it is so before anything more is written.
        // The mark is taken off the folder itself: told to clear it, macOS does so
        // once more a little later, which can undo for a moment a mark set meanwhile.
        XCTAssertEqual(removexattr(desk.drawer.folder.path, "com.apple.metadata:com_apple_backup_excludeItem", 0), 0)
        XCTAssertEqual(try isLeftOut(), false, "it is still marked, so this shows nothing")
        await desk.sessions(1)
        XCTAssertEqual(try isLeftOut(), true)
    }

    func testI9_whatCannotBeLeftOutOfBackupsIsNotWritten() async throws {
        let desk = Desk()
        try FileManager.default.createDirectory(at: desk.drawer.folder, withIntermediateDirectories: true)
        try deny("writeextattr", true, desk)
        await desk.another()
        await waitUntil("its names to be out") { desk.model.removal != nil }
        await waitUntil("it to say so") { self.kinds(desk) == [.notWritten] }
        XCTAssertEqual(desk.drawer.files, [], "a backup would have it")
        XCTAssertTrue(desk.model.wouldLoseSession)
        try deny("writeextattr", false, desk)
        desk.model.recent.sweep()
        await desk.isKept()
    }

    /// Told that it is done, Relay looks whether it is.
    func testI9_aMarkThatDoesNotHoldIsNotBelieved() async throws {
        let method = try XCTUnwrap(class_getInstanceMethod(NSURL.self, #selector(NSURL.setResourceValues(_:))))
        let nothing: @convention(block) (NSURL, NSDictionary, UnsafeMutableRawPointer?) -> Bool = { _, _, _ in true }
        let real = method_setImplementation(method, imp_implementationWithBlock(nothing))
        defer { method_setImplementation(method, real) }
        let desk = Desk()
        await desk.another()
        await waitUntil("its names to be out") { desk.model.removal != nil }
        await waitUntil("it to say so") { self.kinds(desk) == [.notWritten] }
        XCTAssertEqual(desk.drawer.files, [], "a backup would have it")
        method_setImplementation(method, real)
        desk.model.recent.sweep()
        await desk.isKept()
    }

    // MARK: I10: the model's memory

    private final class Loaded: PIIDetector, @unchecked Sendable {
        nonisolated(unsafe) static var alive = 0
        nonisolated(unsafe) static var used = 0
        /// While held, a text it was given isn't done.
        nonisolated(unsafe) static var isHeld = false
        private var isLoaded = false
        func spans(in text: String) async throws -> [Span] {
            if !isLoaded { isLoaded = true; Self.used += 1; Self.alive += 1 }
            repeat { try await Task.sleep(nanoseconds: 5_000_000) } while Self.isHeld
            return []
        }
        deinit { if isLoaded { Self.alive -= 1 } }
    }

    func testI10_theModelIsLetGoOnceNothingWaitsForIt() async {
        Loaded.alive = 0; Loaded.used = 0; Loaded.isHeld = true
        let desk = Desk(detector: { Loaded() })
        for _ in 0..<3 { await desk.another() }
        await waitUntil("the model to be in use") { Loaded.alive == 1 }
        XCTAssertEqual(desk.model.recent.sessions.map { desk.model.recent.state(of: $0) }, Array(repeating: .removingNames, count: 3))
        Loaded.isHeld = false
        await desk.isKept()
        await waitUntil("the model to be let go") { Loaded.alive == 0 }
        XCTAssertEqual(Loaded.used, 1, "it is loaded again though a session waits")
        // Trying it in Settings leaves nothing behind either.
        let used = Loaded.used
        desk.model.deidentifyTest.start()
        await waitUntil("the test to have ended") { desk.model.deidentifyTest.state != .running }
        XCTAssertEqual(Loaded.used, used + 1)
        await waitUntil("the model to be let go after a test") { Loaded.alive == 0 }
    }

    /// With the real model: most of its memory is the runtime's, which keeps
    /// it when the model goes, unless it is told not to.
    func testI10_theRealModelsMemoryComesBack() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't installed")
        func megabytes() -> Int {
            var info = task_vm_info_data_t(), size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) } }
            return Int(info.phys_footprint) / 1_000_000
        }
        let desk = Desk(detector: { OpenMedDetector() }), before = megabytes()
        var most = 0
        await desk.another((0..<60).map { "\($0 % 2 == 0 ? "Therapist" : "Client"): On day \($0) we went for a walk by the river, and it was colder than I had thought it would be." })
        await waitUntil("the names to be out", timeout: 60) { most = max(most, megabytes()); return desk.model.removal != nil }
        XCTAssertGreaterThan(most - before, 300, "the model wasn't in memory, so this shows nothing")
        await waitUntil("the memory to come back", timeout: 10) { megabytes() - before < (most - before) / 2 }
    }

    // MARK: I11: tags

    func testI11_tagsAreTrimmedShortAndMatchedWhateverTheirCapitals() async throws {
        let desk = Desk()
        await desk.sessions(2)
        let recent = desk.model.recent, one = recent.sessions[0].id, two = recent.sessions[1].id
        func tags(_ id: UUID) -> [String] { recent.sessions.first { $0.id == id }?.details.tags ?? [] }
        for typed in ["  Sleep   diary ", "", "   ", "sleep DIARY", "Intake", "intake", String(repeating: "a", count: 40)] { recent.addTag(typed, to: one) }
        XCTAssertEqual(tags(one), ["Sleep diary", "Intake", String(repeating: "a", count: RecentSessions.tagLength)])
        XCTAssertEqual(RecentSessions.tagLength, 24)
        // The spelling there already is used again.
        recent.addTag("SLEEP diary", to: two)
        XCTAssertEqual(tags(two), ["Sleep diary"])
        recent.removeTag("Intake", from: one)
        XCTAssertEqual(tags(one).count, 2)
    }

    func testI11_whatIsTypedIsCompletedFromTagsInUse() async throws {
        let desk = Desk()
        await desk.sessions(4)
        let recent = desk.model.recent, ids = recent.sessions.map(\.id), new = ids[0]
        for letter in "abcdefghijklmnopqrstuvwxyz" { XCTAssertEqual(recent.tagMatches(String(letter), for: new), [], "a ready-made tag") }
        // By how many transcripts have each: neither the order they were added in nor A to Z.
        for (tag, count) in [("Angst", 1), ("Animal therapy", 1), ("Family anger", 1), ("Social anxiety", 3), ("Anxiety", 2), ("Substance use", 3), ("Élan", 1), ("Check-up", 1)] {
            for id in ids[1...count] { recent.addTag(tag, to: id) }
        }
        for typed in ["an", "AN", " an", "Àn"] {
            XCTAssertEqual(recent.tagMatches(typed, for: new), ["Anxiety", "Angst", "Animal therapy", "Social anxiety"], typed)
        }
        XCTAssertEqual(recent.tagMatches("anx", for: new), ["Anxiety", "Social anxiety"], "a later word comes second, however often it is used")
        XCTAssertEqual(recent.tagMatches("social  AN", for: new), ["Social anxiety"])
        XCTAssertEqual(recent.tagMatches("el", for: new), ["Élan"])
        XCTAssertEqual(recent.tagMatches("up", for: new), ["Check-up"])
        for typed in ["", "  ", "nxiety", "anxietys", ".*"] { XCTAssertEqual(recent.tagMatches(typed, for: new), [], typed) }
        XCTAssertEqual(recent.tagMatches("an", for: ids[2]), ["Angst", "Animal therapy", "Family anger"], "it has the others already")
        XCTAssertEqual(recent.tagMatches("an", for: ids[1]), [])
    }

    func testI11_aTagGoesWithItsLastTranscript() async throws {
        let desk = Desk(), tag = "Wobbegong"
        await desk.sessions(3)
        let m = desk.model!, ids = m.recent.sessions.map(\.id)
        func inAFile() throws -> Bool { try desk.drawer.files.contains { "\(try desk.drawer.contents(of: $0))".contains(tag) } }
        for id in ids[1...] { m.recent.addTag(tag, to: id) }
        XCTAssertTrue(try inAFile())
        m.delete(ids[1])
        XCTAssertEqual(m.recent.tagMatches("wob", for: ids[0]), [tag], "another still has it")
        // Removed from the last one while nothing can be written, as on a full disk.
        try refuseNewFiles(true, desk)
        m.recent.removeTag(tag, from: ids[2])
        XCTAssertFalse(try inAFile(), "the file still has it")
        XCTAssertTrue(m.wouldLoseSession, "quitting doesn't ask")
        try refuseNewFiles(false, desk)
        m.recent.sweep()
        XCTAssertEqual(desk.drawer.files.count, 2)

        for when in ["at once", "after a new launch"] {
            if when == "after a new launch" { await desk.reopen() }
            XCTAssertEqual(desk.model.recent.tagMatches("wob", for: ids[0]), [], when)
            XCTAssertFalse(try inAFile(), when)
            XCTAssertFalse(desk.defaults.written.joined().contains(tag), when)
        }
        // Not even its spelling is remembered.
        desk.model.recent.addTag("WOBBEGONG", to: ids[0])
        XCTAssertEqual(desk.model.recent.sessions.first { $0.id == ids[0] }?.details.tags, ["WOBBEGONG"])
    }

    func testI11_tagsAreOnlyInTheSealedFile() async throws {
        let desk = Desk(), tag = "Wobbegong"
        await desk.sessions(1)
        let m = desk.model!, id = m.recent.sessions[0].id
        m.recent.addTag(tag, to: id)
        m.open(id)
        m.go(to: .handoff)
        m.service = .copyOnly
        for format in SessionModel.formats {
            m.format = format
            m.handOff()
            XCTAssertFalse(desk.clipboardText.isEmpty)
            XCTAssertFalse(desk.clipboardText.contains(tag), "\(format): it was copied")
            let file = FileManager.default.temporaryDirectory.appending(path: "relay-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: file) }
            try m.save(to: file)
            XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains(tag), "\(format): it was saved")
        }
        XCTAssertFalse(desk.defaults.written.joined().contains(tag), "it is in the settings")
        XCTAssertFalse(desk.drawer.files.contains { $0.path.contains(tag) })
        await desk.reopen()
        XCTAssertEqual(desk.model.recent.sessions.first?.details.tags, [tag], "and it is kept")
    }

    // MARK: I12: Uninstall

    func testI12_uninstallDeletesTheKeyFirstAndNothingComesBack() async throws {
        let desk = Desk()
        await desk.sessions(1)
        desk.detector.hold(true)
        await desk.another()
        let library = desk.drawer.folder.deletingLastPathComponent()
        var order: [String] = []
        // The app's folder, in a stand-in Library.
        let place = library.appending(path: "Application Support/Soapcap Relay/recent")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data("sealed".utf8).write(to: place.appending(path: "one"))
        let uninstaller = Uninstaller(bundleID: AppIdentity.released.bundleID, library: library, app: library.appending(path: "none"), systemCache: nil,
                                      deleteKey: { order.append(FileManager.default.fileExists(atPath: place.path) ? "the key" : "too late"); try desk.drawer.keys.deleteKey() },
                                      dropSettings: { _ in }, resetPermissions: { _ in })
        XCTAssertTrue(uninstaller.summary.localizedCaseInsensitiveContains("transcripts"), "it doesn't say that they go")
        let watch = QuitWatch(yes: true)
        defer { watch.stop() }
        XCTAssertTrue(UninstallButton.confirm(uninstaller, leaving: desk.model))
        uninstaller.removeData()
        XCTAssertEqual(order, ["the key"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.path))
        try? FileManager.default.removeItem(at: desk.drawer.folder)

        // What was still being done ends without a trace.
        let made = desk.drawer.keys.made
        desk.detector.hold(false)
        await pause(0.3)
        desk.model.recent.sweep()
        await pause()
        XCTAssertEqual(desk.drawer.files, [], "a transcript was written after everything was removed")
        XCTAssertEqual(desk.drawer.keys.made, made, "a key was made after it was deleted")
        XCTAssertFalse(desk.model.wouldLoseSession, "quitting asks a second time")
    }

    /// macOS may still have its question on the screen, or a key be in the making.
    func testI12_noKeyIsMadeAfterTheKeyWasDeleted() async throws {
        for isMaking in [false, true] {
            let desk = Desk(), keys = desk.drawer.keys, what = isMaking ? "while one was made" : "while macOS asked"
            if isMaking { keys.holdMaking(true) } else { keys.hold(true) }
            await desk.another()
            await waitUntil(what) { isMaking ? keys.begunMaking == 1 : keys.looks == 1 }
            desk.model.endEverything()
            try keys.deleteKey()
            keys.hold(false); keys.holdMaking(false)
            await pause(0.3)
            XCTAssertNil(keys.current, "\(what): a key is left behind")
            XCTAssertEqual(desk.drawer.files, [], what)
        }
    }

    func testI12_aKeyThatWillNotGoKeepsNothingElse() throws {
        let library = FileManager.default.temporaryDirectory.appending(path: "relay-uninstall-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: library) }
        let place = library.appending(path: "Application Support/Soapcap Relay/recent")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let uninstaller = Uninstaller(bundleID: AppIdentity.released.bundleID, library: library, app: library, systemCache: nil,
                                      deleteKey: { throw KeyStoreError.refused("Locked.") }, dropSettings: { _ in }, resetPermissions: { _ in })
        uninstaller.removeData()
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.path))
    }

    func testI12_whatWouldNotGoIsSaid() async throws {
        let library = FileManager.default.temporaryDirectory.appending(path: "relay-uninstall-\(UUID().uuidString)")
        let support = library.appending(path: "Application Support/Soapcap Relay"), place = support.appending(path: "recent")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place.path)
            try? FileManager.default.removeItem(at: library)
        }
        for (what, stuck, keyGoes, binned) in [("all gone", false, true, true), ("the app itself", false, true, false),
                                               ("transcripts", true, true, true), ("transcripts and the key", true, false, true),
                                               ("the key", false, false, true), ("all of it", true, false, false)] {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try Data("sealed".utf8).write(to: place.appending(path: "one.sealed"))
            if stuck { try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: place.path) }
            let uninstaller = Uninstaller(bundleID: AppIdentity.released.bundleID, library: library, app: library.appending(path: "none"), systemCache: nil,
                                          deleteKey: { if !keyGoes { throw KeyStoreError.refused("Locked.") } }, dropSettings: { _ in }, resetPermissions: { _ in })
            let watch = QuitWatch(yes: true)
            var shown: [URL] = []
            await UninstallButton.carryOut(uninstaller, bin: { _ in binned }, show: { shown = $0 })
            watch.stop()
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place.path)

            let said = zip(watch.questions, watch.details).map { "\($0) \($1)" }.joined(separator: " ")
            XCTAssertEqual(watch.questions.count, !stuck && keyGoes && binned ? 0 : 1, "\(what): \(said)")
            if stuck || !keyGoes { XCTAssertFalse(said.contains("is gone. Drag"), "\(what): it says that all is gone: \(said)") }
            XCTAssertEqual(said.contains("encrypted"), stuck, "\(what): what is left is encrypted: \(said)")
            // It may come back with a backup of the keychain.
            XCTAssertFalse(said.contains("nobody can"), "\(what): \(said)")
            XCTAssertEqual(said.contains("keychain"), !keyGoes, "\(what): \(said)")
            XCTAssertEqual(said.contains("Drag Soapcap Relay itself"), !binned, "\(what): \(said)")
            XCTAssertEqual(shown.map(\.lastPathComponent), stuck ? ["Soapcap Relay"] : [], "\(what): what Finder shows")
        }
    }

    // MARK: I13

    /// A session nobody gave a place to keep things in keeps them in memory:
    /// forgetting to stand in for the real ones reaches nothing.
    func testI13_aSessionGivenNoPlaceKeepsNothing() async throws {
        // The folder an app with this ID would use, and the released app's.
        let homes = [AppIdentity.current.support, AppIdentity.released.support]
        func there() -> [String] { homes.flatMap { (FileManager.default.enumerator(atPath: $0.path)?.allObjects as? [String] ?? []).sorted() } }
        let before = there(), desk = Desk()
        let m = SessionModel(pasteboard: desk.clipboard, makeCapture: { desk.call }, settings: SessionSettings(defaults: desk.defaults),
                             deidentifying: ModelDeidentifying(detector: desk.detector, setup: desk.setup), setup: desk.setup, checks: { [] })
        await m.recent.load()
        m.start()
        await waitUntil("recording") { m.phase == .recording }
        m.stop()
        await waitUntil("the transcript") { m.removal != nil }
        await pause(0.2)
        XCTAssertEqual(m.recent.sessions.map(\.isStored), [false])
        XCTAssertEqual(kinds(desk), [])
        XCTAssertTrue(m.wouldLoseSession, "it doesn't know that it is lost on quitting")
        XCTAssertEqual(there(), before)
        XCTAssertEqual(desk.drawer.keys.looks, 0)
    }

    /// Nothing is asked of the keychain before there is something to keep or
    /// to open, so nobody is asked about it at a first launch.
    func testI13_theKeychainIsLeftAloneUntilItIsNeeded() async {
        let desk = Desk()
        await desk.model.recent.load()
        desk.model.recent.sweep()
        XCTAssertEqual(desk.drawer.keys.looks + desk.drawer.keys.made, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: desk.drawer.folder.path))
        await desk.sessions(1)
        XCTAssertEqual(desk.drawer.keys.made, 1)
    }
}
