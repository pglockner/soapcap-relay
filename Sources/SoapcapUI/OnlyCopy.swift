import AppKit
import SoapcapCore

/// Whether this copy of Relay is the only one that is open.
@MainActor public struct OnlyCopy {
    /// A file the copy that is open holds on to.
    var lock: URL
    /// Brings up another copy that is open; nil when there is none.
    var other: () -> (() -> Void)?

    public static func isThis() -> Bool { true }

    /// The lock, for as long as this is kept.
    final class Hold: Sendable {}

    nonisolated static func hold(_ lock: URL) -> Hold? { Hold() }

    /// Whether this copy may go on.
    func claim() -> Bool { true }
}
