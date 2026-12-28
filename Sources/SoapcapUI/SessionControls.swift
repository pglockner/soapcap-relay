import SwiftUI

// What more than one screen of a session shows.

/// Ends a session. A session that is stopped can't be taken up again, so the
/// button is red and Return doesn't press it.
struct StopButton: View {
    let action: () -> Void

    var body: some View {
        Button("Stop", action: action).buttonStyle(.borderedProminent).tint(.red)
    }
}

/// Leaves the open transcript, which is kept, and deletes it if asked to.
/// Stands here until the list of recent transcripts has these.
struct LeaveButtons: View {
    @ObservedObject var m: SessionModel
    @State private var asks = false

    var body: some View {
        Button("Delete…") { asks = true }.foregroundStyle(.red)
            .alert("Delete this transcript?", isPresented: $asks) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { if let id = m.session?.id { m.delete(id) } }
            } message: {
                Text(m.isHandedOff ? "It can’t be got back." : "It hasn’t been handed off, and it can’t be got back.")
            }
        Button("New session") { m.newSession() }
    }
}
