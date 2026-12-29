import AppKit
import SwiftUI
import XCTest

/// A window that never comes on screen: whoever is at the Mac is using it
/// while the tests run. It says it is the key window, so that it takes keys
/// and draws as the window in front does.
final class OffScreenWindow: NSWindow {
    /// A question asked over it, caught instead of shown.
    private(set) var question: NSWindow?
    /// Who is waiting for its answer.
    private var answered: ((NSApplication.ModalResponse) -> Void)?
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
    override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) { (question, answered) = (sheet, handler) }
    override func beginCriticalSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) { (question, answered) = (sheet, handler) }
    override func endSheet(_ sheet: NSWindow) { endSheet(sheet, returnCode: .cancel) }
    override func endSheet(_ sheet: NSWindow, returnCode: NSApplication.ModalResponse) {
        let handler = answered
        (question, answered) = (nil, nil)
        handler?(returnCode)
    }
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {}
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A view laid out off screen, pressed through what VoiceOver would be
/// given, and typed into and clicked with events of its own.
@MainActor final class OffScreen {
    let window: OffScreenWindow
    let view: NSView

    init(_ root: some View, size: NSSize, dark: Bool = false) {
        _ = Self.application
        window = OffScreenWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view = NSHostingView(rootView: root.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.controlActiveState, .key))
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
    func settle(_ seconds: Double = 0.15) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        view.layoutSubtreeIfNeeded()
    }

    // MARK: what VoiceOver is given

    private func elements(under root: AnyObject) -> [AnyObject] {
        var found: [AnyObject] = [], waiting = [root]
        while let next = waiting.popLast() {
            found.append(next)
            waiting += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }.reversed()
        }
        return found
    }

    private func label(_ e: AnyObject) -> String { (e.accessibilityLabel?() ?? nil) ?? "" }

    /// Asked for by name: called outright, the compiler finds two of them.
    private func value(_ e: AnyObject) -> String {
        let selector = NSSelectorFromString("accessibilityValue")
        guard let e = e as? NSObject, e.responds(to: selector) else { return "" }
        return e.perform(selector)?.takeUnretainedValue() as? String ?? ""
    }

    /// Every label and value on the screen.
    var words: [String] {
        elements(under: view).flatMap { [label($0), value($0)].filter { !$0.isEmpty } }
    }

    var buttons: [String] {
        elements(under: view).filter { $0.accessibilityRole?() == .button }.map { plain(label($0)) }
    }

    /// With plain spaces: macOS puts a narrow one before AM and PM.
    private func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }

    /// Presses the first button called exactly `name`.
    func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) async {
        guard let button = elements(under: view).first(where: { $0.accessibilityRole?() == .button && plain(label($0)) == name }) else {
            return XCTFail("no button “\(name)”; there are: \(buttons)", file: file, line: line)
        }
        _ = button.accessibilityPerformPress?()
        await settle()
    }

    private func button(_ name: String) -> AnyObject? {
        elements(under: view).first { $0.accessibilityRole?() == .button && plain(label($0)) == name }
    }

    /// Whether the button can be pressed; nil when there is none.
    func isEnabled(_ name: String) -> Bool? {
        (button(name) as? NSObject).flatMap { $0.value(forKey: "accessibilityEnabled") as? Bool }
    }

    /// Where the button is.
    func frame(_ name: String) -> NSRect? {
        ((button(name) as? NSObject)?.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue
    }

    /// What VoiceOver adds about the button.
    func hint(_ name: String) -> String? {
        (button(name) as? NSObject).flatMap { $0.value(forKey: "accessibilityHelp") as? String }
    }

    /// Answers the question that was asked, with its button of that name.
    func answer(_ name: String, file: StaticString = #filePath, line: UInt = #line) async {
        func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons) }
        // The alert's own button can't end a question that was never shown, so
        // whoever asked is told which one it was.
        guard let found = window.question?.contentView.map(buttons)?.first(where: { plain($0.title) == name }),
              let place = (found.target as? NSAlert)?.buttons.firstIndex(of: found) else {
            return XCTFail("no answer “\(name)”", file: file, line: line)
        }
        window.endSheet(window.question!, returnCode: NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + place))
        await settle(0.3)
    }

    /// Clicks the middle of the button called exactly `name`, as a mouse does.
    func click(_ name: String, file: StaticString = #filePath, line: UInt = #line) async {
        guard let button = elements(under: view).first(where: { $0.accessibilityRole?() == .button && plain(label($0)) == name }),
              let frame = ((button as? NSObject)?.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue else {
            return XCTFail("no button “\(name)”; there are: \(buttons)", file: file, line: line)
        }
        let middle = window.convertFromScreen(frame)
        await click(x: middle.midX, y: view.bounds.height - middle.midY)
    }

    /// Turns a switch. In a form the words beside it are its name.
    func toggle(_ name: String, file: StaticString = #filePath, line: UInt = #line) async {
        let switches = elements(under: view).filter { $0.accessibilityRole?() == .checkBox }
        guard let found = switches.first(where: { e in
            let beside = (e.accessibilityTitleUIElement?() ?? nil).map { label($0 as AnyObject) + " " + value($0 as AnyObject) }
            return (label(e) + " " + (beside ?? "")).contains(name)
        }) ?? (switches.count == 2 ? switches.last : nil) else { return XCTFail("no switch “\(name)”", file: file, line: line) }
        _ = found.accessibilityPerformPress?()
        await settle()
    }

    // MARK: the tag field, keys and clicks

    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    /// The open tag field, if one is.
    var tagField: NSTextField? {
        views(view).compactMap { $0 as? NSTextField }.first { $0.isEditable && $0.accessibilityLabel() == "New tag, no client names" }
    }

    /// The field above a transcript.
    var searchField: NSTextField? {
        views(view).compactMap { $0 as? NSTextField }.first { $0.isEditable && $0.placeholderString?.hasPrefix("Find") == true }
    }

    /// The view that scrolls, the tallest if there are several.
    var scroller: NSScrollView? {
        views(view).compactMap { $0 as? NSScrollView }.max { $0.frame.height < $1.frame.height }
    }

    /// Types as a keyboard does, into whatever has the keyboard.
    func type(_ text: String) async {
        for character in text { await key(String(character)) }
    }

    /// One key, by the characters it sends and its place on the keyboard.
    func key(_ characters: String, code: UInt16 = 0, shift: Bool = false) async {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
        window.sendEvent(event)
        await settle(0.05)
    }

    /// Clicks at a point of the view, counted from its top left.
    func click(x: CGFloat, y: CGFloat) async {
        let point = NSPoint(x: x, y: view.bounds.height - y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            NSApp.postEvent(event, atStart: false)
            // Taken from the queue and sent on, as a running app does, which
            // is where a monitor of clicks sees it. SwiftUI takes the press
            // in before it is let go.
            while let queued = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: Date() + 0.05, inMode: .default, dequeue: true) {
                NSApp.sendEvent(queued)
            }
            await settle(0.05)
        }
        await settle()
    }

    // MARK: drawing

    /// The view as it is. A question asked over it is written in its middle:
    /// an alert is macOS's own to draw, and off screen it stays blank, so
    /// this shows what it says and not how it looks.
    func picture(asking: (words: [String], buttons: [String])? = nil) -> NSBitmapImageRep? {
        guard let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: picture)
        var asked = asking
        if asked == nil, let panel = window.question?.contentView {
            func native(_ view: NSView) -> [String] { (view as? NSButton).map { [$0.title] } ?? view.subviews.flatMap(native) }
            let buttons = native(panel).filter { !$0.isEmpty }
            var lines: [String] = []
            for said in elements(under: panel).map(value) where !said.isEmpty && !lines.contains(said) && !buttons.contains(said) {
                lines.append(said)
            }
            asked = (lines, buttons)
        }
        guard let asked else { return picture }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let text = NSAttributedString(string: (asked.words + [asked.buttons.map { "[ \($0) ]" }.joined(separator: "   ")]).joined(separator: "\n\n"),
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
}
