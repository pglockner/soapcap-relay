import Foundation
import os

/// How long each step of a start took, to find out on someone's own Mac where
/// the time goes. The steps' names are written in the code, so nothing that
/// was heard and no name of a device can get in. Kept in memory only, and only
/// for the last start: each has its own, so that one that was given up and
/// comes up late writes nothing into the next one's.
public final class StartTimes: Sendable {
    /// The start whose work this is.
    @TaskLocal private static var current: StartTimes?
    private static let latest = OSAllocatedUnfairLock<StartTimes?>(initialState: nil)
    private let began = ContinuousClock.now
    private let steps = OSAllocatedUnfairLock(initialState: [String]())

    /// The last start, a line for each step: the seconds since the click at
    /// which it ended, and those it took.
    public static var last: [String] { latest.withLock { $0 }?.steps.withLock { $0 } ?? [] }

    /// A start begins now.
    public init() { Self.latest.withLock { $0 = self } }

    /// Has the steps within `work` noted as this start's.
    public func during<T>(isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T) async rethrows -> T {
        try await Self.$current.withValue(self, operation: work)
    }

    /// Notes a moment.
    public func mark(_ step: StaticString) { note(step, since: nil) }

    static func time<T>(_ step: StaticString, _ work: () async throws -> T) async rethrows -> T {
        let start = ContinuousClock.now
        defer { current?.note(step, since: start) }
        return try await work()
    }

    private func note(_ step: StaticString, since start: ContinuousClock.Instant?) {
        func seconds(_ from: ContinuousClock.Instant) -> String { String(format: "%.2f", from.duration(to: .now) / .seconds(1)) }
        let line = "\(seconds(began)) \(step)" + (start.map { ", took \(seconds($0))" } ?? "")
        steps.withLock { $0.append(line) }
    }
}
