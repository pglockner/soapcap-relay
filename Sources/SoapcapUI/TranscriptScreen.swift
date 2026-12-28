import AppKit
import SoapcapDeidentify
import SwiftUI

/// The transcript once the session has stopped: what couldn't be done with
/// it, what was said, what to take out of it by hand, and the way on to
/// handing it off.
struct TranscriptScreen: View {
    @EnvironmentObject var m: SessionModel
    @EnvironmentObject var editor: TagEditor
    /// Whether the cursor is in the search field.
    @FocusState private var searching: Bool
    /// Set while the arrows go through the places found, which outlines the
    /// one they have got to.
    @State private var stepping = false
    /// What is typed in the search field and still to be searched for. The
    /// screen doesn't read it as it draws, so a letter doesn't redraw it.
    @State private var draft = SearchDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let session = m.session {
                SessionHeader(session: session) {
                    if let removal = m.removal {
                        // A search still waiting when another transcript is
                        // opened is not made there.
                        SearchField(typed: removal.typed, draft: draft, search: { if m.session?.id == session.id { searchNow() } })
                            .focused($searching)
                            .onSubmit(submit)
                            // With nothing searched for yet there is no Cancel to take Escape.
                            .onExitCommand { change { $0.cancel() } }
                    }
                }
            }
            if let blocked = m.blocked {
                BlockedBanner(why: blocked.why, fix: blocked.fix, setup: m.setup) { m.fixDeidentify() }
            }
            if m.isRemovingNames {
                VStack(spacing: 8) {
                    HStack(spacing: 8) { WorkingDots(); Text("De-identifying the transcript…") }.font(.title3)
                    Text("It takes a few seconds. You can start the next session now.")
                }
                .foregroundStyle(.quiet)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TranscriptView(text: m.transcript, times: m.lineTimes, pauses: m.pauses,
                               removal: m.removal, stepping: stepping, click: click)
            }
            if let removal = m.removal {
                RemovalBar(removal: removal, searching: searching, tagging: editor.editing != nil, change: change, step: step)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let summary = m.summary { Text(summary) }
                if m.blocked != nil {
                    Text("Names are still in it. It isn’t saved: it’s gone when you quit Relay, and Relay asks first.")
                }
                if !m.notice.isEmpty { Text(m.notice) }
            }
            .font(.caption).foregroundStyle(.caution)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if m.removal != nil {
                    Button("Hand off") { m.go(to: .handoff) }.buttonStyle(.borderedProminent)
                }
                Spacer()
                DeleteButton()
            }
        }
        .background { shortcuts }
        // Leaving the screen ends the search, also one still to be made.
        .onDisappear { _ = draft.take() }
    }

    /// Return in the search field goes on to the next place, and with Shift back.
    private func submit() {
        if NSEvent.modifierFlags.contains(.shift) { return step(-1) }
        // A search not made yet is made, and stays at its first place.
        if searchNow() { return }
        change { $0.pressReturn(inSearchField: true) }
        stepping = true
    }

    /// Command-F and Command-Z, on buttons that aren't seen.
    private var shortcuts: some View {
        Group {
            Button("Find") { searching = true }.keyboardShortcut("f")
            // In a text field, Undo is the typing's.
            Button("Undo") { change { $0.undo() } }.keyboardShortcut("z")
                .disabled(searching || editor.editing != nil || m.removal?.canUndo != true)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func click(_ place: Removal.Place) {
        // Asked of the event being handled: whether Shift was held.
        let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        searching = false
        change { $0.click(place, shift: shift) }
    }

    /// Searches for what the field holds, if that is still waiting. True when
    /// this changed what is searched for.
    @discardableResult private func searchNow() -> Bool {
        // The screen goes a moment after the session has left it, and the
        // pause can end in between.
        guard m.phase == .transcript, let text = draft.take(), text != m.removal?.typed else { return false }
        apply { $0.type(text) }
        return true
    }

    /// Does `work` on what the field holds now, never on an older search.
    private func change(_ work: (inout Removal) -> Void) {
        searchNow()
        // At once, never put off: an Undo run after the screen has been left
        // brings a name back into what is handed off, and a Remove run after
        // another letter acts on a search the field no longer holds.
        apply(work)
    }

    private func apply(_ work: (inout Removal) -> Void) {
        guard var removal = m.removal else { return }
        stepping = false
        work(&removal)
        m.removal = removal
    }

    private func step(_ places: Int) {
        if searchNow() { return }
        change { $0.step(by: places) }
        stepping = true
    }
}

/// Over a transcript that still has its names in it: why, and the button
/// that puts it right.
private struct BlockedBanner: View {
    let why: String
    let fix: String?
    @ObservedObject var setup: ModelSetup
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Label(why, systemImage: "exclamationmark.triangle.fill")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if case .working(_, let fraction) = setup.state {
                ProgressView(value: fraction).frame(width: 80)
            }
            if let fix { Button(fix, action: perform) }
        }
        .foregroundStyle(.white)
        .padding(8)
        .background(.red, in: RoundedRectangle(cornerRadius: 6))
    }
}
