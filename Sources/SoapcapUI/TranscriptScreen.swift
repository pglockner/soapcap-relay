import SwiftUI

/// The transcript once the session has stopped: what couldn't be done with
/// it, what was said, and the way on to handing it off.
struct TranscriptScreen: View {
    @EnvironmentObject var m: SessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Transcript").font(.headline)
            if let blocked = m.blocked {
                BlockedBanner(why: blocked.why, fix: blocked.fix, setup: m.setup) { m.fixDeidentify() }
            }
            TranscriptView(text: m.transcript, times: m.lineTimes, pauses: m.pauses)
            if let summary = m.summary { Text(summary).font(.caption).foregroundStyle(.secondary) }
            if !m.notice.isEmpty { Text(m.notice).font(.caption).foregroundStyle(.caution) }
            HStack {
                if m.removal != nil {
                    Button("Hand off") { m.go(to: .handoff) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
                Spacer()
                LeaveButton(m: m)
            }
        }
    }
}

/// Over a transcript that still has its names in it: why, and the button
/// that puts it right.
private struct BlockedBanner: View {
    let why: String
    let fix: String?
    @ObservedObject var setup: ModelSetup
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Label(why, systemImage: "exclamationmark.triangle.fill")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if case .working(_, let fraction) = setup.state {
                ProgressView(value: fraction).frame(width: 80)
            }
            if let fix { Button(fix, action: perform) }
        }
        .foregroundStyle(.white)
        .padding(8)
        .background(.red, in: RoundedRectangle(cornerRadius: 6))
    }
}
