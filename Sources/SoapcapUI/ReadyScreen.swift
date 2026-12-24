import SwiftUI

/// Before a session: laid out as the session it leads to, with the clock
/// where it will run and what to see to first where the lines heard will
/// appear.
struct ReadyScreen: View {
    @EnvironmentObject var m: SessionModel
    /// Asking whether to record though the model can't take the names out yet.
    @State private var warns = false

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            SessionClock(title: "Ready for a session", symbol: "microphone", tint: .secondary, elapsed: 0, isWaiting: true)
            HStack {
                Button("Start session") { start() }.keyboardShortcut(.defaultAction)
                // Only when the last look over the Mac found something in
                // the way; the bar's Check is there for the rest of the time.
                if m.needsAttention {
                    Button { m.diagnose() } label: {
                        Label {
                            Text("See what needs attention")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                }
            }
            // The room of the line under the buttons once a session runs.
            Text(" ").hidden()
            Spacer()
            VStack(spacing: 10) {
                Text("Use headphones, and turn on Do Not Disturb.").foregroundStyle(.secondary)
                MuteReminder()
                if Beta.isBeta(AppVersion.current.marketing) {
                    HStack(spacing: 6) {
                        BetaBadge()
                        Text("Read each transcript before you hand it off.").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: LiveStrip.height)
        }
        .frame(maxWidth: .infinity)
        // It can still be started: a client may be waiting.
        .alert("The de-identification model isn't ready", isPresented: $warns) {
            Button("Cancel", role: .cancel) {}
            Button("Start anyway") { m.start() }
        } message: {
            Text("You can record now. The transcript can't be handed off until the model is on this Mac.")
        }
    }

    private func start() {
        m.refreshDeidentify()
        if m.availability == .ready { m.start() } else { warns = true }
    }
}
