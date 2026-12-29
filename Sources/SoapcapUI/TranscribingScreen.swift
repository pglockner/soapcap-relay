import SwiftUI

/// While a session is heard, or paused: the clock, the buttons, and the
/// last few lines from each side.
struct TranscribingScreen: View {
    @EnvironmentObject var m: SessionModel
    let isPaused: Bool

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            if isPaused {
                SessionClock(title: "Paused", symbol: "pause.circle.fill", tint: .orange, elapsed: m.elapsed)
            } else {
                // Nothing is recorded: the app listens, and what it hears becomes text.
                SessionClock(title: "Transcribing", symbol: "microphone.fill", tint: .red, elapsed: m.elapsed, isLive: true,
                             signal: m.canBegin ? .go : nil)
            }
            HStack {
                if isPaused {
                    Button("Resume") { m.resume() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Pause") { m.pause() }
                }
                StopButton { m.stop() }
            }
            // One line in either state, so the clock and the buttons stay put.
            if isPaused {
                Text("Nothing is being captured.").foregroundStyle(.secondary)
            } else {
                MuteReminder()
            }
            Spacer()
            LiveStrip(lines: m.liveLines).opacity(isPaused ? 0.5 : 1)
        }.frame(maxWidth: .infinity)
    }
}

/// Muting in the call app doesn't reach Relay, which hears the microphone
/// itself.
struct MuteReminder: View {
    var body: some View {
        Text("Muting the call does not mute your mic in Relay. Use Pause instead.")
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}
