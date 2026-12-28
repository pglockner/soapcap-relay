import AppKit
import SwiftUI

/// The field a tag is typed in. An AppKit field, since it has to fill in the
/// rest of a word, mark what it filled in, and take Return, Tab, Delete,
/// Escape and the arrows for itself.
struct TagField: NSViewRepresentable {
    static let placeholder = "No client names"
    /// Said of the field, the reminder included.
    static let spoken = "New tag, no client names"
    private static let font = NSFont.systemFont(ofSize: 12)

    @ObservedObject var editor: TagEditor
    let id: UUID

    /// As wide as its words, and never narrower than the empty field.
    static func width(showing text: String) -> CGFloat {
        func width(_ text: String) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
        // The field keeps a little room on each side of its words.
        return max(width(text), width(placeholder)) + 6
    }

    func makeCoordinator() -> Coordinator { Coordinator(editor: editor, id: id) }

    func makeNSView(context: Context) -> NSTextField {
        let field = Field()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Self.font
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.isAutomaticTextCompletionEnabled = false
        // The system's own placeholder gray is far too faint for a reminder
        // that has to be read.
        field.placeholderAttributedString = NSAttributedString(string: Self.placeholder, attributes: [.font: Self.font, .foregroundColor: NSColor.quiet])
        field.setAccessibilityLabel(Self.spoken)
        field.delegate = context.coordinator
        context.coordinator.watchClicks(around: field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        // Also when a tag was added or picked elsewhere than in the field. An
        // accented letter still being made is left alone.
        if field.stringValue != editor.entry.shown, !Self.isComposing(field) { context.coordinator.show(in: field) }
    }

    private static func isComposing(_ field: NSTextField) -> Bool {
        (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.stopWatching()
    }

    /// Takes the keyboard as soon as it is on screen.
    private final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window else { return }
                window.makeFirstResponder(self)
                // A tag may well be no dictionary word, and isn't to be put right.
                guard let editor = currentEditor() as? NSTextView else { return }
                editor.isAutomaticSpellingCorrectionEnabled = false
                editor.isAutomaticTextReplacementEnabled = false
                editor.isContinuousSpellCheckingEnabled = false
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        private let editor: TagEditor
        private let id: UUID
        private var clicks: Any?
        /// Set by a press on what is no part of the field, until it is let go.
        private var pressedElsewhere = false
        /// Whether the last thing done to the text took some away.
        private var deleted = false

        init(editor: TagEditor, id: UUID) {
            self.editor = editor
            self.id = id
        }

        /// A click elsewhere closes the field. A click on a blank part of a
        /// window leaves the field with the keyboard, so clicks are watched.
        /// It closes once the click has done its own work: closing first could
        /// move what was clicked from under the pointer.
        func watchClicks(around field: NSTextField) {
            clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self, weak field] event in
                MainActor.assumeIsolated {
                    if let field { self?.saw(event, around: field) }
                }
                return event
            }
        }

        func saw(_ event: NSEvent, around field: NSTextField) {
            if event.type == .leftMouseDown {
                pressedElsewhere = event.window != nil && event.window === field.window && !editor.isPart(event.locationInWindow, of: field.window!)
            } else if pressedElsewhere {
                pressedElsewhere = false
                DispatchQueue.main.async { [editor, id] in editor.finish(only: id) }
            }
        }

        func stopWatching() {
            if let clicks { NSEvent.removeMonitor(clicks) }
            clicks = nil
        }

        /// Puts what there is to show in the field, with what was filled in
        /// marked. With nothing filled in, text that stays as it is keeps the
        /// cursor where the person has it.
        func show(in field: NSTextField) {
            let entry = editor.entry
            let replaced = field.stringValue != entry.shown
            if replaced { field.stringValue = entry.shown }
            let end = entry.shown.utf16.count
            guard replaced || entry.filledFrom < end else { return }
            field.currentEditor()?.selectedRange = NSRange(location: entry.filledFrom, length: end - entry.filledFrom)
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let value = field.stringValue, was = editor.entry.typed
            // An accented letter still being made is left alone.
            let composing = TagField.isComposing(field)
            let cursor = field.currentEditor()?.selectedRange.location
            let atEnd = cursor.map { $0 == value.utf16.count } ?? true
            let shorter = value.count < was.count && was.hasPrefix(value)
            editor.type(value, completing: !composing && !deleted && !shorter && atEnd)
            deleted = false
            guard !composing else { return }
            let filled = editor.entry.filledFrom < editor.entry.shown.utf16.count
            show(in: field)
            // One cut to length in the middle leaves the cursor there too.
            if !filled, !atEnd, let cursor {
                field.currentEditor()?.selectedRange = NSRange(location: min(cursor, field.stringValue.utf16.count), length: 0)
            }
            // VoiceOver doesn't see a list that never has the keyboard.
            if filled { AccessibilityNotification.Announcement(editor.entry.shown).post() }
        }

        /// Losing the keyboard closes the field: Tab, another field, ⌘F.
        func controlTextDidEndEditing(_ notification: Notification) { editor.finish(only: id) }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let field = control as? NSTextField, !textView.hasMarkedText() else { return false }
            deleted = NSStringFromSelector(command).hasPrefix("delete")
            guard let key = Self.key(command) else { return false }
            switch editor.press(key) {
            case .pass:
                return false
            case .add, .handled:
                show(in: field)
                if editor.entry.pick != nil { AccessibilityNotification.Announcement(editor.entry.shown).post() }
                return true
            case .close:
                return true
            }
        }

        private static func key(_ command: Selector) -> TagEntry.Key? {
            switch command {
            case #selector(NSResponder.insertNewline(_:)): .enter
            case #selector(NSResponder.insertTab(_:)): .tab
            case #selector(NSResponder.insertBacktab(_:)): .backTab
            case #selector(NSResponder.cancelOperation(_:)): .escape
            case #selector(NSResponder.moveUp(_:)): .up
            case #selector(NSResponder.moveDown(_:)): .down
            case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteForward(_:)): .delete
            case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)),
                 #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToEndOfLine(_:)): .cursor
            default: nil
            }
        }
    }
}

/// Where the open field is, and the part of the screen it has to be in to be
/// seen, for the list to be drawn under it from the window's root: there it
/// covers what it must and nothing moves to make room for it.
struct TagFieldBounds: PreferenceKey {
    struct Value {
        var field: Anchor<CGRect>?
        var port: Anchor<CGRect>?
    }

    static let defaultValue = Value()

    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.field = next.field ?? value.field
        value.port = next.port ?? value.port
    }
}

/// The tags that may complete what is typed, floating under the field, or over
/// it where there is no room under. The reminder is its last line, also when
/// nothing matches, which is when a new word, or a name, is being typed.
struct TagSuggestions: View {
    @ObservedObject var editor: TagEditor
    let bounds: TagFieldBounds.Value

    var body: some View {
        GeometryReader { proxy in
            if editor.editing != nil, !editor.entry.typed.allSatisfy(\.isWhitespace), let anchor = bounds.field {
                let field = proxy[anchor]
                // Scrolled out of sight: no list hanging in the air.
                if bounds.port.map({ proxy[$0].insetBy(dx: 0, dy: -1) }).map({ $0.minY <= field.minY && field.maxY <= $0.maxY }) ?? true {
                    ZStack(alignment: .topLeading) {
                        Color.clear.allowsHitTesting(false)
                        list
                            .alignmentGuide(.leading) { size in -max(6, min(field.minX - 9, proxy.size.width - size.width - 6)) }
                            .alignmentGuide(.top) { size in
                                field.maxY + 6 + size.height > proxy.size.height - 6 ? -(field.minY - 6 - size.height) : -(field.maxY + 6)
                            }
                    }
                }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(editor.entry.matches.enumerated()), id: \.element) { i, tag in
                Button { editor.choose(tag) } label: {
                    Text(tag).font(.system(size: 12))
                        .foregroundStyle(i == editor.entry.pick ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(i == editor.entry.pick ? 1 : 0), in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityAddTraits(i == editor.entry.pick ? .isSelected : [])
            }
            if !editor.entry.matches.isEmpty { Divider().padding(.vertical, 2) }
            Text(TagField.placeholder).font(.system(size: 11)).foregroundStyle(.quiet).padding(.horizontal, 8)
        }
        .padding(4)
        .frame(minWidth: 140)
        .fixedSize()
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.6)) }
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        .background { TagFieldPart(editor: editor) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tags in use")
    }
}
