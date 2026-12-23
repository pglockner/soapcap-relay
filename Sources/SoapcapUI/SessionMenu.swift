import AppKit
import SwiftUI

/// What the time in the menu bar opens: the way back to the window, and
/// pausing. Stopping is left to the window, where it is red.
struct SessionMenu: View {
    /// The id of the session's window.
    static let window = "session"

    @ObservedObject var m: SessionModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Show Soapcap Relay") {
            NSApp.activate()
            openWindow(id: Self.window)
        }
        if m.phase == .paused {
            Button("Resume") { m.resume() }
        } else {
            Button("Pause") { m.pause() }
        }
    }
}
