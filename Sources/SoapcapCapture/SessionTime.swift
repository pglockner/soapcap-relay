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
    let now: @Sendable () -> Double
    private let state = OSAllocatedUnfairLock(initialState: (before: 0.0, since: Double?.none))

    /// `now` is the Mac's clock, by which macOS stamps sound.
    init(now: @escaping @Sendable () -> Double = { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }) { self.now = now }

    func run() { state.withLock { if $0.since == nil { $0.since = now() } } }
    func rest() { state.withLock { $0 = ($0.before + ($0.since.map { now() - $0 } ?? 0), nil) } }

    /// Where in the session sound of that `length` belongs that arrives now.
    /// Nil if it was heard before the session began or while it was paused,
    /// however late it comes. Without a stamp to be trusted it goes by when it
    /// arrives, which isn't sure.
    func place(heard: Double?, length: Double) -> (start: Double, isSure: Bool)? {
        state.withLock {
            guard let since = $0.since else { return nil }
            if let heard { return heard < since ? nil : ($0.before + heard - since, true) }
            return ($0.before + max(now() - length - since, 0), false)
        }
    }
}

/// Whether one source's stamps can be right. Sound can come late when the Mac
/// is busy, and its stamp is right all the same. But a source that has only
/// ever been late isn't held up: it stamps wrongly, and by its stamps the first
/// seconds of a session, and those after each pause, would count as before it.
struct Stamps {
    /// Seconds within which sound normally comes, and for how long it can be held up.
    private static let normal = 1.0, heldUp = 10.0
    private var lastOnTime: Double?

    /// `heard`, if it can be right for sound that comes `now`.
    mutating func trusted(_ heard: Double?, arriving now: Double) -> Double? {
        guard let heard, (now - Self.heldUp...now + Self.normal).contains(heard) else { return nil }
        if heard > now - Self.normal { lastOnTime = now }
        guard let lastOnTime, now - lastOnTime < Self.heldUp else { return nil }
        return heard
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
        return (place, stretch.isSure && !isNearGap(time, from: i))
    }

    /// Whether sound is missing just before or after `time`, which is in
    /// stretch `i`. There can be other stretches between it and the gap.
    private func isNearGap(_ time: Double, from i: Int) -> Bool {
        for stretch in stretches[...i].reversed() {
            if time - stretch.given >= Self.nearGap { break }
            if stretch.isAfterGap { return true }
        }
        for stretch in stretches[(i + 1)...] {
            if stretch.given - time >= Self.nearGap { break }
            if stretch.isAfterGap { return true }
        }
        return false
    }
}
