import AppKit
import SoapcapCore
import SwiftUI

/// Quitting: whether to ask first, and what is cleared away as the app goes.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The session on screen, asked about and told when the app quits.
    @MainActor static var session: SessionModel?
    var uninstaller = Uninstaller()

    /// Nothing an earlier run fetched is kept.
    func applicationWillFinishLaunching(_ notification: Notification) {
        uninstaller.removeCache()
    }

    func applicationWillTerminate(_ notification: Notification) {
        Self.session?.clearClipboard()
    }

    /// A question here is an `NSAlert` run with `runModal()`: the window may
    /// be closed, and the checks answer it without showing it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.session?.wouldLoseSession == true {
            let question = NSAlert()
            question.alertStyle = .warning
            question.messageText = "Quit and lose this session?"
            question.informativeText = "It hasn’t been handed off or saved, and it can’t be got back."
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

public struct SoapcapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = SessionModel()
    private let testSessions = TestSession.all()

    public init() {}

    public var body: some Scene {
        WindowGroup("Soapcap Relay", id: SessionMenu.window) {
            ContentView().environmentObject(model)
                .frame(minWidth: 560, minHeight: 420)
                .task {
                    AppDelegate.session = model
                    model.setUpIfNeeded()
                }
        }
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
