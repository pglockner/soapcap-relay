import SwiftUI

/// Between sessions, over the list and the transcripts: that nothing is being
/// recorded, and the next session one click away.
struct NowStrip: View {
    @EnvironmentObject var m: SessionModel

    var body: some View {
        let stopped = m.lastStopped.flatMap { m.recent[$0] }
        HStack(spacing: 8) {
            Group {
                if let stopped {
                    let kept = switch m.entry(stopped).loses {
                    case nil: "It’s in Recent."
                    case .all: "It isn’t saved: it’s gone when you quit Relay."
                    case .latestChanges: "It’s in Recent, but its latest changes aren’t saved."
                    }
                    Text("\(Text("The \(m.recentDates.time(stopped.details.began)) session has stopped.").bold()) \(kept)")
                } else {
                    Text("Not recording.").foregroundStyle(.quiet)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let stopped, m.recent.openID != stopped.id {
                Button("Open it") { m.open(stopped.id) }
            }
            StartButton(title: "Start next session").buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.quaternary.opacity(0.4))
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Starts a session, asking first when the model can't take the names out yet.
/// It can still be started: a client may be waiting.
struct StartButton: View {
    @EnvironmentObject var m: SessionModel
    let title: String
    /// Asking whether to record all the same.
    @State private var warns = false

    var body: some View {
        Button(title) {
            m.refreshDeidentify()
            if m.availability == .ready { m.start() } else { warns = true }
        }
        .alert("The de-identification model isn't ready", isPresented: $warns) {
            Button("Cancel", role: .cancel) {}
            Button("Start anyway") { m.start() }
        } message: {
            Text("You can record now. The transcript can't be handed off until the model is on this Mac.")
        }
    }
}
