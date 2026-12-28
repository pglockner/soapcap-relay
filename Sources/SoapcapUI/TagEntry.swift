import Foundation

/// A tag as it is typed: what was typed, the tags it may be going to be, and
/// the one the field shows in its place, as a browser's address bar does.
struct TagEntry: Equatable {
    /// The tags that may complete what is typed.
    typealias Finding = (String) -> [String]

    /// The keys that do something of their own in the field.
    enum Key { case enter, tab, backTab, escape, up, down, delete, cursor }

    enum Outcome: Equatable {
        /// Done with here: the field has only to show what there is now.
        case handled
        /// Add this tag, and wait for the next.
        case add(String)
        /// Close the empty field and go back to + Tag.
        case close
        /// Not ours: let the field do what it does.
        case pass
    }

    /// What was typed.
    private(set) var typed = ""
    /// As many as the list shows.
    private(set) var matches: [String] = []
    /// The one of `matches` the field shows, or nil for what was typed.
    private(set) var pick: Int?

    var shown: String { pick.map { matches[$0] } ?? typed }

    /// Where the part of `shown` that was filled in begins, counted in
    /// UTF-16 as the field counts: its end when none of it was.
    var filledFrom: Int {
        guard pick != nil, let match = Self.start(of: shown, typed) else { return shown.utf16.count }
        return shown.utf16.distance(from: shown.startIndex, to: match.upperBound)
    }

    private var isFilled: Bool { filledFrom < shown.utf16.count }

    /// Whether the field holds more than spaces.
    var hasText: Bool { !shown.allSatisfy(\.isWhitespace) }

    /// The field's text as it has just been changed. `completing` is false
    /// after a deletion, with the cursor in the middle, and while an accented
    /// letter is being made.
    mutating func type(_ value: String, completing: Bool, finding: Finding) {
        var value = value
        // Typing over the filled part keeps the first letters as they were
        // typed, not as the tag spells them.
        if isFilled {
            let kept = String(decoding: Array(shown.utf16.prefix(filledFrom)), as: UTF16.self)
            if value.utf16.count > filledFrom, value.hasPrefix(kept) {
                value = typed + String(decoding: Array(value.utf16.dropFirst(filledFrom)), as: UTF16.self)
            }
        }
        typed = String(value.prefix(RecentSessions.tagLength))
        matches = finding(typed)
        pick = completing && matches.first.map { Self.start(of: $0, typed) != nil } == true ? 0 : nil
    }

    mutating func press(_ key: Key, finding: Finding) -> Outcome {
        switch key {
        case .enter:
            return hasText ? take() : .close
        case .tab:
            // On an empty field, Tab moves on.
            return hasText ? take() : .pass
        case .backTab:
            return .pass
        case .escape:
            guard !typed.isEmpty else { return .close }
            clear()
        case .up, .down:
            guard !matches.isEmpty else { return .pass }
            let next = min(max((pick ?? -1) + (key == .down ? 1 : -1), -1), matches.count - 1)
            pick = next < 0 ? nil : next
        case .delete:
            // With part of it filled in, the first press drops that part alone.
            guard isFilled else { return .pass }
            pick = nil
        case .cursor:
            // Moving into what was filled in makes it the typed text.
            typed = shown
            pick = nil
            matches = finding(typed)
            return .pass
        }
        return .handled
    }

    /// The tags on offer may have changed: one gone from them is no longer
    /// filled in.
    mutating func refresh(finding: Finding) {
        let picked = pick.map { matches[$0] }
        matches = finding(typed)
        pick = picked.flatMap(matches.firstIndex)
    }

    mutating func clear() { self = TagEntry() }

    private mutating func take() -> Outcome {
        let tag = shown
        clear()
        return .add(tag)
    }

    private static func start(of tag: String, _ typed: String) -> Range<String.Index>? {
        tag.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive])
    }
}
