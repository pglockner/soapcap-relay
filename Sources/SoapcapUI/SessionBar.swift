import SwiftUI

/// The bar across the top of the window: the app's icon, the three steps of
/// a session with the one in hand picked out, and the way to the recent
/// transcripts, the checks and Settings.
struct SessionBar: ToolbarContent {
    @ObservedObject var m: SessionModel
    /// The window is too narrow for the whole Recent pill.
    var narrow = false

    var body: some ToolbarContent {
        // The icon alone: the name and the Recent button don't both fit at
        // the window's smallest.
        ToolbarItem(placement: .navigation) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 22, height: 22)
                .accessibilityLabel("Soapcap Relay")
                // A bar item takes the clicks that land on it; the icon gives
                // them back, so that the window can be dragged by it.
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
        }
        // An icon is not a control, so it gets no glass behind it.
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .principal) {
            StageBar(stage: m.phase == .recent ? nil : m.stage, canGo: { m.canGo(to: $0) }, go: { m.go(to: $0) })
        }
        ToolbarItem(placement: .primaryAction) { RecentButton(m: m, narrow: narrow) }
        ToolbarItemGroup(placement: .primaryAction) {
            // A warning sign in orange when the last check found something
            // in the way: a different shape, not only a different color.
            Button("Check", systemImage: m.needsAttention ? "exclamationmark.triangle.fill" : "checklist") { m.diagnose() }
                .foregroundStyle(m.needsAttention ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                .disabled(!m.canCheck)
                .help(m.needsAttention ? "Something needs attention. Click to see what"
                      : "Check that Relay can hear both sides")
                .accessibilityValue(m.needsAttention ? "needs attention" : "")
            SettingsLink { Label("Settings", systemImage: "gearshape") }
                .help("Settings")
        }
    }
}

/// Record, Transcript, Hand off: where a session is, and the way back to the
/// Ready screen and, from Hand off, to the transcript. Drawn as Activity
/// Monitor's segments are: the step in hand on a pill, the ones that can be
/// gone to at full strength, and the rest dimmed, as a segment that can't be
/// picked is.
struct StageBar: View {
    /// Nil on the list of recent transcripts, which is no step of a session.
    let stage: SessionModel.Stage?
    let canGo: (SessionModel.Stage) -> Bool
    let go: (SessionModel.Stage) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SessionModel.Stage.allCases, id: \.self) { step in
                // Only a step that can be gone to is a button: a disabled
                // one would gray out the step the session is on.
                if canGo(step) {
                    PillButton(showsAtRest: false, action: { go(step) }) { label(step) }
                        .help(step == .record ? "Back to the Ready screen" : "Go to the \(Self.title(step).lowercased())")
                } else {
                    label(step).gesture(WindowDragGesture()).allowsWindowActivationEvents(true)
                }
            }
        }
        // The pill of the step in hand sits just inside the bar's own.
        .padding(.horizontal, 4)
    }

    private func label(_ step: SessionModel.Stage) -> some View {
        Text(Self.title(step))
            // Secondary, not tertiary: tertiary gray on the bar's glass fell
            // to about 2:1 in dark mode.
            .foregroundStyle(step == stage || canGo(step) ? .primary : .secondary)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(.primary.opacity(step == stage ? 0.1 : 0), in: Capsule())
            .accessibilityValue(step == stage ? "current step" : canGo(step) ? "" : "not available")
    }

    static func title(_ step: SessionModel.Stage) -> String {
        switch step {
        case .record: "Record"
        case .transcript: "Transcript"
        case .handoff: "Hand off"
        }
    }
}
