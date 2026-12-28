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
            // Only one that was handed off says so here: the others' dates are in the list.
            if entry.kind == .handedOff, let detail = entry.detail {
                Text("\(detail).").foregroundStyle(.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
