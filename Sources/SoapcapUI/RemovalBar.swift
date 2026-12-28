import SoapcapDeidentify
import SwiftUI

/// Under the transcript: how often what was picked or typed is found, with
/// Cancel and Remove, and otherwise what was removed last, with Undo. A bar
/// and not a dialog, which on the first click would be in the way of a
/// shift-click.
struct RemovalBar: View {
    /// How many offers there is room for.
    static let shown = 4

    let removal: Removal
    /// Whether the cursor is in the search field, where Return doesn't remove.
    let searching: Bool
    /// Whether a tag is being typed: Return and Escape are the field's then.
    var tagging = false
    let change: ((inout Removal) -> Void) -> Void
    /// Goes to the next place found, or the one before.
    let step: (Int) -> Void

    var body: some View {
        Group {
            if let asked = removal.asked { ask(asked) } else if let last = removal.lastRemoval { done(last) } else { hint }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        // All of it shows: the transcript above gives up the room.
        .fixedSize(horizontal: false, vertical: true)
        .background {
            let box = RoundedRectangle(cornerRadius: 8)
            if removal.asked == nil {
                box.fill(.quaternary.opacity(0.4))
            } else {
                box.fill(Color(nsColor: .controlBackgroundColor)).strokeBorder(Color.accentColor).shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            }
        }
    }

    private var hint: some View {
        Text("Something missed? Click a word to remove it, and shift-click to add or drop the words next to it. Or type it above.")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func done(_ last: (phrase: String, places: Int)) -> some View {
        HStack {
            Text("“\(last.phrase)” removed\(last.places == 1 ? "" : " in \(last.places) places").")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo") { change { $0.undo() } }
        }
    }

    private func ask(_ asked: Removal.Asked) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("\(Text("“\(asked.phrase)”").bold())\(said(asked))")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if asked.places.count > 1 {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous place")
                    Button { step(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next place")
                }
                Button("Cancel") { change { $0.cancel() } }.keyboardShortcut(tagging ? nil : .cancelAction)
                if asked.found > 0 || !asked.offers.isEmpty {
                    // Only what this bar names: a search made on the way here changes it.
                    Button(asked.hits.count < 2 ? "Remove it" : "Remove all \(asked.hits.count)") { change { if $0.asked == asked { $0.remove() } } }
                        .buttonStyle(.borderedProminent)
                        // Return removes what was picked, not what is being typed.
                        .keyboardShortcut(removal.picked != nil && !searching && !tagging ? .defaultAction : nil)
                        .disabled(asked.hits.isEmpty)
                }
            }
            ForEach(asked.offers.prefix(Self.shown)) { offer in
                // Like Remove, only for what this bar names.
                Toggle(label(offer, asked), isOn: Binding(get: { offer.isTicked }, set: { on in change { if $0.asked == asked { $0.tick(offer.id, on) } } }))
                    .toggleStyle(.checkbox)
            }
            if asked.offers.count > Self.shown {
                Text("and \(asked.offers.count - Self.shown) more").foregroundStyle(.secondary)
            }
        }
    }

    private func said(_ asked: Removal.Asked) -> String {
        switch asked.found {
        case 0: asked.offers.isEmpty ? " isn’t in the transcript." : " isn’t there as typed. Tick what to remove:"
        case 1: " is found once."
        case 2: " is found twice."
        default: " is found \(asked.found) times."
        }
    }

    private func label(_ offer: Removal.Offer, _ asked: Removal.Asked) -> String {
        let word = "“\(offer.word)”"
        guard asked.found > 0 else { return "\(word) (\(offer.count))" }
        return "Also \(word)\(offer.isOnItsOwn ? " on its own" : "") (\(offer.count))"
    }
}
