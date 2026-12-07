/// What stands under the transcript and under the note: notices about what
/// was done to each. Each keeps its own, since the transcript can be gone
/// back to once there is a note.
struct ScreenNotes {
    private var lines: [SessionModel.Stage: String] = [:]

    /// The notices under the transcript or the note.
    subscript(step: SessionModel.Stage) -> String {
        get { lines[step] ?? "" }
        set { lines[step] = newValue }
    }

    /// Adds a line to the notices under the transcript or the note.
    mutating func tell(_ line: String, on step: SessionModel.Stage) {
        self[step] = [self[step], line].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
