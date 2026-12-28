import Foundation

/// Which copy of the app this is. Its settings, its folder and the key to its
/// transcripts all go by its bundle ID, so that a trial build beside the
/// released app shares none of them.
public struct AppIdentity: Equatable, Sendable {
    /// The one people download.
    public static let released = AppIdentity(bundleID: "com.jukenzie.soapcap-relay")

    public let bundleID: String

    public init(bundleID: String) { self.bundleID = bundleID }

    /// One run from the package has no Info.plist to say who it is, and
    /// counts as the released one.
    public init(of bundle: Bundle) { self = bundle.bundleIdentifier.map(AppIdentity.init) ?? .released }

    public static var current: AppIdentity { AppIdentity(of: .main) }

    /// The name of its folder in Application Support. The released one has
    /// the app's name for it, where 0.1.0 put the model.
    public var folder: String { self == .released ? "Soapcap Relay" : bundleID }

    /// Its folder there: the model, and the transcripts it keeps.
    public var support: URL { URL.applicationSupportDirectory.appending(path: folder, directoryHint: .isDirectory) }
}
