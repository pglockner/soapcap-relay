import Foundation

/// Where this copy of the app is running from.
public enum Installation {
    /// Whether the app at `path` was opened where it was downloaded and not
    /// installed: on a disk image, in Downloads or on the Desktop, or in the
    /// temporary place macOS runs a fresh download from. A build from source
    /// in its own folder (`build` or `.build`) is none of these.
    public static func isNotInstalled(
        _ path: String, home: String = NSHomeDirectory(), isReadOnlyVolume: (String) -> Bool = isOnReadOnlyVolume
    ) -> Bool {
        // App Translocation: …/AppTranslocation/<id>/d/<name>.app
        if path.contains("/AppTranslocation/") { return true }
        // A disk image. A drive that can be written to is a fine place for an app.
        if path.hasPrefix("/Volumes/") { return isReadOnlyVolume(path) }
        // Only the name is looked at, so macOS has no folder to ask about.
        guard let folder = ["\(home)/Downloads/", "\(home)/Desktop/"].first(where: path.hasPrefix) else { return false }
        // Only below that folder, since someone's own folder may be called "build".
        return !path.dropFirst(folder.count).split(separator: "/").contains { $0 == "build" || $0 == ".build" }
    }

    public static func isOnReadOnlyVolume(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }
}
