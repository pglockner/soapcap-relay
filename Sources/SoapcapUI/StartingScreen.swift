import SoapcapCapture
import SwiftUI

/// Between Start and the first moment that is heard: laid out as the session
/// it leads to, so that nothing moves when it begins.
struct StartingScreen: View {
    /// How far the wait has got: most are over before anyone has read a word.
    enum Wait { case short, noticeable, long }

    @EnvironmentObject var m: SessionModel
    let waitsFor: CaptureWait
    @State private var wait = Wait.short

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            SessionClock(title: "", symbol: "microphone", tint: .secondary, elapsed: 0, isWaiting: true, signal: .wait)
            // The buttons of the session to come, in their places, and both
            // gray: red would look like something to click. Cancel isn't put
            // there: an impatient second click on Start would hit it.
            HStack {
                Button("Pause") {}
                Button("Stop") {}
            }
            .disabled(true)
            // The room of the one line a session has here; the rest runs on
            // below it, so that the clock and the buttons stand where they will.
            Text(" ").hidden().frame(maxWidth: .infinity).overlay(alignment: .top) { below }
            Spacer()
            Color.clear.frame(height: LiveStrip.height).readingBox()
        }
        .frame(maxWidth: .infinity)
        .task {
            for (seconds, next) in [(2, Wait.noticeable), (8, .long)] {
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                wait = next
            }
        }
    }

    private var below: some View {
        VStack(spacing: 12) {
            // Room for two lines, so that Cancel doesn't move under the pointer.
            Text(verbatim: " \n ").hidden().frame(maxWidth: .infinity).overlay(alignment: .top) {
                Text(Self.words(waitsFor, wait)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Escape cancels from the first moment. The button can't be seen,
            // clicked or tabbed to then: a second click on Start mustn't hit it.
            let cancel = Button("Cancel") { m.cancelStart() }.keyboardShortcut(.cancelAction)
            if wait == .short {
                cancel.opacity(0).allowsHitTesting(false).focusable(false).accessibilityHidden(true)
            } else {
                cancel
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    static func words(_ waitsFor: CaptureWait, _ wait: Wait) -> String {
        let nothing = "Nothing is being captured yet."
        let what = switch waitsFor {
        case .lastSession: "the last session to end"
        case .speechModel: "Apple’s speech model"
        case .microphone: "the microphone"
        case .callAudio: "the call’s audio"
        case .microphoneAndCallAudio: "the microphone and the call’s audio"
        }
        return switch wait {
        case .short: nothing
        case .noticeable: "Waiting for \(what). \(nothing)"
        case .long: "Still waiting for \(what). \(nothing)\nYou can wait, or cancel and start again."
        }
    }
}
