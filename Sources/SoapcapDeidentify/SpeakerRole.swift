/// Who a speaker label says is talking: a role, never a name. Labels aren't
/// de-identified, so one that could be typed would be a way for a name to
/// get out.
public enum SpeakerRole: String, CaseIterable, Sendable {
    case therapist = "Therapist"
    case client = "Client"
}
