import AppKit
import SwiftUI

/// What a session is doing, and how long it has run: the time on a line of
/// its own, large enough to read from across a desk.
struct SessionClock: View {
    let title: String
    let symbol: String
    let tint: Color
    /// Seconds transcribed so far.
    let elapsed: Int
    /// Whether the symbol moves, as it does while the app is listening.
    var isLive = false
    /// Whether the session has yet to start: the time stands back until it runs.
    var isWaiting = false
    /// What those in the room have to notice, in place of the title.
    var signal: Signal?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 2) {
            // Both are there throughout, so that one can fade into the other.
            ZStack {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(tint)
                        .symbolEffect(.breathe, isActive: isLive && signal == nil && !reduceMotion)
                }
                .font(.title3)
                .opacity(signal == nil ? 1 : 0).accessibilityHidden(signal != nil)
                switch signal {
                case .wait: SignalTitle(words: "Wait to begin…", symbol: "microphone", tint: .caution, pulses: !reduceMotion)
                case .go: SignalTitle(words: "You can begin", symbol: "microphone.fill", tint: .go)
                case nil: EmptyView()
                }
            }
            .animation(.easeInOut(duration: 0.5), value: signal)
            // The symbols and the titles differ in height; the clock stays put.
            .frame(height: 20)
            Text(Self.text(elapsed))
                .font(.system(size: 56, weight: .light))
                .monospacedDigit()
                .contentTransition(.numericText())
                // Secondary, not tertiary: tertiary gray at this size fell
                // below 3:1 against the window in dark mode.
                .foregroundStyle(isWaiting ? .secondary : .primary)
        }
        .accessibilityElement(children: .combine)
    }

    enum Signal { case wait, go }

    /// "12:34", and "75:10" for a session past the hour.
    static func text(_ elapsed: Int) -> String {
        String(format: "%02d:%02d", elapsed / 60, elapsed % 60)
    }
}

/// Whether to wait or to begin, for someone who is looking at the call: large,
/// in one color, and fading in and out while it says to wait.
private struct SignalTitle: View {
    let words: String
    let symbol: String
    let tint: Color
    var pulses = false

    var body: some View {
        if pulses { Pulsing(content: title).fixedSize().accessibilityRepresentation { title } } else { title }
    }

    private var title: some View {
        Label(words, systemImage: symbol)
            .font(.title.weight(.semibold))
            .foregroundStyle(tint)
            .fixedSize()
    }
}

/// Fades what it holds slowly in and out. SwiftUI would draw every frame of
/// that itself, which took a whole core just when a slow start needs it; here
/// it is handed to macOS once.
private struct Pulsing<Content: View>: NSViewRepresentable {
    let content: Content

    func makeNSView(context: Context) -> NSView { Host(rootView: content) }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Host: NSHostingView<Content> {
        /// A view that comes back to a window has lost its animations.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            wantsLayer = true
            let fade = CABasicAnimation(keyPath: "opacity")
            (fade.fromValue, fade.toValue) = (1, 0.25)
            // There and back in 1.3 s; flashing more than three times a
            // second can set off a seizure.
            fade.duration = 0.65
            fade.autoreverses = true
            fade.repeatCount = .infinity
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer?.add(fade, forKey: "pulse")
        }
    }
}
