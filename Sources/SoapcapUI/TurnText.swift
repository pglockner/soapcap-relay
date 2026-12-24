import AppKit
import SoapcapDeidentify
import SwiftUI

/// How a word of the transcript is lit up while something is picked or
/// searched for.
struct Mark: Hashable {
    enum Kind: Hashable {
        /// What Remove would take out.
        case hit
        /// Offered, and not ticked.
        case maybe
        /// Picked by clicking.
        case picked
    }

    /// The same for the words that are lit up together.
    let id: Int
    let kind: Kind
    /// The place the arrows have got to.
    var isCurrent = false
}

/// One turn of a de-identified transcript, "Therapist: How was the week?",
/// with each word a thing to click. Only words are: the speaker's label and
/// the tokens can't be picked.
struct TurnText: View, Equatable {
    let turn: Int
    /// Nil for a line that began with no role.
    let speaker: SpeakerRole?
    let pieces: [Removal.Piece]
    /// By piece.
    var marks: [Int: Mark] = [:]

    var body: some View {
        Words(turn: turn, speaker: speaker, pieces: pieces)
            .equatable()
            .textRenderer(Highlighter(marks: marks))
            // Words that can be clicked look like words, not like links.
            .tint(.primary)
            // SwiftUI wraps the words as wide as the text and the renderer's
            // side padding together, past the margin: give that much back.
            .padding(.trailing, Highlighter.side * 2)
    }

    /// What to scroll to the turn by, so that the piece numbered `piece` is in
    /// view. A turn of a few lines goes to the middle. A longer one may be
    /// taller than the window: the point as far down it as the piece is goes
    /// as far down the window.
    func anchor(showing piece: Int) -> UnitPoint {
        let length = pieces.reduce(0) { $0 + $1.text.count }
        guard length > 300 else { return .center }
        let before = pieces.prefix(piece).reduce(0) { $0 + $1.text.count }
        return UnitPoint(x: 0.5, y: Double(before) / Double(length))
    }

    /// Where a click on a word goes, and what is read back from it.
    static func link(_ place: Removal.Place) -> URL { URL(string: "relay-word:\(place.turn).\(place.piece)")! }

    static func place(_ link: URL) -> Removal.Place? {
        let parts = link.absoluteString.split(separator: ":").last?.split(separator: ".").compactMap { Int($0) } ?? []
        return link.scheme == "relay-word" && parts.count == 2 ? Removal.Place(turn: parts[0], piece: parts[1]) : nil
    }
}

/// A turn as one text, with nothing in it of what is lit up: lighting a word
/// or putting it out then only draws the turn again. Laying a long session
/// out again for that holds the next letter typed back.
private struct Words: View, Equatable {
    let turn: Int
    let speaker: SpeakerRole?
    let pieces: [Removal.Piece]

    var body: some View {
        var parts: [Text] = []
        if let speaker {
            var label = AttributedString("\(speaker.rawValue): ")
            label.font = .body.weight(.semibold)
            parts.append(Text(label))
        }
        for (i, piece) in pieces.enumerated() {
            var part = AttributedString(piece.text)
            if piece.kind == .word { part.link = TurnText.link(Removal.Place(turn: turn, piece: i)) }
            if piece.kind == .token { part.foregroundColor = .secondary }
            parts.append(Text(part).customAttribute(PieceNumber(number: i)))
        }
        return Self.joined(parts[...])
    }

    /// Joined by halves, so that a long turn doesn't nest hundreds deep.
    private static func joined(_ parts: ArraySlice<Text>) -> Text {
        guard parts.count > 1 else { return parts.first ?? Text(verbatim: "") }
        let middle = parts.startIndex + parts.count / 2
        return Text("\(joined(parts[..<middle]))\(joined(parts[middle...]))")
    }
}

/// Which of the turn's pieces a part of its text is.
private struct PieceNumber: TextAttribute {
    let number: Int
}

/// Draws what is lit up behind its words.
private struct Highlighter: TextRenderer {
    /// By piece.
    let marks: [Int: Mark]

    /// Room to draw past the words, for the box and outline around one.
    static let side: CGFloat = 4

    var displayPadding: EdgeInsets { EdgeInsets(top: Self.side, leading: Self.side, bottom: Self.side, trailing: Self.side) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            // One box for the words of a mark that share a line.
            var boxes: [Int: (mark: Mark, rect: CGRect)] = [:]
            for run in line {
                guard let mark = mark(of: run) else { continue }
                let rect = run.typographicBounds.rect
                boxes[mark.id] = (mark, boxes[mark.id]?.rect.union(rect) ?? rect)
            }
            for box in boxes.values { draw(box.mark, in: box.rect, &context) }
            for run in line {
                var copy = context
                // White on the blue of what is picked, in either appearance.
                if mark(of: run)?.kind == .picked {
                    copy.addFilter(.brightness(1))
                }
                copy.draw(run)
            }
        }
    }

    private func mark(of run: Text.Layout.Run) -> Mark? {
        run[PieceNumber.self].flatMap { marks[$0.number] }
    }

    private func draw(_ mark: Mark, in rect: CGRect, _ context: inout GraphicsContext) {
        let box = Path(roundedRect: rect, cornerRadius: 3)
        switch mark.kind {
        case .hit:
            context.fill(box, with: .color(.hit))
        case .maybe:
            context.fill(box, with: .color(.maybe))
            context.fill(Path(CGRect(x: rect.minX, y: rect.maxY - 2, width: rect.width, height: 2)), with: .color(.hit))
        case .picked:
            context.fill(box, with: .color(.pick))
        }
        if mark.isCurrent {
            context.stroke(Path(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerRadius: 4), with: .color(.pick), lineWidth: 2)
        }
    }
}

extension Color {
    /// One color in a light window and another in a dark one.
    fileprivate static func either(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }

    private static func yellow(_ opacity: CGFloat) -> NSColor { NSColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: opacity) }

    fileprivate static let hit = either(yellow(0.5), yellow(0.33))
    fileprivate static let maybe = either(yellow(0.18), yellow(0.12))
    fileprivate static let pick = either(NSColor(srgbRed: 0.04, green: 0.42, blue: 1, alpha: 1),
                                         NSColor(srgbRed: 0.18, green: 0.52, blue: 1, alpha: 1))
}
