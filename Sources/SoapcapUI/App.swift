import AppKit
import SoapcapCore
import SoapcapDeidentify
import SwiftUI

/// Quitting: whether to ask first, and what is cleared away as the app goes.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The session on screen, asked about and told when the app quits.
    @MainActor static var session: SessionModel?
    /// Brings the session's window up, opening it again if it was closed.
    @MainActor static var showWindow: (() -> Void)?
    /// The app's session, with the real keychain and folder. The checks put a
    /// stand-in here before they run the app.
    @MainActor static var makeSession: () -> SessionModel = {
        SessionModel(files: SealedFiles(folder: ModelFiles.ownDirectory.deletingLastPathComponent().appending(path: "recent"), keys: LoginKeychain()))
    }
    var uninstaller = Uninstaller.ofTheApp

    /// Nothing an earlier run fetched is kept.
    func applicationWillFinishLaunching(_ notification: Notification) {
        uninstaller.removeCache()
    }

    func applicationWillTerminate(_ notification: Notification) {
        Self.session?.clearClipboard()
    }

    /// The window only shows the session: closing it ends nothing. macOS
    /// would otherwise quit an app whose one window has closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The Dock icon brings the window back, whatever else is open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Self.showWindow?()
        return true
    }

    /// A question here is an `NSAlert` run with `runModal()`: the window may
    /// be closed, and the checks answer it without showing it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let session = Self.session, session.wouldLoseSession {
            let question = NSAlert()
            question.alertStyle = .warning
            (question.messageText, question.informativeText) = Self.question(about: session)
            question.informativeText += Self.changesLostToo(in: session)
            // Beside a destructive button macOS gives Return to neither; Escape is Cancel's.
            question.addButton(withTitle: "Cancel")
            question.addButton(withTitle: "Quit").hasDestructiveAction = true
            // Quit can be chosen from the Dock with another app in front.
            sender.activate()
            guard question.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        return .terminateNow
    }
}

extension AppDelegate {
    /// Said below the question when it is about more than the latest changes.
    @MainActor private static func changesLostToo(in session: SessionModel) -> String {
        let changed = session.recent.unsaved.filter(session.recent.isKeptAsBefore).count
        guard changed > 0, session.recording != nil || changed < session.recent.unsaved.count else { return "" }
        return " What you last changed in \(changed == 1 ? "1 other transcript" : "\(changed) other transcripts") is lost too."
    }

    /// What quitting now would lose, in the words of the question.
    @MainActor static func question(about session: SessionModel) -> (String, String) {
        // Of the others only the latest change would be lost.
        let changed = session.recent.unsaved.filter(session.recent.isKeptAsBefore)
        let unsaved = session.recent.unsaved.filter { !session.recent.isKeptAsBefore($0) }
        let transcripts = unsaved.count == 1 ? "1 transcript" : "\(unsaved.count) transcripts"
        if session.recording != nil {
            return ("Quit and lose this recording?", unsaved.isEmpty ? "It isn’t kept yet, and it can’t be got back."
                    : "It isn’t kept yet, and neither \(unsaved.count == 1 ? "is" : "are") \(transcripts). They can’t be got back.")
        }
        if unsaved.isEmpty {
            return ("Quit and lose the latest changes?", "What you last changed in \(changed.count == 1 ? "1 transcript" : "\(changed.count) transcripts") couldn’t be saved on this Mac. The rest is kept.")
        }
        let states = unsaved.map { session.recent.state(of: $0) }
        if states.allSatisfy({ $0 == .namesLeft }) {
            // One is named by its day and time, to tell it from the others.
            let one = unsaved.count == 1
            // Not said beside the line below about changes that are lost too.
            let others = changed.isEmpty && session.recent.sessions.contains(where: \.isStored) ? " The others stay in Recent." : ""
            return ("Quit and lose \(transcripts)?", "Names couldn’t be removed from \(one ? session.entry(unsaved[0]).when : transcripts), so \(one ? "it isn’t" : "they aren’t") saved. \(one ? "It" : "They") can’t be got back.\(others)")
        }
        let why = if states.allSatisfy({ $0 == .removingNames }) {
            "Names are still being removed. Once they are, the transcript is kept."
        } else {
            "It couldn’t be saved on this Mac."
        }
        return ("Quit and lose \(transcripts)?", "\(unsaved.count == 1 ? why : "They aren’t saved on this Mac.") What is lost can’t be got back.")
    }
}

extension Uninstaller {
    /// With the real key to delete.
    static var ofTheApp: Uninstaller { Uninstaller(deleteKey: { try LoginKeychain().deleteKey() }) }
}

public struct SoapcapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppDelegate.makeSession()
    private let testSessions = TestSession.all()

    public init() {}

    public var body: some Scene {
        // One window: a second could only show the same session.
        Window("Soapcap Relay", id: SessionMenu.window) {
            ContentView().environmentObject(model)
                .frame(minWidth: 560, minHeight: 420)
                .task {
                    AppDelegate.session = model
                    model.setUpIfNeeded()
                }
        }
        // Its line in the Window menu, which is there while it is closed too.
        .keyboardShortcut("0")
        // Tall enough the first time for the setup screen to show every row.
        .defaultSize(width: 640, height: 600)
        // macOS would keep a picture of the window, session and all, to bring it back.
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .appInfo) {
                AboutCommand()
                AcknowledgementsCommand()
            }
            HelpCommands()
            if !testSessions.isEmpty { TestMenu(m: model, sessions: testSessions) }
        }
        Window("Acknowledgements", id: "acknowledgements") { AcknowledgementsView() }
        Window("Soapcap Relay Help", id: HelpView.window) { HelpView() }
            .defaultSize(width: 800, height: 600)
        Window("Report a Problem", id: ProblemReportView.window) { ProblemReportView() }
            .windowResizability(.contentSize)
        // The session's time, in the menu bar for as long as a session runs:
        // no window covers it there, as the call's window covers this one.
        MenuBarExtra(isInserted: .constant(model.phase == .recording || model.phase == .paused)) {
            SessionMenu(m: model)
        } label: {
            Label {
                Text(SessionClock.text(model.elapsed)).monospacedDigit()
            } icon: {
                Image(systemName: model.phase == .paused ? "pause.fill" : "microphone.fill")
            }
            .labelStyle(.titleAndIcon)
        }
        Settings { SettingsView(session: model) }
    }
}
