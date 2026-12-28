import Foundation

/// The session's clock. It runs while the session is heard and stands still
/// while it is paused, and it knows how long the pause in hand has lasted.
/// It is told the time, so tests can set it. If the Mac's clock is set back
/// meanwhile, only the time since the last look is lost.
struct Stopwatch {
    /// Seconds run before the stretch in hand.
    private var before: TimeInterval = 0
    /// When the stretch in hand began, and when it was last looked at; nil
    /// while the clock stands still.
    private var since: (began: Date, looked: Date)?
    /// When the pause in hand began.
    private var pausedSince: Date?

    /// Seconds run so far, at `now`.
    mutating func seconds(at now: Date) -> Int {
        guard let since else { return Int(before) }
        if now < since.looked {
            before += since.looked.timeIntervalSince(since.began)
            self.since = (now, now)
        } else {
            self.since = (since.began, now)
        }
        return Int(before + now.timeIntervalSince(self.since?.began ?? now))
    }

    mutating func run(at now: Date) { since = (now, now) }

    /// Stops the clock, and gives the seconds run.
    @discardableResult
    mutating func halt(at now: Date) -> Int {
        _ = seconds(at: now)
        if let since { before += now.timeIntervalSince(since.began) }
        since = nil
        return Int(before)
    }

    /// Stops the clock for a pause, and gives the seconds run.
    mutating func pause(at now: Date) -> Int {
        pausedSince = now
        return halt(at: now)
    }

    /// How long the pause in hand lasted, as it ends; nil if none was.
    mutating func endPause(at now: Date) -> Int? {
        guard let pausedSince else { return nil }
        self.pausedSince = nil
        return max(0, Int(now.timeIntervalSince(pausedSince)))
    }
}
