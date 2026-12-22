import Foundation

/// Each format's instructions, kept as files so they can be read and changed
/// without touching code.
enum Prompts {
    /// In the built app they sit in Contents/Resources/prompts; under
    /// `swift build` and `swift test`, in the package's resource bundle.
    private static let directory: URL = {
        if let inApp = Bundle.main.resourceURL?.appendingPathComponent("prompts"),
           FileManager.default.fileExists(atPath: inApp.appendingPathComponent("soap.md").path) {
            return inApp
        }
        return Bundle.module.resourceURL!.appendingPathComponent("prompts")
    }()

    static func instructions(for format: NoteFormat) -> String {
        let file = directory.appendingPathComponent("\(format.rawValue).md")
        // Part of the app: without it there is nothing to run.
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { fatalError("\(file.lastPathComponent) is missing from the app") }
        return text.trimmingCharacters(in: .newlines)
    }
}
