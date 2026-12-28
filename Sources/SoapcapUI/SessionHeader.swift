import SwiftUI

/// Over an open transcript: the way back to the list, which session this is,
/// where it stands, and its tags.
struct SessionHeader<Trailing: View>: View {
    @EnvironmentObject var m: SessionModel
    let session: KeptSession
    /// What stands at the right of the tags.
    @ViewBuilder var trailing: Trailing

    var body: some View {
        let entry = m.entry(session)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button { m.showRecent() } label: { Label("Recent", systemImage: "chevron.left") }
                    .accessibilityLabel("Back to Recent")
                Text(entry.when).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("\(entry.minutes) min").foregroundStyle(.quiet)
                Spacer()
                EntryState(entry: entry)
            }
            HStack(alignment: .top, spacing: 8) {
                TagRow(id: session.id, tags: session.details.tags, when: entry.when)
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            // What isn't saved says so here as in the list. One whose names
            // are still in it has that under its transcript.
            if entry.loses != nil, entry.kind != .namesNotRemoved, let detail = entry.detail {
                Text(detail).font(.caption.weight(.bold)).foregroundStyle(.urgent)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5).padding(.leading, 10)
                    .urgentRow(true)
            } else if entry.kind == .handedOff || !entry.isSaved && [.toHandOff, .lastDay].contains(entry.kind), let detail = entry.detail {
                // Of the saved ones only a handed-off one says when it goes:
                // the others' dates are in the list.
                Text("\(detail).").foregroundStyle(.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
