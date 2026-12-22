/// The note formats the clinician can ask their AI service for.
public enum NoteFormat: String, CaseIterable, Sendable {
    case soap, dap, birp
}

/// The note's first line, e.g. "63 minutes, telehealth".
public enum SessionLine {
    public static func line(minutes: Int) -> String {
        switch minutes {
        case ...0: "under 1 minute, telehealth"
        case 1: "1 minute, telehealth"
        default: "\(minutes) minutes, telehealth"
        }
    }
}
