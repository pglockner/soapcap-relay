import AppKit
import SwiftUI

/// The one tag field that is open, if one is, and what is typed in it. Kept
/// apart from the screens, so that the list redrawing under it, as names are
/// removed, loses nothing.
@MainActor final class TagEditor: ObservableObject {
    /// The transcript whose field is open.
    @Published private(set) var editing: UUID?
    @Published private(set) var entry = TagEntry()
    /// Set when the keyboard should go back to a transcript's + Tag.
    @Published var returnTo: UUID?
    private weak var recent: RecentSessions?
    /// The parts of the screen a click on which leaves the field open.
    private let parts = NSHashTable<NSView>.weakObjects()

    /// Opens the field of one transcript, keeping what another showed.
    func open(_ id: UUID, in recent: RecentSessions) {
        finish()
        self.recent = recent
        editing = id
    }

    func type(_ value: String, completing: Bool) {
        guard let editing else { return }
        entry.type(value, completing: completing) { [recent] in recent?.tagMatches($0, for: editing) ?? [] }
    }

    func press(_ key: TagEntry.Key) -> TagEntry.Outcome {
        guard let editing else { return .pass }
        let outcome = entry.press(key) { [recent] in recent?.tagMatches($0, for: editing) ?? [] }
        switch outcome {
        case .add(let tag): recent?.addTag(tag, to: editing)
        case .close:
            close()
            returnTo = editing
        case .handled, .pass: break
        }
        return outcome
    }

    /// Adds a tag picked from the list; the field waits for the next.
    func choose(_ tag: String) {
        guard let editing else { return }
        recent?.addTag(tag, to: editing)
        entry.clear()
    }

    /// The tags of the kept transcripts changed, under an open field perhaps.
    /// What was typed stays.
    func tagsChanged() {
        guard let editing else { return }
        entry.refresh { [recent] in recent?.tagMatches($0, for: editing) ?? [] }
    }

    /// Closes the field and keeps what it showed: a click elsewhere, or the
    /// keyboard moving on. Given an ID, only if that one's field is open.
    func finish(only id: UUID? = nil) {
        guard let editing, id == nil || id == editing else { return }
        if entry.hasText { recent?.addTag(entry.shown, to: editing) }
        close()
    }

    private func close() {
        editing = nil
        entry.clear()
    }

    /// Takes a view in as part of the open field, or out again.
    func keep(_ view: NSView, _ isPart: Bool) {
        if isPart { parts.add(view) } else { parts.remove(view) }
    }

    /// Whether a click at this place in a window is on the field, its list,
    /// or the tags beside it.
    func isPart(_ point: NSPoint, of window: NSWindow) -> Bool {
        parts.allObjects.contains { $0.window === window && $0.bounds.contains($0.convert(point, from: nil)) }
    }
}

/// Marks what is behind it as part of the open tag field, when `isPart`.
struct TagFieldPart: NSViewRepresentable {
    let editor: TagEditor
    var isPart = true

    func makeNSView(context: Context) -> NSView { Unclickable() }

    func updateNSView(_ view: NSView, context: Context) { editor.keep(view, isPart) }

    /// Only there to be measured.
    private final class Unclickable: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
