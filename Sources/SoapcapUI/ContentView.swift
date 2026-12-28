import SoapcapCore
import SwiftUI

/// The window: the screen for where the session has got to, under the bar.
struct ContentView: View {
    @EnvironmentObject var m: SessionModel
    /// The version whose beta notice was last acknowledged.
    @AppStorage(SessionSettings.Key.betaNoticeSeen) private var betaNoticeSeen = ""
    @Environment(\.openWindow) private var openWindow
    /// Where this copy of the app runs from. A preview names another.
    private let path: String

    init(path: String = Bundle.main.bundlePath) { self.path = path }

    /// Nothing is being recorded, and there is no transcript.
    private var isBeforeASession: Bool {
        if Beta.needsNotice(version: AppVersion.current.marketing, seen: betaNoticeSeen) { return true }
        switch m.phase {
        case .idle: return true
        case .checks: return m.transcript.isEmpty
        default: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // In place of the screen, not a sheet over it: macOS won't quit
            // an app while a sheet is up.
            if Beta.needsNotice(version: AppVersion.current.marketing, seen: betaNoticeSeen) {
                BetaNoticeView(version: AppVersion.current.marketing) { betaNoticeSeen = AppVersion.current.marketing }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch m.phase {
                case .idle: ReadyScreen()
                case .recording: TranscribingScreen(isPaused: false)
                case .paused: TranscribingScreen(isPaused: true)
                case .working(let msg): WorkingView(message: msg)
                case .transcript: TranscriptScreen()
                case .handoff: HandoffScreen()
                case .error(let msg): ErrorScreen(message: msg)
                case .checks(let checks):
                    ChecksView(checks: checks, deidentifyTest: m.deidentifyTest, setup: m.setup,
                               perform: { m.perform($0) }, again: { m.diagnose() }, back: { m.back() })
                }
            }
            if isBeforeASession, Installation.isNotInstalled(path) { NotInstalledLine() }
        }
        // Against the top left however wide the window is; a screen narrower
        // than the window would otherwise float in the middle.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .toolbar { SessionBar(m: m) }
        // The bar says the app's name itself, beside its icon.
        .toolbar(removing: .title)
        .onAppear { AppDelegate.showWindow = { openWindow(id: SessionMenu.window) } }
    }
}

/// Says that the app was opened where it was downloaded. It blocks nothing.
struct NotInstalledLine: View {
    var body: some View {
        Text("Not installed yet. Quit, drag Soapcap Relay into Applications, and open it from there.")
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}
