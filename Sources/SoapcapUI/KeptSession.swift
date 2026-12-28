import Foundation
import SoapcapDeidentify

/// A session that has stopped, kept until it is deleted or a limit takes it.
struct KeptSession: Identifiable, Equatable {
    /// What is written down beside the transcript. Nothing in here may hold
    /// what was heard, or a word that was removed.
    struct Details: Codable, Equatable {
        var began: Date
        var stopped: Date
        /// How long it was heard, pauses aside.
        var seconds: Int
        /// When each line of the transcript began, in seconds of the session.
        var lineTimes: [Int] = []
        var pauses: [SessionPause] = []
        /// The side nothing was heard from, if there was one.
        var silentSide: SpeakerRole?
        /// Says that one side was never heard, if so.
        var oneSidedNotice = ""
        var tags: [String] = []
        /// When it was last copied or saved as it stands.
        var handedOff: Date?
    }

    enum State: Equatable {
        case removingNames
        /// The names couldn't be removed, or the model isn't there to do it.
        case namesLeft
        case toHandOff
        case handedOff(Date)
    }

    var id = UUID()
    var details: Details
    /// What was heard, held in memory only and only until its names are out.
    var heard = ""
    /// Nil until its names are out: there is nothing to hand off or to keep
    /// on the disk.
    var transcript: DeidentifiedTranscript?
    /// Why the last attempt at removing its names failed.
    var problem: String?
    /// Whether it is on the disk as it stands, tags and hand-off included.
    var isStored = false
}
