import AppKit
import SoapcapCore
import SwiftUI

/// What the app leaves on a Mac, and removing it.
struct Uninstaller {
    var bundleID = AppIdentity.current.bundleID
    var library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
    var app = Bundle.main.bundleURL
    /// A cache macOS keeps for each user outside the Library. What it compiles
    /// for an app's drawing goes there, in a folder named for the app.
    var systemCache = userCache
    static let userCache: URL? = {
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &path, path.count) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }()

    /// Deletes the key to the kept transcripts. It has no default: the real
    /// one is in the keychain of whoever is at the Mac; see `ofTheApp`.
    var deleteKey: () throws -> Void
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

    /// Where macOS files what the app fetches. The app has no use for it.
    var cache: URL { library.appending(path: "Caches/\(bundleID)") }

    /// The model it downloaded, and the transcripts it keeps.
    var models: URL { library.appending(path: "Application Support/\(AppIdentity(bundleID: bundleID).folder)") }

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

    /// How much disk the model takes, near enough: transcripts are small.
    var bytes: Int64 {
        let files = FileManager.default.enumerator(at: models, includingPropertiesForKeys: [.fileSizeKey])
        return files?.compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } }
            .reduce(0) { $0 + Int64($1) } ?? 0
    }

    var summary: String {
        "This removes the model Soapcap Relay downloaded (\(bytes.formatted(.byteCount(style: .file)))), your recent transcripts, its settings, and its Microphone and System Audio Recording permissions, then moves Soapcap Relay to the Trash."
    }

    /// What would not go.
    struct Left: Equatable {
        var places: [URL] = []
        var key = false
        /// Whether transcripts are among it.
        var transcripts = false
    }

    /// Deletes the key to the transcripts and then the leftovers. The key is
    /// first: without it a file that is left can't be read. If the key won't
    /// go, the files do all the same.
    @discardableResult
    func removeData() -> Left {
        let keyIsLeft = (try? deleteKey()) == nil
        let places = leftovers.filter { (try? FileManager.default.removeItem(at: $0)) == nil }
        let recent = models.appending(path: "recent").path
        // One that is there and can't be looked into counts as full.
        let transcripts = (try? FileManager.default.contentsOfDirectory(atPath: recent)).map { !$0.isEmpty } ?? FileManager.default.fileExists(atPath: recent)
        return Left(places: places, key: keyIsLeft, transcripts: transcripts)
    }

    /// What there is left to say and do, if anything.
    static func lastWords(_ left: Left, binned: Bool) -> (title: String, text: String)? {
        var said: [String] = []
        if !left.places.isEmpty {
            let one = left.places.count == 1
            said.append("Relay couldn’t delete \(one ? "one of its folders" : "\(left.places.count) of its folders"). Choose Show in Finder, and drag \(one ? "it" : "them") to the Trash.")
            if left.transcripts {
                said.append("Your transcripts are still there, encrypted. \(left.key ? "Their key is still in the keychain too." : "Their key is gone, so nobody can open them.")")
            }
        }
        if left.key, !left.transcripts { said.append("The key to your transcripts is still in the keychain. With the transcripts gone, it opens nothing.") }
        if !said.isEmpty { return ("Not everything could be removed", (said + (binned ? [] : ["Drag Soapcap Relay itself to the Trash too."])).joined(separator: "\n\n")) }
        // An app opened straight from a download runs from a place it can't be binned from.
        return binned ? nil : ("One step left", "Everything Soapcap Relay downloaded or kept is gone. Drag Soapcap Relay itself to the Trash to finish.")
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

    /// Removes everything, the app itself last, and says so if something is
    /// still there. `bin` moves the app to the Trash, and tells whether it
    /// went; `show` shows in Finder what is left.
    @MainActor static func carryOut(_ uninstaller: Uninstaller, bin: (URL) async -> Bool, show: ([URL]) -> Void) async {
        let left = uninstaller.removeData()
        uninstaller.forget()
        guard let words = await Uninstaller.lastWords(left, binned: bin(uninstaller.app)) else { return }
        let last = NSAlert()
        (last.messageText, last.informativeText) = words
        if !left.places.isEmpty { last.addButton(withTitle: "Show in Finder") }
        last.addButton(withTitle: left.places.isEmpty ? "OK" : "Done")
        if last.runModal() == .alertFirstButtonReturn, !left.places.isEmpty { show(left.places) }
    }

    /// Asks, saying too what would be lost, and says whether to go ahead. On a
    /// yes everything ends there and then, so that nothing is written after
    /// it, and quitting has nothing left to ask about.
    @MainActor static func confirm(_ uninstaller: Uninstaller, leaving session: SessionModel) -> Bool {
        let question = NSAlert()
        question.alertStyle = .warning
        question.messageText = "Uninstall Soapcap Relay?"
        let waiting = session.recent.sessions.count { $0.details.handedOff == nil }
        question.informativeText = [uninstaller.summary,
                                    waiting == 0 ? nil : waiting == 1 ? "1 transcript hasn’t been handed off, and will be lost."
                                        : "\(waiting) transcripts haven’t been handed off, and will be lost.",
                                    session.recording == nil ? nil : "The session being recorded will be lost."]
            .compactMap { $0 }.joined(separator: "\n\n")
        // Beside a destructive button macOS gives Return to neither; Escape is Cancel's.
        question.addButton(withTitle: "Cancel")
        question.addButton(withTitle: "Uninstall").hasDestructiveAction = true
        guard question.runModal() == .alertSecondButtonReturn else { return false }
        session.endEverything()
        return true
    }

    @MainActor private func ask(_ uninstaller: Uninstaller = .ofTheApp) {
        guard Self.confirm(uninstaller, leaving: session) else { return }
        Task { @MainActor in
            await Self.carryOut(uninstaller, bin: { (try? await NSWorkspace.shared.recycle([$0])) != nil },
                                show: { NSWorkspace.shared.activateFileViewerSelecting($0) })
            NSApp.terminate(nil)
        }
    }
}
