import AppKit
import SoapcapCore
import SwiftUI

/// What the app leaves on a Mac, and removing it.
struct Uninstaller {
    var bundleID = Uninstaller.identity(of: .main)
    var library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
    var app = Bundle.main.bundleURL
    /// A cache macOS keeps for each user outside the Library. What it compiles
    /// for an app's drawing goes there, in a folder named for the app.
    var systemCache: URL? = {
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &path, path.count) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }()

    /// Drops the settings kept under a bundle ID.
    var dropSettings: (String) -> Void = { UserDefaults.standard.removePersistentDomain(forName: $0) }
    /// Has macOS forget the permissions given to a bundle ID.
    var resetPermissions: (String) -> Void = { bundleID in
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "All", bundleID]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        if (try? reset.run()) != nil { reset.waitUntilExit() }
    }

    /// Whose folders and settings these are: the app's, also for a copy run
    /// from the package, which has no Info.plist to say so.
    static func identity(of bundle: Bundle) -> String { bundle.bundleIdentifier ?? "com.jukenzie.soapcap-relay" }

    /// Where macOS files what the app fetches. The app has no use for it.
    var cache: URL { library.appending(path: "Caches/\(bundleID)") }

    /// The model it downloaded.
    var models: URL { library.appending(path: "Application Support/Soapcap Relay") }

    /// Every place the app, or macOS on its behalf, may have put something.
    var places: [URL] {
        [models,
         cache,
         library.appending(path: "HTTPStorages/\(bundleID)"),
         library.appending(path: "Saved Application State/\(bundleID).savedState")]
            + [systemCache?.appending(path: bundleID)].compactMap { $0 }
    }

    /// Deletes the cache. Done whenever the app opens, so that nothing
    /// fetched in one run is still on disk in the next.
    func removeCache() { try? FileManager.default.removeItem(at: cache) }

    /// Those of them that are there.
    var leftovers: [URL] { places.filter { FileManager.default.fileExists(atPath: $0.path) } }

    /// How much disk the model takes.
    var bytes: Int64 {
        let files = FileManager.default.enumerator(at: models, includingPropertiesForKeys: [.fileSizeKey])
        return files?.compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } }
            .reduce(0) { $0 + Int64($1) } ?? 0
    }

    var summary: String {
        "This removes the model Soapcap Relay downloaded (\(bytes.formatted(.byteCount(style: .file)))), its settings, and its Microphone and System Audio Recording permissions, then moves Soapcap Relay to the Trash."
    }

    /// Deletes the leftovers, and returns any that would not go.
    @discardableResult
    func removeData() -> [URL] {
        leftovers.filter { (try? FileManager.default.removeItem(at: $0)) == nil }
    }

    /// Drops the app's settings and has macOS forget its permissions.
    func forget() {
        dropSettings(bundleID)
        resetPermissions(bundleID)
    }
}

/// The button in Settings that removes the app and everything it put on the Mac.
struct UninstallButton: View {
    let session: SessionModel

    var body: some View {
        Button { ask() } label: { Text("Uninstall Soapcap Relay…").foregroundStyle(.red) }
    }

    /// Asks, saying too what an open session would lose, and says whether to
    /// go ahead. On a yes the session is let go there and then, so that
    /// quitting has nothing left to ask about.
    @MainActor static func confirm(_ uninstaller: Uninstaller, leaving session: SessionModel) -> Bool {
        let question = NSAlert()
        question.alertStyle = .warning
        question.messageText = "Uninstall Soapcap Relay?"
        question.informativeText = uninstaller.summary
            + (session.wouldLoseSession ? "\n\nThe session that’s open hasn’t been handed off or saved, and will be lost." : "")
        // Beside a destructive button macOS gives Return to neither; Escape is Cancel's.
        question.addButton(withTitle: "Cancel")
        question.addButton(withTitle: "Uninstall").hasDestructiveAction = true
        guard question.runModal() == .alertSecondButtonReturn else { return false }
        session.newSession()
        return true
    }

    @MainActor private func ask(_ uninstaller: Uninstaller = Uninstaller()) {
        guard Self.confirm(uninstaller, leaving: session) else { return }
        Task { @MainActor in
            uninstaller.removeData()
            uninstaller.forget()
            NSWorkspace.shared.recycle([uninstaller.app]) { _, error in
                DispatchQueue.main.async {
                    if error != nil {
                        // An app opened straight from a download runs from a place it can't be binned from.
                        let last = NSAlert()
                        last.messageText = "One step left"
                        last.informativeText = "Everything Soapcap Relay downloaded is gone. Drag Soapcap Relay itself to the Trash to finish."
                        last.runModal()
                    }
                    // A quit that waited for anything would wait for ever: nothing
                    // more on the main queue runs until this returns.
                    AppDelegate.beforeQuit = nil
                    NSApp.terminate(nil)
                }
            }
        }
    }
}
