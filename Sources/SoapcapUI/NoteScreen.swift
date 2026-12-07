import SwiftUI

/// The drafted note, with Keep, Regenerate and the model that drafts, and
/// De-identify above it while it still has names that were to be taken out.
struct NoteScreen: View {
    @EnvironmentObject var m: SessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\((m.draftedFormat.isEmpty ? m.format : m.draftedFormat).uppercased()) note").font(.headline)
                Spacer()
                if m.canDeidentify, !m.warning.isEmpty {
                    Button("De-identify") { m.deidentify() }
                        .controlSize(.small)
                        .help(m.transcriptIsDeidentified ? "Replace names and other identifying details in the note with tokens."
                              : "Replace names and other identifying details with tokens, in the transcript and in the note. Then the transcript can be saved.")
                }
            }
            WarningBanner(text: m.warning)
            ReadingText(text: m.note)
            if !m.notice.isEmpty { Text(m.notice).font(.caption).foregroundStyle(.caution) }
            HStack {
                Button(m.copied ? "Copied" : "Keep") { m.keep() }.keyboardShortcut(.defaultAction)
                Button("Regenerate") { m.draft() }
                NoteModelPicker()
                Spacer()
                LeaveButton(m: m)
            }
        }
    }
}
