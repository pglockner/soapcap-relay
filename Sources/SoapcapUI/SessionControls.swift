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
