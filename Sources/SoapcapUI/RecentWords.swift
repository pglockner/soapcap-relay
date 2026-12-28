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

    let kind: Kind
    /// The day and the time its session began.
    let day: String
    let time: String
    let minutes: Int
    /// When it will be deleted, as words that follow "deleted".
    let goes: String
    /// The line under it: when it goes, or why it isn't saved. Nil when
    /// there is nothing to say.
    let detail: String?

    /// - goes: when it is deleted, if it isn't open then.
    /// - isNext: whether saving the next transcript deletes it.
    /// - deletesHandedOff: the setting.
    init(_ details: KeptSession.Details, _ state: KeptSession.State, goes date: Date, isNext: Bool, deletesHandedOff: Bool, dates: RecentDates) {
        day = dates.day(details.began)
        time = dates.time(details.began)
        minutes = max(1, Int((Double(details.seconds) / 60).rounded()))
        goes = dates.goes(date)
        // Only the open one can be past its time: it stays until it is left.
        let deleted = date <= dates.now ? "Will be deleted when you leave it" : "Will be deleted \(goes)"
        switch state {
        case .removingNames:
            kind = .removingNames
            detail = "Saved in a few seconds."
        case .namesLeft:
            kind = .namesNotRemoved
            detail = "Not saved: gone when you quit Relay."
        case .toHandOff:
            kind = date.timeIntervalSince(dates.now) <= 86_400 ? .lastDay : .toHandOff
            detail = deleted
        case .handedOff:
            kind = .handedOff
            detail = isNext ? "Will be deleted when your next session is saved" : deletesHandedOff || date <= dates.now ? deleted : nil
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
    var isUrgent: Bool { kind == .lastDay || kind == .namesNotRemoved }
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

    /// Beside the list's name.
    var count: String {
        "\(entries.count == 1 ? "1 transcript" : "\(entries.count) transcripts")\(waiting > 0 ? " · \(waiting) to hand off" : "")"
    }

    /// How long one is kept, said the same way everywhere.
    private var until: String {
        "Each is deleted \(deletesHandedOff ? "a day after its hand-off, after 7 days at the latest" : "after 7 days"), or when Relay next opens."
    }

    var emptyWords: String {
        "When a session stops, its transcript is kept here. \(until) Past \(RecentSessions.limit), the oldest handed-off ones go."
    }

    var footer: String { "Names removed, encrypted on this Mac. Audio is never saved. \(until)" }
}

extension SessionModel {
    var recentDates: RecentDates { RecentDates(now: time) }

    func entry(_ session: KeptSession) -> RecentEntry {
        RecentEntry(session.details, recent.state(of: session), goes: recent.goes(session),
                    isNext: recent.nextToGo.contains { $0.id == session.id }, deletesHandedOff: settings.deletesHandedOff, dates: recentDates)
    }

    var recentSummary: RecentSummary {
        RecentSummary(entries: recent.sessions.map(entry), hasTrouble: !recent.notices.isEmpty, deletesHandedOff: settings.deletesHandedOff)
    }
}
