import AppKit
import SwiftUI
import XCTest

/// A window that never comes on screen. Whoever is at the Mac is using it
/// while the checks run, so nothing here may appear. A question asked over
/// it is caught instead of shown.
final class HiddenWindow: NSWindow {
    private(set) var question: (panel: NSWindow, answer: ((NSApplication.ModalResponse) -> Void)?)?

    override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        question = (sheet, handler)
    }
    override func beginCriticalSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        question = (sheet, handler)
    }
    override func endSheet(_ sheet: NSWindow) { question = nil }
    override func endSheet(_ sheet: NSWindow, returnCode: NSApplication.ModalResponse) { question = nil }
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {}
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    func forgetQuestion() { question = nil }
}

/// A view laid out off screen, read and pressed through what VoiceOver
/// would be given: the words a person sees and the buttons they can press,
/// however the view is made.
@MainActor final class Screen {
    struct Control {
        let name: String
        let role: String
        let isEnabled: Bool
        let identifier: String
        fileprivate let element: AnyObject
    }

    nonisolated static let smallest = NSSize(width: 560, height: 420)
    nonisolated static let large = NSSize(width: 1400, height: 900)

    let window: HiddenWindow
    let view: NSView

    init(_ root: some View, size: NSSize = Screen.smallest, dark: Bool = false) {
        _ = Self.application
        window = HiddenWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // Not what the person running the checks has chosen in the app.
        view = NSHostingView(rootView: root.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
    }

    /// SwiftUI only tells what is on a screen while something like VoiceOver
    /// is there to ask, which this says is so, for this process alone.
    private static let application: NSApplication = {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        typealias Setter = @convention(c) (AnyObject, Selector, Any, String) -> Void
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if let method = app.method(for: selector) {
            unsafeBitCast(method, to: Setter.self)(app, selector, NSNumber(value: true), "AXEnhancedUserInterface")
        }
        return app
    }()

    /// Lets the view catch up with a change.
    func settle(_ seconds: Double = 0.1) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        view.layoutSubtreeIfNeeded()
    }

    // MARK: reading

    private func children(_ e: AnyObject) -> [AnyObject] { ((e.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject } }
    private func role(_ e: AnyObject) -> String { ((e.accessibilityRole?() ?? nil) as NSAccessibility.Role?)?.rawValue ?? "" }

    /// Asked for by name: called outright, the compiler finds two of them.
    private func value(of e: AnyObject) -> Any? {
        let selector = NSSelectorFromString("accessibilityValue")
        guard let e = e as? NSObject, e.responds(to: selector) else { return nil }
        return e.perform(selector)?.takeUnretainedValue()
    }

    private func all(under root: AnyObject) -> [AnyObject] {
        var found: [AnyObject] = [], waiting = [root]
        while let next = waiting.popLast() {
            found.append(next)
            // A scroll bar's parts are macOS's own, and have no names.
            if role(next) != NSAccessibility.Role.scrollBar.rawValue { waiting += children(next).reversed() }
        }
        return found
    }

    func words(under root: AnyObject) -> String {
        all(under: root).flatMap { e -> [String] in
            let value = self.value(of: e) as? String
            let label: String? = e.accessibilityLabel?() ?? nil
            return [label, value].compactMap { $0 }.filter { !$0.isEmpty }
        }.joined(separator: "\n")
    }

    private func controls(under root: AnyObject) -> [Control] {
        let roles: Set<String> = ["AXButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton", "AXTextField", "AXRadioButton", "AXLink"]
        return all(under: root).filter { roles.contains(role($0)) }.map { e in
            let label: String? = e.accessibilityLabel?() ?? nil, title: String? = e.accessibilityTitle?() ?? nil
            let prompt: String? = (e as? NSTextFieldCell)?.placeholderString
            // In a form the words beside a control are its name, kept as an element of their own.
            let beside = (e.accessibilityTitleUIElement?() ?? nil).map { words(under: $0 as AnyObject) }
            let name = [label, title, beside, prompt].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            let id: String? = e.accessibilityIdentifier?() ?? nil
            return Control(name: name, role: role(e), isEnabled: e.isAccessibilityEnabled?() ?? false, identifier: id ?? "", element: e)
        }
    }

    /// Every word on the screen, in order.
    var text: String { words(under: view) }
    var controls: [Control] { controls(under: view) }
    var buttons: [Control] { controls.filter { $0.role == "AXButton" } }

    /// The enabled button whose name contains `name`, whatever its capitals.
    func button(_ name: String) -> Control? {
        buttons.first { $0.isEnabled && $0.name.localizedCaseInsensitiveContains(name) }
    }

    /// The kinds of view on the screen whose text can be selected, and so
    /// copied with Command-C. SwiftUI puts one over text made selectable.
    var selectable: [String] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return all(view).filter { view in
            if let text = view as? NSTextView { return text.isSelectable }
            if let field = view as? NSTextField { return field.isSelectable && !field.isEditable }
            return view.responds(to: #selector(NSText.copy(_:))) || String(describing: type(of: view)).contains("TextInteraction")
        }.map { String(describing: type(of: $0)) }
    }

    // MARK: doing

    /// Presses the button whose name contains `name`; false when there is none to press.
    @discardableResult func press(_ name: String) async -> Bool {
        guard let button = button(name) else { return false }
        _ = button.element.accessibilityPerformPress?()
        await settle()
        return true
    }

    /// Chooses the segment of a row of choices that is called `name`.
    func choose(_ name: String, file: StaticString = #filePath, line: UInt = #line) async {
        guard let choice = controls.first(where: { $0.role == "AXRadioButton" && $0.name == name }) else {
            return XCTFail("no choice “\(name)”; there are: \(controls.filter { $0.role == "AXRadioButton" }.map(\.name))", file: file, line: line)
        }
        _ = choice.element.accessibilityPerformPress?()
        await settle(0.2)
    }

    /// Presses the button in this place among `buttons`, whatever its name.
    func pressButton(_ place: Int) async {
        guard buttons.indices.contains(place), buttons[place].isEnabled else { return }
        _ = buttons[place].element.accessibilityPerformPress?()
        await settle()
    }

    /// Presses `name` and fails the check when it isn't there.
    func pressExpected(_ name: String, file: StaticString = #filePath, line: UInt = #line) async {
        let pressed = await press(name)
        XCTAssertTrue(pressed, "no button “\(name)” to press; there are: \(buttons.map { $0.isEnabled ? $0.name : "(\($0.name))" })", file: file, line: line)
    }

    /// Types a key with Command held, as a keyboard shortcut.
    func command(_ key: String) async -> Bool {
        let codes: [String: UInt16] = ["f": 3, "z": 6]
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: key,
                                           charactersIgnoringModifiers: key, isARepeat: false, keyCode: codes[key] ?? 0) else { return false }
        let taken = window.performKeyEquivalent(with: event)
        await settle()
        return taken
    }

    // MARK: a question asked over the screen

    /// The question asked over the screen, in its own words; nil when there is none.
    var question: String? {
        guard let panel = window.question?.panel.contentView else { return nil }
        return words(under: panel)
    }

    /// Answers it with Cancel, or with the choice that isn't Cancel. False
    /// when nothing was asked.
    @discardableResult func answer(cancel: Bool) async -> Bool {
        guard let (panel, handler) = window.question, let content = panel.contentView else { return false }
        func isChosen(_ name: String) -> Bool { (name.lowercased() == "cancel") == cancel }
        if let handler, String(describing: type(of: panel)).contains("Alert") {
            // An alert shows its buttons in an order of its own; each one's
            // tag is what the alert answers with.
            guard let button = Self.nativeButtons(in: content).first(where: { isChosen($0.title) }) else { return false }
            window.forgetQuestion()
            handler(NSApplication.ModalResponse(rawValue: button.tag))
        } else {
            guard let choice = controls(under: content).first(where: { $0.role == "AXButton" && isChosen($0.name) }) else { return false }
            window.forgetQuestion()
            _ = choice.element.accessibilityPerformPress?()
        }
        await settle(0.2)
        return true
    }

    private static func nativeButtons(in view: NSView) -> [NSButton] {
        (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(nativeButtons)
    }

    // MARK: drawing

    /// The screen as it is, with a question asked over it written in its
    /// middle: an alert is macOS's own to draw, and off screen it stays blank,
    /// so this shows what it says and not how it looks.
    func picture() -> NSBitmapImageRep? {
        guard let picture = Self.draw(view) else { return nil }
        guard let panel = window.question?.panel.contentView else { return picture }
        let buttons = Self.nativeButtons(in: panel).map(\.title).filter { !$0.isEmpty }
        let said = words(under: panel).split(separator: "\n").map(String.init).filter { !buttons.contains($0) }
        var lines: [String] = []
        for line in said where !lines.contains(line) { lines.append(line) }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let text = NSAttributedString(string: (lines + [buttons.map { "[ \($0) ]" }.joined(separator: "   ")]).joined(separator: "\n\n"),
                                      attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black, .paragraphStyle: style])
        let size = text.boundingRect(with: NSSize(width: 300, height: 1000), options: .usesLineFragmentOrigin).size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        NSColor.black.withAlphaComponent(0.3).setFill()
        view.bounds.fill(using: .sourceOver)
        let place = NSRect(x: (view.bounds.width - 300) / 2, y: (view.bounds.height - size.height) / 2, width: 300, height: size.height)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: place.insetBy(dx: -20, dy: -20), xRadius: 14, yRadius: 14).fill()
        text.draw(with: place, options: .usesLineFragmentOrigin)
        return picture
    }

    private static func draw(_ view: NSView) -> NSBitmapImageRep? {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }
}
