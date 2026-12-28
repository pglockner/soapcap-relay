/// Who a speaker label says is talking: a role, never a name. Labels aren't
/// de-identified, so one that could be typed would be a way for a name to
/// get out.
public enum SpeakerRole: String, CaseIterable, Codable, Sendable {
    case therapist = "Therapist"
    case client = "Client"
    case clinician = "Clinician"
    case counselor = "Counselor"
    case patient = "Patient"

    /// Whether this is the person being seen, not the one seeing them.
    public var isClient: Bool { self == .client || self == .patient }

    /// Whether `text` is just one of these words, alone or in the plural. The
    /// model sometimes takes such a word for someone's occupation.
    static func isRoleWord(_ text: some StringProtocol) -> Bool {
        var word = text.lowercased()
        for ending in ["'s", "’s", "s'", "s’", "s"] where word.hasSuffix(ending) {
            word.removeLast(ending.count)
            break
        }
        return allCases.contains { $0.rawValue.lowercased() == word }
    }
}
