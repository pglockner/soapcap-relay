import SwiftUI

/// Before a session: laid out as the session it leads to, with the clock
/// where it will run and what to see to first where the lines heard will
/// appear.
struct ReadyScreen: View {
    @EnvironmentObject var m: SessionModel

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            SessionClock(title: "Ready for a session", symbol: "microphone", tint: .secondary, elapsed: 0, isWaiting: true)
            HStack {
                StartButton(title: "Start session").keyboardShortcut(.defaultAction)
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
            // The room of the line under the buttons once a session runs, where
            // the recent transcripts have their say meanwhile.
            reminder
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
    }

    @ViewBuilder private var reminder: some View {
        if let line = m.recentSummary.reminder {
            let isUrgent = line.kind != .toHandOff
            HStack(spacing: 6) {
                Image(systemName: line.kind == .namesNotRemoved ? "exclamationmark.triangle" : isUrgent ? "exclamationmark.circle.fill" : "flag")
                    .accessibilityHidden(true)
                Text(line.words).fontWeight(isUrgent ? .semibold : .regular)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show") { m.showRecent() }.buttonStyle(.link)
                    .accessibilityLabel("Show recent transcripts")
            }
            .foregroundStyle(isUrgent ? AnyShapeStyle(.urgent) : AnyShapeStyle(.caution))
        } else {
            Text(" ").hidden()
        }
    }
}
