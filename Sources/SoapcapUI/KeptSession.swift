import Foundation
import SoapcapDeidentify

/// A session that has stopped, kept until it is deleted or a limit takes it.
struct KeptSession: Identifiable, Equatable {
    /// What is written down beside the transcript. Nothing in here may hold
    /// what was heard, or a word that was removed.
    /// Read by `init(from:)` below, so whatever is added has to be added there.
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
    /// What its file has of it.
    var onDisk = OnDisk.nothingYet
    /// Whether it is on the disk as it stands, tags and hand-off included.
    var isStored: Bool { onDisk == .asItStands }

    enum OnDisk {
        /// It never had a file.
        case nothingYet
        case asItStands
        /// All but the latest changes. The file is good.
        case older
        /// Something that was taken out since. The file goes if it can't be
        /// written again.
        case tooMuch
        /// Nothing any more, for that reason.
        case deleted

        /// The session was changed, and its file wasn't. One that has too
        /// much stays so whatever is put back: it may be another word.
        mutating func fallBehind(takingOut: Bool) {
            guard self == .asItStands || self == .older else { return }
            self = takingOut ? .tooMuch : .older
        }
    }
}

extension KeptSession.Details {
    /// Whatever has a value to begin with may be missing, as what a later
    /// version adds is from an earlier one's file. Left to Swift, that would
    /// make the file unreadable, and Relay call it damaged.
    init(from decoder: any Decoder) throws {
        let kept = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(began: kept.decode(Date.self, forKey: .began), stopped: kept.decode(Date.self, forKey: .stopped),
                      seconds: kept.decode(Int.self, forKey: .seconds))
        lineTimes = try kept.decodeIfPresent([Int].self, forKey: .lineTimes) ?? lineTimes
        pauses = try kept.decodeIfPresent([SessionPause].self, forKey: .pauses) ?? pauses
        silentSide = try kept.decodeIfPresent(SpeakerRole.self, forKey: .silentSide)
        oneSidedNotice = try kept.decodeIfPresent(String.self, forKey: .oneSidedNotice) ?? oneSidedNotice
        tags = try kept.decodeIfPresent([String].self, forKey: .tags) ?? tags
        handedOff = try kept.decodeIfPresent(Date.self, forKey: .handedOff)
    }
}
