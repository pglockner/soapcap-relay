import SwiftUI

/// The button that tries the de-identification model on a made-up
/// sentence, and what came of it.
struct DeidentifyTestView: View {
    @ObservedObject var test: DeidentifyTest

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            verdict
            HStack(spacing: 8) {
                Button("Test de-identification") { test.start() }.disabled(!test.canStart)
                if test.state == .running { ProgressView().controlSize(.small) }
            }
            Text(test.isBlocked ? "Not while a session is being recorded."
                 : "Removes the name from a made-up sentence and checks that it is gone. It takes a moment, and nothing is kept.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var verdict: some View {
        switch test.state {
        case .good:
            Label {
                Text("Good: the model removed the test name.")
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .missedName:
            problem("Problem: the model did not remove the test name. Read de-identified text with extra care, and tell us with Help › Report a Problem.")
        case .failed(let why):
            problem("Problem: \(why)")
        case .idle, .running:
            EmptyView()
        }
    }

    private func problem(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}
