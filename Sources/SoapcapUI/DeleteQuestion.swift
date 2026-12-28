import SwiftUI

extension View {
    /// Asks before the transcript `asked` names is deleted, saying which it is
    /// and whether it was handed off.
    func asksToDelete(_ asked: Binding<UUID?>, of m: SessionModel) -> some View {
        let session = asked.wrappedValue.flatMap { m.recent[$0] }
        return alert("Delete this transcript?",
                     isPresented: Binding(get: { session != nil }, set: { if !$0 { asked.wrappedValue = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                guard let id = session?.id else { return }
                let wasOpen = m.recent.openID == id
                m.delete(id)
                // Back to the list it was opened from.
                if wasOpen { m.showRecent() }
            }
        } message: {
            if let session {
                let entry = m.entry(session)
                let named = (["\(entry.when) · \(entry.minutes) min"] + [session.details.tags.joined(separator: ", ")])
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                Text("""
                    \(named)

                    \(session.details.handedOff == nil ? "It hasn’t been handed off." : "You have handed it off.") It can’t be got back.
                    """)
            }
        }
    }
}

/// Deletes the open transcript, after asking.
struct DeleteButton: View {
    @EnvironmentObject var m: SessionModel
    @State private var deleting: UUID?

    var body: some View {
        Button("Delete…") { deleting = m.session?.id }.foregroundStyle(.urgent)
            .asksToDelete($deleting, of: m)
    }
}
