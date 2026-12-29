import SoapcapCore
import SwiftUI

/// The window: the screen for where the session has got to, under the bar.
struct ContentView: View {
    @EnvironmentObject var m: SessionModel
    /// The version whose beta notice was last acknowledged.
    @AppStorage(SessionSettings.Key.betaNoticeSeen) private var betaNoticeSeen = ""
    @Environment(\.openWindow) private var openWindow
    /// The tag field that is open, on whichever screen.
    @StateObject private var tagEditor = TagEditor()
    /// The bar can't tell how wide the window is, so it is told.
    @State private var narrowBar = false
    /// The words about days and last days change while nothing else does.
    private let minutes = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var needsNotice: Bool { Beta.needsNotice(version: AppVersion.current.marketing, seen: betaNoticeSeen) }
    /// Where this copy of the app runs from. A preview names another.
    private let path: String

    init(path: String = Bundle.main.bundlePath) { self.path = path }

    /// Nothing is being recorded, there is no transcript on the screen, and
    /// quitting would lose none that isn't saved.
    private var isBeforeASession: Bool {
        if m.recording != nil || m.wouldLoseSession { return false }
        if needsNotice { return true }
        switch m.phase {
        case .idle: return true
        case .checks: return m.transcript.isEmpty
        default: return false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !needsNotice, [.recent, .transcript, .handoff].contains(m.phase) { NowStrip() }
            screen
        }
        // Over everything, so that the list of tags covers what it must and
        // nothing moves to make room for it.
        .overlayPreferenceValue(TagFieldBounds.self) { TagSuggestions(editor: tagEditor, bounds: $0) }
        .environmentObject(tagEditor)
        // A tag half typed is kept on the transcript it was typed on, when
        // another screen or another transcript takes its place.
        .onChange(of: m.phase) { tagEditor.finish() }
        .onChange(of: m.session?.id) { tagEditor.finish() }
        // A tag goes with the last transcript that has it, also from under an
        // open field.
        .onChange(of: m.recent.sessions.map(\.details.tags)) { tagEditor.tagsChanged() }
        .onReceive(minutes) { _ in
            if m.phase != .recording, m.phase != .paused { m.objectWillChange.send() }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < RecentButton.roomForAll } action: { narrowBar = $0 }
        .toolbar { SessionBar(m: m, narrow: narrowBar) }
        // The bar has the app's icon, and no room for its name.
        .toolbar(removing: .title)
        .onAppear { AppDelegate.showWindow = { openWindow(id: SessionMenu.window) } }
    }

    private var screen: some View {
        VStack(alignment: .leading, spacing: 12) {
            // In place of the screen, not a sheet over it: macOS won't quit
            // an app while a sheet is up.
            if needsNotice {
                BetaNoticeView(version: AppVersion.current.marketing) { betaNoticeSeen = AppVersion.current.marketing }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch m.phase {
                case .idle: ReadyScreen()
                case .starting: StartingScreen(waitsFor: m.recording?.waitsFor ?? .lastSession)
                case .recording: TranscribingScreen(isPaused: false)
                case .paused: TranscribingScreen(isPaused: true)
                case .working(let msg): WorkingView(message: msg)
                // A screen of its own for each transcript: nothing typed,
                // asked or scrolled to on one is left for the next one.
                case .transcript: TranscriptScreen().id(m.session?.id)
                case .handoff: HandoffScreen().id(m.session?.id)
                case .recent: RecentScreen()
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
