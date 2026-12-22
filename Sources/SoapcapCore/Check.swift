import Foundation

/// One line of a readiness report: something the app needs, and whether it has it.
public struct Check: Equatable, Sendable, Identifiable {
    public enum Status: Equatable, Sendable { case ok, warning, failed }

    /// A button that puts it right, or starts to.
    public struct Fix: Equatable, Sendable {
        public enum Action: Equatable, Sendable {
            /// Opens a pane of System Settings, or a web page.
            case open(URL)
            /// Has macOS ask for the microphone.
            case askForMicrophone
            /// Has macOS ask to hear the call, and reports the answer.
            case askForCallAudio
            /// Downloads the de-identification model.
            case downloadModel
        }

        public var label: String
        public var action: Action

        public init(label: String, action: Action) {
            self.label = label
            self.action = action
        }

        public init(label: String, url: URL) { self.init(label: label, action: .open(url)) }
    }

    public var title: String
    public var status: Status
    public var detail: String
    public var fix: Fix?
    public var id: String { title }

    public init(_ title: String, _ status: Status, _ detail: String, fix: Fix? = nil) {
        self.title = title
        self.status = status
        self.detail = detail
        self.fix = fix
    }

    /// The titles of the two checks that are permissions from macOS.
    public static let permissions = ["Microphone", "Call audio"]
}

extension Sequence<Check> {
    /// Whether a permission is still to be given. Until both are, there is
    /// no session to be had.
    public var lackPermission: Bool {
        contains { Check.permissions.contains($0.title) && $0.status != .ok }
    }

    /// Whether the setup screen is the place to start: a permission is still
    /// to be given, or the model still to be downloaded.
    public var needSetUp: Bool {
        lackPermission || contains { $0.fix?.action == .downloadModel }
    }

    /// Whether something stands in the way of a session: a permission still
    /// to give, or a check that failed. A warning alone does not.
    public var needAttention: Bool {
        lackPermission || contains { $0.status == .failed }
    }
}
