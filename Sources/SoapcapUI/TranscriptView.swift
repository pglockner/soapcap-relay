import SoapcapDeidentify
import SwiftUI

/// A session's transcript. When each line's time is known, the minute stands
/// beside the text and a ruler of minutes down the side goes to any of them.
/// Once it is de-identified its words can be clicked, and what is picked or
/// searched for is lit up.
struct TranscriptView: View {
    let text: String
    /// When each line began, in seconds of the session.
    let times: [Int]
    /// Each pause in the session, to be shown where it fell.
    var pauses: [SessionPause] = []
    /// Nil until the transcript is de-identified.
    var removal: Removal?
    /// Whether the arrows are going through the places found.
    var stepping = false
    var click: (Removal.Place) -> Void = { _ in }

    var body: some View {
        // Times that don't match the lines leave the lines alone, unindexed.
        MinuteBlocks(index: MinuteIndex(text: text, times: times, pauses: pauses), lines: lines, marks: marks, goal: goal)
            .environment(\.openURL, OpenURLAction { link in
                guard let place = TurnText.place(link) else { return .discarded }
                click(place)
                return .handled
            })
    }

    private var lines: [String] { text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }

    /// The place to bring into view: what a search has found, or where the
    /// arrows have got to. A clicked word is in view already.
    private var goal: Removal.Run? {
        guard let removal, let asked = removal.asked, stepping || !removal.typed.isEmpty,
              asked.places.indices.contains(asked.current) else { return nil }
        return asked.places[asked.current]
    }

    /// Each turn as it is shown once de-identified, with what is lit up in it.
    private var marks: [TurnText]? {
        guard let removal else { return nil }
        var marks = [[Int: Mark]](repeating: [:], count: removal.transcript.lines.count), id = 0
        func light(_ run: Removal.Run, _ kind: Mark.Kind, isCurrent: Bool = false) {
            id += 1
            for piece in run.pieces { marks[run.turn][piece] = Mark(id: id, kind: kind, isCurrent: isCurrent) }
        }
        if let asked = removal.asked {
            let hits = Set(asked.hits)
            for (i, run) in asked.places.enumerated() {
                light(run, hits.contains(run) ? .hit : .maybe, isCurrent: run == goal && i == asked.current)
            }
        }
        if let picked = removal.picked {
            let isCurrent = goal == picked
            light(picked, .picked, isCurrent: isCurrent)
        }
        return removal.transcript.lines.enumerated().map { turn, line in
            TurnText(turn: turn, speaker: line.speaker, pieces: removal.pieces(ofTurn: turn), marks: marks[turn])
        }
    }
}

/// One turn of a transcript that isn't de-identified, with the speaker's
/// name picked out so that the eye finds who is talking.
private struct TurnLine: View {
    let line: String

    var body: some View {
        // The name runs up to the first colon; a line without one has no name.
        let cut = line.range(of: ": ")?.upperBound ?? line.startIndex
        Text("\(Text(line[..<cut]).fontWeight(.semibold))\(String(line[cut...]))")
    }
}

/// The transcript a minute at a time, each turn a speaker took standing a
/// little apart from the next so that the back and forth can be seen.
private struct MinuteBlocks: View {
    /// The room between one turn and the next.
    private static let gap: CGFloat = 8

    /// A turn's place in the transcript, to scroll to. Not an `Int`: the
    /// blocks are those.
    private struct Turn: Hashable { let number: Int }

    let index: MinuteIndex?
    let lines: [String]
    /// The turns as they are once de-identified, or nil before.
    let marks: [TurnText]?
    let goal: Removal.Run?
    @State private var position = ScrollPosition(idType: Int.self)
    /// The first and last blocks on screen.
    @State private var visible: ClosedRange<Int>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView {
                    // Not a lazy stack: going to a minute needs to know where
                    // every one of them is, and a session has only so many.
                    VStack(alignment: .leading, spacing: Self.gap) {
                        if let index {
                            blocks(of: index)
                        } else {
                            ForEach(lines.indices, id: \.self) { turn($0) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(8, for: .scrollContent)
                .scrollPosition($position)
                .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.05) { blocks in
                    if let first = blocks.min(), let last = blocks.max() { visible = first...last }
                }
                .onChange(of: goal, initial: true) {
                    guard let goal, let marks, marks.indices.contains(goal.turn) else { return }
                    scroller.scrollTo(Turn(number: goal.turn), anchor: marks[goal.turn].anchor(showing: goal.pieces.lowerBound))
                }
            }
            if let index, index.blocks.count > 1 {
                Divider()
                MinuteRuler(index: index, visible: visible) { block in
                    withAnimation(reduceMotion ? nil : .default) { position.scrollTo(id: block, anchor: .top) }
                }
            }
        }
        .readingBox()
    }

    private func blocks(of index: MinuteIndex) -> some View {
        // Where each block's turns begin in the transcript.
        let starts = index.blocks.reduce(into: [0]) { $0.append($0.last! + $1.lines.count) }
        return ForEach(index.blocks) { block in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                margin(of: block, in: index)
                VStack(alignment: .leading, spacing: Self.gap) {
                    // A pause is a block with this line and no turns.
                    if let pause = block.pause {
                        Text(pause.text).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(block.lines.indices, id: \.self) { turn(starts[block.id] + $0) }
                }
            }
        }
    }

    @ViewBuilder private func turn(_ number: Int) -> some View {
        Group {
            if let marks, marks.indices.contains(number) {
                marks[number].equatable()
            } else if lines.indices.contains(number) {
                TurnLine(line: lines[number])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(Turn(number: number))
    }

    /// What stands in the margin beside a block: the minute where a minute
    /// begins, a pause sign beside a pause, and otherwise nothing. Always as
    /// wide as the widest minute, so that the text lines up.
    private func margin(of block: MinuteIndex.Block, in index: MinuteIndex) -> some View {
        Text(SessionClock.text((index.blocks.last?.minute ?? 0) * 60)).hidden()
            .overlay(alignment: .trailing) {
                if block.pause != nil {
                    Image(systemName: "pause.fill").foregroundStyle(.orange)
                } else if block.startsMinute {
                    Text(SessionClock.text(block.minute * 60))
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityElement()
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel("Minute \(block.minute)")
            // The pause's own line says it is one.
            .accessibilityHidden(block.pause != nil || !block.startsMinute)
    }
}
