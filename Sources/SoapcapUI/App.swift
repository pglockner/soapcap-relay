import AppKit
import SoapcapCore
import SwiftUI

/// Quitting: whether to ask first, what has to finish before the app goes,
/// and what is cleared away as it does.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// What has to finish before the app goes, if anything has.
    @MainActor static var beforeQuit: (() async -> Void)?
    /// The session on screen, asked about and told when the app quits.
    @MainActor static var session: SessionModel?
    var uninstaller = Uninstaller()

    /// Nothing an earlier run fetched is kept, nor anything an earlier
    /// version left that this one no longer uses.
    func applicationWillFinishLaunching(_ notification: Notification) {
        uninstaller.removeCache()
        uninstaller.removeRetired()
    }

    func applicationWillTerminate(_ notification: Notification) {}

    /// A question here is an `NSAlert` run with `runModal()`: the window may
    /// be closed, and the checks answer it without showing it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let beforeQuit = Self.beforeQuit else { return .terminateNow }
        Task { @MainActor in
            await beforeQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

public struct SoapcapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = SessionModel()

    public init() {}

    public var body: some Scene {
        WindowGroup("Soapcap", id: SessionMenu.window) {
            ContentView().environmentObject(model)
                .frame(minWidth: 560, minHeight: 420)
                // Installed, removed or found faulty: De-identify and the
                // banner follow. After the hop, since this fires before the change.
                .onReceive(ModelSetup.shared.$state) { _ in Task { @MainActor in model.refreshDeidentify() } }
                // De-identify by default turned on or off: the session on
                // screen follows. Any setting's change is told; the model
                // looks for that one. Looked at again as the window comes
                // back, in case it was turned while the window was closed.
                .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
                    Task { @MainActor in model.deidentifySettingChanged() }
                }
                .onAppear { model.deidentifySettingChanged() }
                .task { AppDelegate.beforeQuit = { [model] in await model.draftRun.stop().value } }
                .task { model.setUpIfNeeded() }
        }
        // Tall enough the first time for the setup screen to show every row.
        .defaultSize(width: 640, height: 600)
        .commands {
            CommandGroup(replacing: .appInfo) {
                AboutCommand()
                AcknowledgementsCommand()
            }
            HelpCommands()
        }
        Window("Acknowledgements", id: "acknowledgements") { AcknowledgementsView() }
        Window("Soapcap Help", id: HelpView.window) { HelpView() }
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
        Settings { SettingsView(test: model.modelTest, deidentifyTest: model.deidentifyTest, stop: { [model] in await model.draftRun.stop().value }) }
    }
}
