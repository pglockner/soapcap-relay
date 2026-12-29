import AppKit
import SwiftUI

/// What the menu bar says of a session, from the click on Start: no window
/// covers it there, as the call's window covers this one.
struct SessionMenuLabel: View {
    @ObservedObject var m: SessionModel

    var body: some View {
        Label {
            Text(words).monospacedDigit()
        } icon: {
            Image(systemName: m.phase == .paused ? "pause.fill" : m.phase == .starting ? "microphone" : "microphone.fill")
        }
        .labelStyle(.titleAndIcon)
    }

    var words: String {
        if m.phase == .starting { return "Wait…" }
        return (m.canBegin ? "Begin " : "") + SessionClock.text(m.elapsed)
    }
}

/// What that opens: the way back to the window, and pausing. Stopping is left
/// to the window, where it is red.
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
        if m.phase == .starting {
            Button("Cancel") { m.cancelStart() }
        } else if m.phase == .paused {
            Button("Resume") { m.resume() }
        } else {
            Button("Pause") { m.pause() }
        }
    }
}
