import Foundation

/// Somebody's initials: two capitals with periods, "J.D." or, the last period
/// lost, "J.D". Apple's recognizer writes people's initials so, and hardly
/// anything else: "OCD", "ER" and "AA" come without periods. Three letters or
/// more are likelier an "O.C.D.", and are left alone.
enum Initials {
    /// A label of their own: they mustn't pass for a name the model found, or
    /// nobody would notice that it has stopped working.
    static let label = "INITIALS"

    private static let pattern = try! NSRegularExpression(pattern: #"(?<![\w.])[A-Z]\.[A-Z](?!\w|\.\w)"#)

    /// What is no person's, should it come with periods. Some of it is what a
    /// note is about, and to lose that changes the note.
    private static let others: Set<String> = [
        "US", "UK", "EU", "UN", "DC", "LA", "NY",
        "AA", "NA", "OA", "DV", "SI", "HI", "SA", "OD", "ED", "PE", "MS", "TB", "GI", "BP", "IQ", "IV", "CT", "RX", "DX", "ER", "VA",
        "MD", "DO", "NP", "PA", "RN", "RD", "GP", "OB", "PT", "OT", "PO", "HR", "ID", "TV", "AM", "PM",
    ]

    static func spans(in text: String) -> [Span] {
        Rules.matches(of: pattern, in: text).filter { !others.contains(text[$0].filter(\.isLetter)) }.map { Span($0, label) }
    }
}
