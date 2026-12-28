import Foundation

// How the recent transcripts are put into words, for the screens to show.

/// Days and times as the recent transcripts say them.
struct RecentDates {
    var now: Date
    var calendar = Calendar.current
    /// The Mac's, for the clock: 12 or 24 hours is its owner's choice. Days
    /// are in English like every other word here.
    var locale = Locale.current

    func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }

    /// "Today", "Yesterday", or "Tue, Jan 5".
    func day(_ date: Date) -> String {
        switch days(until: date) {
        case 0: "Today"
        case -1: "Yesterday"
        default: named(date)
        }
    }

    /// "Today 11:00 AM".
    func when(_ date: Date) -> String { "\(day(date)) \(time(date))" }

    /// When something goes: "today at 3:47 PM", "tomorrow at 10:58 AM", or
    /// further off the day alone.
    func goes(_ date: Date) -> String {
        switch days(until: date) {
        case ...0: "today at \(time(date))"
        case 1: "tomorrow at \(time(date))"
        default: named(date)
        }
    }

    private func days(until date: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    private func named(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.abbreviated).month(.abbreviated).day())
    }
}

/// What one recent transcript says of itself.
struct RecentEntry: Equatable {
    enum Kind: Equatable { case removingNames, namesNotRemoved, toHandOff, lastDay, handedOff }

    /// How much of it is on the disk.
    enum Stored: Equatable { case asItStands, allButTheLatest, no }

    /// What quitting now would lose of one that isn't being saved.
    enum Loss: Equatable { case all, latestChanges }

    let kind: Kind
    let isSaved: Bool
    /// Nil when quitting loses nothing, and while it is still being saved.
    let loses: Loss?
    /// The day and the time its session began.
    let day: String
    let time: String
    let minutes: Int
    /// When it will be deleted, as words that follow "deleted".
    let goes: String
    /// The line under it: whether it is saved, and if it is, when it goes.
    /// Nil when there is nothing to say.
    let detail: String?

    /// - cannotSave: whether there is word that saving doesn't work just now.
    /// - goes: when it is deleted, if it isn't open then.
    /// - isNext: whether saving the next transcript deletes it.
    /// - deletesHandedOff: the setting.
    init(_ details: KeptSession.Details, _ state: KeptSession.State, stored: Stored, cannotSave: Bool, goes date: Date,
         isOpen: Bool, isNext: Bool, deletesHandedOff: Bool, dates: RecentDates) {
        day = dates.day(details.began)
        time = dates.time(details.began)
        minutes = max(1, Int((Double(details.seconds) / 60).rounded()))
        goes = dates.goes(date)
        // The open one stays past its time until it is left. Any other that
        // is past it goes at the next look.
        let deleted = date > dates.now ? "Will be deleted \(goes)" : "Will be deleted \(isOpen ? "when you leave it" : "in a moment")"
        let line: String?
        switch state {
        case .removingNames:
            kind = .removingNames
            line = "Saved in a few seconds."
        case .namesLeft:
            kind = .namesNotRemoved
            line = nil
        case .toHandOff:
            kind = date.timeIntervalSince(dates.now) <= 86_400 ? .lastDay : .toHandOff
            line = deleted
        case .handedOff:
            kind = .handedOff
            line = isNext ? "Will be deleted when your next session is saved" : deletesHandedOff || date <= dates.now ? deleted : nil
        }
        isSaved = stored == .asItStands
        // What isn't on the disk says that, and nothing about later.
        if state == .namesLeft || stored == .no && cannotSave {
            loses = .all
            detail = "Not saved: gone when you quit Relay."
        } else if stored == .allButTheLatest {
            loses = .latestChanges
            // The older file is still deleted when its time is up.
            detail = kind == .lastDay ? "Latest changes not saved. \(deleted)" : "Latest changes not saved: lost when you quit Relay."
        } else {
            loses = nil
            detail = stored == .no && state != .removingNames ? "Not saved yet" : line
        }
    }

    var when: String { "\(day) \(time)" }

    /// The state in words. It never rests on a symbol or a color alone.
    var words: String {
        switch kind {
        case .removingNames: "Removing names…"
        case .namesNotRemoved: "Names not removed"
        case .toHandOff: "To hand off"
        case .lastDay: "Last day"
        case .handedOff: "Handed off"
        }
    }

    var symbol: String {
        switch kind {
        case .removingNames: "ellipsis"
        case .namesNotRemoved: "exclamationmark.triangle"
        case .toHandOff: "flag"
        case .lastDay: "exclamationmark.circle.fill"
        case .handedOff: "checkmark.circle"
        }
    }

    /// Whether something is about to be lost, which the entry stands out for.
    var isUrgent: Bool { loses != nil || kind == .lastDay || kind == .namesNotRemoved }
}

/// What the list as a whole says: in the bar, on the Ready screen, and above
/// and below the list itself.
struct RecentSummary {
    let entries: [RecentEntry]
    /// Whether saved transcripts have trouble of some kind.
    var hasTrouble = false
    var deletesHandedOff = false

    var waiting: Int { entries.count { [.removingNames, .toHandOff, .lastDay].contains($0.kind) } }
    var lastDay: Int { entries.count { $0.kind == .lastDay } }
    var unnamed: Int { entries.count { $0.kind == .namesNotRemoved } }

    /// What VoiceOver says of the Recent button.
    var spoken: String {
        var said = "Recent transcripts, \(waiting == 0 ? "nothing" : "\(waiting)") to hand off"
        if lastDay > 0 { said += ", \(lastDay) on \(lastDay == 1 ? "its" : "their") last day" }
        if unnamed > 0 { said += ", \(unnamed) with names not removed" }
        if hasTrouble { said += ", some can’t be saved or opened" }
        return said
    }

    /// The line on the Ready screen, about the most pressing thing; nil when
    /// there is nothing to say.
    var reminder: (kind: RecentEntry.Kind, words: String)? {
        if unnamed > 0 {
            return (.namesNotRemoved, "Names couldn’t be removed from \(unnamed == 1 ? "1 transcript. It is" : "\(unnamed) transcripts. They are") gone if you quit.")
        }
        if hasTrouble { return (.namesNotRemoved, "Some transcripts can’t be saved or opened.") }
        if let first = entries.filter({ $0.kind == .lastDay }).last {
            return (.lastDay, lastDay == 1 ? "1 not handed off will be deleted \(first.goes)." : "\(lastDay) not handed off are on their last day.")
        }
        return waiting > 0 ? (.toHandOff, "\(waiting) to hand off") : nil
    }

    /// What went at seven days that was never handed off, above the list.
    static func missed(_ count: Int) -> String {
        "\(count == 1 ? "1 transcript" : "\(count) transcripts") you hadn’t handed off \(count == 1 ? "was" : "were") deleted after 7 days."
    }

    /// Beside the list's name.
    var count: String {
        "\(entries.count == 1 ? "1 transcript" : "\(entries.count) transcripts")\(waiting > 0 ? " · \(waiting) to hand off" : "")"
    }

    /// How long one is kept, said the same way everywhere.
    private var until: String {
        "Each is deleted \(deletesHandedOff ? "a day after its hand-off, after 7 days at the latest" : "after 7 days"). If Relay is closed then, it goes when Relay next opens."
    }

    var emptyWords: String {
        "When a session stops, its transcript is kept here. \(until) Past \(RecentSessions.limit), the oldest handed-off ones go."
    }

    /// True of an entry whose names are still in it too: that one isn't kept.
    var footer: String { "Kept encrypted on this Mac once names are removed. Audio is never saved. \(until)" }
}

extension SessionModel {
    var recentDates: RecentDates { RecentDates(now: time) }

    func entry(_ session: KeptSession) -> RecentEntry {
        RecentEntry(session.details, recent.state(of: session),
                    stored: session.isStored ? .asItStands : recent.isKeptAsBefore(session) ? .allButTheLatest : .no,
                    cannotSave: recent.cannotSave, goes: recent.goes(session), isOpen: recent.openID == session.id,
                    isNext: recent.nextToGo.contains { $0.id == session.id }, deletesHandedOff: settings.deletesHandedOff, dates: recentDates)
    }

    var recentSummary: RecentSummary {
        RecentSummary(entries: recent.sessions.map(entry), hasTrouble: !recent.notices.isEmpty, deletesHandedOff: settings.deletesHandedOff)
    }
}
