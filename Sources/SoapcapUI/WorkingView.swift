import SwiftUI

/// The screen while something is in progress.
struct WorkingView: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) { WorkingDots(); Text(message) }
            .font(.title3).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Something is going on: three dots that light up in turn.
struct WorkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "ellipsis")
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeat(.continuous), isActive: !reduceMotion)
            .accessibilityLabel("Working")
    }
}
