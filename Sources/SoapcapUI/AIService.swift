import AppKit

/// Where the hand-off text can be taken to.
enum AIService: String, CaseIterable {
    case chatGPT, claude, copyOnly

    /// As the picker and the button name it.
    var name: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .claude: "Claude"
        case .copyOnly: "Copy only"
        }
    }

    /// Its Mac app's bundle ID and its website; nil when there is nothing to
    /// open. The address is fixed: nothing of a session ever goes in it.
    private var place: (bundleID: String, page: String)? {
        switch self {
        case .chatGPT: ("com.openai.chat", "https://chatgpt.com/")
        case .claude: ("com.anthropic.claudefordesktop", "https://claude.ai/new")
        case .copyOnly: nil
        }
    }

    /// The accounts of this service that come without a business associate
    /// agreement, and when that was looked up.
    var uncoveredAccounts: String {
        switch self {
        case .chatGPT: "ChatGPT Free, Go, Plus, Pro and Business accounts don’t have one (checked December 2026)."
        case .claude: "Claude Free, Pro, Max, Ultra and Team accounts don’t have one (checked December 2026)."
        case .copyOnly: ""
        }
    }

    /// Brings it up: its Mac app if that is installed, or else its website.
    func open(with launcher: Launcher) {
        guard let place else { return }
        if let app = launcher.appURL(place.bundleID) {
            launcher.openApp(app)
        } else if let page = URL(string: place.page) {
            launcher.openPage(page)
        }
    }
}

/// Reaching an AI service outside this app. Tests give one of their own:
/// the real one opens things on the screen.
struct Launcher {
    /// Where the Mac app with this bundle ID is, if it is installed.
    var appURL: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    var openApp: (URL) -> Void = { NSWorkspace.shared.openApplication(at: $0, configuration: NSWorkspace.OpenConfiguration()) }
    var openPage: (URL) -> Void = { NSWorkspace.shared.open($0) }
}
