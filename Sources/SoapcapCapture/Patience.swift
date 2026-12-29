import Foundation
import os

/// Waits for macOS as long as it shows that it is getting on, however slowly,
/// and gives up only once it has shown nothing for a while.
final class Patience: Sendable {
    /// Given an hour at once, the recognizer never went half a second without
    /// a sign on an M-series Mac with 16 GB. This is over a hundred times that.
    static let usual: Duration = .seconds(60)

    private let limit: Duration
    private let last = OSAllocatedUnfairLock(initialState: ContinuousClock.now)

    init(_ limit: Duration = usual) { self.limit = limit }

    var lastSign: ContinuousClock.Instant { last.withLock { $0 } }

    /// It is getting on.
    func sign() { last.withLock { $0 = .now } }

    /// Whether `work` came to its end. If not it is left behind, still running.
    func outlasts(_ work: @escaping @Sendable () async -> Void) async -> Bool {
        sign()
        let (ends, end) = AsyncStream.makeStream(of: Bool.self)
        let working = Task { await work(); end.yield(true) }
        let watching = Task { [self] in
            while !Task.isCancelled {
                let over = lastSign + limit
                if over <= .now { end.yield(false); return }
                try? await Task.sleep(until: over, clock: .continuous)
            }
        }
        defer { watching.cancel(); _ = working }
        // Not a task's own end: whoever waits here may have been canceled.
        for await isDone in ends { return isDone }
        return false
    }
}
