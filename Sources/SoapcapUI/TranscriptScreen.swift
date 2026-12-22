import SwiftUI

/// The transcript once the session has stopped, with De-identify or Save
/// transcript above it.
struct TranscriptScreen: View {
    @EnvironmentObject var m: SessionModel
    /// Whether the panel that saves the transcript is up, and what went
    /// wrong if a save failed.
    @State private var savesTranscript = false
    @State private var saveFailed = false
    @State private var saveFailure = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Transcript").font(.headline)
                Spacer()
                // The one thing the app ever writes to disk, and only a
                // transcript that de-identifying has been over: until then,
                // the button in its place is the way to have that done.
                if m.transcriptIsDeidentified {
                    Button("Save transcript…") { savesTranscript = true }
                        .controlSize(.small)
                        .help("Save the de-identified transcript as a text file, wherever you choose")
                } else if m.canDeidentify {
                    Button("De-identify") { m.deidentify() }
                        .controlSize(.small)
                        .help("Replace names and other identifying details with tokens. Then the transcript can be saved.")
                }
            }
            WarningBanner(text: m.warning)
            TranscriptView(text: m.transcript, times: m.lineTimes, pauses: m.pauses)
            if !m.notice.isEmpty { Text(m.notice).font(.caption).foregroundStyle(.caution) }
            HStack {
                Spacer()
                LeaveButton(m: m)
            }
        }
        .fileExporter(isPresented: $savesTranscript, document: m.transcriptFile, contentType: .plainText,
                      defaultFilename: TranscriptFile.name) { result in
            // Closing the panel without saving is not a failure.
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                saveFailure = error.localizedDescription
                saveFailed = true
            }
        }
        .alert("The transcript was not saved", isPresented: $saveFailed) {} message: {
            Text(saveFailure)
        }
    }
}
