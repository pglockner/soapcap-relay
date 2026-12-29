import AVFoundation
import os

/// A buffer that knows when its sound was heard.
final class HeardBuffer: AVAudioPCMBuffer, @unchecked Sendable {
    /// When its first sample was, by macOS's own stamp, in seconds of the
    /// Mac's clock; nil where macOS gave none.
    var heard: Double?
}

extension AudioTimeStamp {
    var seconds: Double? {
        mFlags.contains(.hostTimeValid) && mHostTime > 0 ? AVAudioTime.seconds(forHostTime: mHostTime) : nil
    }
}

/// The one clock both sides of a session are timed by: seconds since it began
/// to listen, pauses left out.
final class SessionTime: Sendable {
    private let now: @Sendable () -> Double
    private let state = OSAllocatedUnfairLock(initialState: (before: 0.0, since: Double?.none))

    /// `now` is the Mac's clock, by which macOS stamps sound.
    init(now: @escaping @Sendable () -> Double = { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }) { self.now = now }

    func run() { state.withLock { if $0.since == nil { $0.since = now() } } }
    func rest() { state.withLock { $0 = ($0.before + ($0.since.map { now() - $0 } ?? 0), nil) } }

    /// Where in the session sound of that `length` belongs that arrives now.
    /// Nil if it was heard before the session began or while it was paused,
    /// however late it comes. Without a stamp, or with one that can't be
    /// right, it goes by when it arrives, which isn't sure.
    func place(heard: Double?, length: Double) -> (start: Double, isSure: Bool)? {
        state.withLock {
            guard let since = $0.since else { return nil }
            let now = now()
            if let heard, (now - 10...now + 1).contains(heard) {
                return heard < since ? nil : ($0.before + heard - since, true)
            }
            return ($0.before + max(now - length - since, 0), false)
        }
    }
}

/// Where in the session each moment of one side's sound belongs. The
/// recognizer counts the sound it is given, one buffer right after another,
/// so whatever a side misses would put all its later words too early.
struct SoundTimes {
    /// Sound that follows on without a gap.
    private struct Stretch {
        /// Seconds of sound given before it, and where in the session it begins.
        let given: Double, start: Double
        let isSure: Bool
        /// Whether sound is missing before it.
        let isAfterGap: Bool
    }

    /// Farther off than this it is a gap, and not the count and the clock drifting apart.
    private static let gap = 0.25
    /// The recognizer's times are only good to about this much around a gap.
    private static let nearGap = 0.5
    private var stretches: [Stretch] = []
    private var given = 0.0
    private var lastStart = 0.0

    mutating func add(length: Double, start: Double, isSure: Bool) {
        defer { given += length }
        guard let last = stretches.last else {
            lastStart = start
            return stretches.append(Stretch(given: given, start: start, isSure: isSure, isAfterGap: false))
        }
        let expected = last.start + given - last.given, off = start - expected
        // The time of arrival is too rough for anything but a gap. And time
        // never runs backward: it stands still until the clock has caught up.
        let moves = isSure ? abs(off) > 0.05 : off > Self.gap
        let place = moves ? max(start, lastStart) : expected
        if moves || isSure != last.isSure {
            stretches.append(Stretch(given: given, start: place, isSure: isSure, isAfterGap: moves && abs(off) > Self.gap))
        }
        lastStart = place
    }

    /// Where in the session a moment belongs that the recognizer puts at
    /// `time`, and whether that is sure enough to compare it with the other side.
    func place(_ time: Double) -> (time: Double, isSure: Bool) {
        guard let i = stretches.lastIndex(where: { $0.given <= time }) ?? stretches.indices.first else { return (time, false) }
        let stretch = stretches[i], next = i + 1 < stretches.count ? stretches[i + 1] : nil
        let place = min(stretch.start + max(time - stretch.given, 0), next?.start ?? .infinity)
        let isNearGap = stretch.isAfterGap && time - stretch.given < Self.nearGap || next.map { $0.isAfterGap && $0.given - time < Self.nearGap } ?? false
        return (place, stretch.isSure && !isNearGap)
    }
}
