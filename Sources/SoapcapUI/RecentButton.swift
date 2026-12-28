import SwiftUI

/// The way to the recent transcripts, in the bar: how many wait to be handed
/// off, and one mark more when something is about to be lost. Closed while a
/// session is heard.
struct RecentButton: View {
    /// The narrowest window whose bar holds the whole pill. Below it the bar
    /// would put the pill, and the buttons beside it, in its overflow menu.
    static let roomForAll: CGFloat = 624

    @ObservedObject var m: SessionModel
    /// The window is too narrow for the whole pill: the word stays, with one
    /// mark and no count.
    var narrow = false

    var body: some View {
        let summary = m.recentSummary
        let unsaved = summary.unnamed > 0 || summary.hasTrouble
        let urgent = unsaved || summary.lastDay > 0
        Button { m.showRecent() } label: {
            HStack(spacing: narrow ? 4 : 5) {
                if !narrow || (!urgent && summary.waiting == 0) {
                    Image(systemName: "clock.arrow.circlepath")
                }
                Text("Recent").fixedSize()
                if summary.waiting > 0, !narrow || !urgent {
                    HStack(spacing: 2) {
                        Image(systemName: "flag")
                        if !narrow { Text("\(summary.waiting)").monospacedDigit() }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.caution)
                }
                // Only one, also in a wide bar.
                if unsaved {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.urgent)
                } else if summary.lastDay > 0 {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.urgent)
                }
            }
            .padding(.horizontal, 4)
            .background(Color.accentColor.opacity(m.phase == .recent ? 0.18 : 0), in: Capsule())
        }
        .disabled(!m.canOpen)
        .help(m.recording == nil ? summary.spoken : "Opens after you stop recording")
        .accessibilityLabel(summary.spoken)
        .accessibilityValue(m.phase == .recent ? "current screen" : "")
        .accessibilityHint(m.recording == nil ? "" : "Opens after you stop recording")
    }
}
