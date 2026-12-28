import AppKit
import SoapcapCore

/// Only one copy of Relay runs at a time. Each has the transcripts in memory
/// and writes them as it has them, so a second one would bring back what the
/// first has deleted.
@MainActor public struct OnlyCopy {
    /// A file the copy that is open holds on to.
    var lock: URL
    /// Brings up another copy that is open; nil when there is none.
    var other: () -> (() -> Void)?

    /// Whether this is the only one. Asked before anything else is done: if
    /// it isn't, it says so, brings up the one that is open, and is to end.
    public static func isThis() -> Bool {
        let app = AppIdentity.current
        // macOS never clears this folder of its own accord, as it does the
        // temporary one, and Uninstall takes what is there of the app's.
        let place = Uninstaller.userCache ?? FileManager.default.temporaryDirectory
        return OnlyCopy(lock: place.appending(path: "\(app.bundleID)/open"), other: { running(app).map { copy in { bringUp(copy) } } }).claim()
    }

    /// Whether this copy may go on.
    func claim() -> Bool {
        // macOS knows of any copy that has opened, also of 0.1.0, which holds
        // no lock. Of two that are only just opening the lock lets one through.
        if other() == nil, let hold = Self.hold(lock) {
            Self.held = hold
            return true
        }
        let note = NSAlert()
        note.messageText = "Soapcap Relay is already open"
        note.informativeText = "Only one copy can be open at a time. To use this one, quit the other first, then open this one again."
        note.addButton(withTitle: "OK")
        NSApplication.shared.activate()
        note.runModal()
        other()?()
        return false
    }

    // MARK: the lock

    private static var held: Hold?

    /// The lock, for as long as this is kept. macOS lets go of it however the
    /// app ends.
    final class Hold: Sendable {
        /// Nil where there was no file to lock, which is no reason not to open.
        private let file: Int32?
        init(_ file: Int32?) { self.file = file }
        deinit { if let file { close(file) } }
    }

    /// Nil when another copy has it.
    nonisolated static func hold(_ lock: URL) -> Hold? {
        try? FileManager.default.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true)
        let file = open(lock.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard file >= 0 else { return Hold(nil) }
        if flock(file, LOCK_EX | LOCK_NB) == 0 { return Hold(file) }
        let isTaken = errno == EWOULDBLOCK
        close(file)
        return isTaken ? nil : Hold(nil)
    }

    // MARK: the other copy

    /// Another copy that has opened. One that is only just opening, or that
    /// is saying it won't, hasn't.
    private static func running(_ app: AppIdentity) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            .first { $0.processIdentifier != getpid() && $0.isFinishedLaunching }
    }

    /// Opened again, as from the Dock, it also brings back a window that was
    /// closed. This copy ends next, so it waits for that to have been done.
    private static func bringUp(_ copy: NSRunningApplication) {
        guard let place = copy.bundleURL, place != Bundle.main.bundleURL else {
            NSApplication.shared.yieldActivation(to: copy)
            _ = copy.activate(from: .current)
            return
        }
        let done = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: place, configuration: NSWorkspace.OpenConfiguration()) { _, _ in done.signal() }
        _ = done.wait(timeout: .now() + 5)
    }
}
