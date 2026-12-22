import AppKit

/// Where the hand-off text can be taken to.
enum AIService: String, CaseIterable {
    case chatGPT, claude, copyOnly

    /// As the picker and the button name it.
    var name: String { "" }
}

/// Reaching an AI service outside this app. Tests give one of their own:
/// the real one opens things on the screen.
struct Launcher {
    /// Where the Mac app with this bundle ID is, if it is installed.
    var appURL: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    var openApp: (URL) -> Void = { NSWorkspace.shared.openApplication(at: $0, configuration: NSWorkspace.OpenConfiguration()) }
    var openPage: (URL) -> Void = { NSWorkspace.shared.open($0) }
}
