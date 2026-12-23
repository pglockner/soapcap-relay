import AppKit
import SoapcapDeidentify
import SwiftUI

/// The transcript once the session has stopped: what couldn't be done with
/// it, what was said, what to take out of it by hand, and the way on to
/// handing it off.
struct TranscriptScreen: View {
    @EnvironmentObject var m: SessionModel
    /// Whether the cursor is in the search field.
    @FocusState private var searching: Bool
    /// Set while the arrows go through the places found, which outlines the
    /// one they have got to.
    @State private var stepping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Transcript").font(.headline)
                Spacer()
                if m.removal != nil { searchField }
            }
            .frame(minHeight: 24)
            if let blocked = m.blocked {
                BlockedBanner(why: blocked.why, fix: blocked.fix, setup: m.setup) { m.fixDeidentify() }
            }
            TranscriptView(text: m.transcript, times: m.lineTimes, pauses: m.pauses,
                           removal: m.removal, stepping: stepping, click: click)
            if let removal = m.removal {
                RemovalBar(removal: removal, searching: searching, change: change, step: step)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let summary = m.summary { Text(summary) }
                if !m.notice.isEmpty { Text(m.notice) }
            }
            .font(.caption).foregroundStyle(.caution)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if m.removal != nil {
                    Button("Hand off") { m.go(to: .handoff) }.buttonStyle(.borderedProminent)
                }
                Spacer()
                LeaveButton(m: m)
            }
        }
        .background { shortcuts }
    }

    private var searchField: some View {
        TextField("Find a name or word (⌘F)", text: Binding(
            get: { m.removal?.typed ?? "" },
            // A field that writes back what it holds has changed nothing.
            set: { text in if text != m.removal?.typed { change { $0.type(text) } } }))
            .textFieldStyle(.roundedBorder)
            // An unusual name is looked for as typed, not as macOS would have it.
            .autocorrectionDisabled()
            .frame(width: 210)
            .focused($searching)
            .onSubmit(submit)
    }

    /// Return in the search field goes on to the next place, and with Shift back.
    private func submit() {
        if NSEvent.modifierFlags.contains(.shift) { return step(-1) }
        change { $0.pressReturn(inSearchField: true) }
        stepping = true
    }

    /// Command-F and Command-Z, on buttons that aren't seen.
    private var shortcuts: some View {
        Group {
            Button("Find") { searching = true }.keyboardShortcut("f")
            // In the search field, Undo is the typing's.
            Button("Undo") { change { $0.undo() } }.keyboardShortcut("z").disabled(searching || m.removal?.canUndo != true)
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

    private func change(_ work: (inout Removal) -> Void) {
        guard var removal = m.removal else { return }
        stepping = false
        work(&removal)
        m.removal = removal
    }

    private func step(_ places: Int) {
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
