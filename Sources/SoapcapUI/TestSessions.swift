import SoapcapCore
import SwiftUI

/// A made-up session, for trying de-identifying without recording. build.sh
/// puts them in a trial build when asked, and in no other.
struct TestSession: Identifiable {
    /// Named like "04-risk-disclosure-17min.txt": its place in the list, its
    /// name and its length.
    let id: URL
    let name: String
    let minutes: Int

    init?(file: URL) {
        let parts = file.deletingPathExtension().lastPathComponent.split(separator: "-")
        guard file.pathExtension == "txt", parts.count > 2, let minutes = Int(parts[parts.count - 1].dropLast("min".count))
        else { return nil }
        let name = parts.dropFirst().dropLast().joined(separator: " ")
        id = file
        self.name = name.prefix(1).uppercased() + name.dropFirst()
        self.minutes = minutes
    }

    /// Those in `folder`, in order. None in an app built without them.
    static func all(in folder: URL? = Bundle.main.resourceURL?.appending(path: "test-sessions")) -> [TestSession] {
        let files = folder.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
        return (files ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap(TestSession.init)
    }

    /// Hands its lines over as Stop would, spread evenly over its length.
    @MainActor func load(into m: SessionModel) {
        guard let text = try? String(contentsOf: id, encoding: .utf8) else { return }
        let lines = text.split(whereSeparator: \.isNewline)
        let segments = lines.enumerated().compactMap { i, line -> Segment? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return Segment(speaker: String(parts[0]), start: Double(i * minutes * 60 / lines.count), id: i, text: String(parts[1]))
        }
        m.takeUp(segments, mic: "Therapist", system: "Client", seconds: minutes * 60)
    }
}

/// The Test menu of a trial build.
struct TestMenu: Commands {
    @ObservedObject var m: SessionModel
    let sessions: [TestSession]
    @AppStorage(SessionSettings.Key.betaNoticeSeen) private var betaNoticeSeen = ""
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Test") {
            ForEach(sessions) { session in
                Button("\(session.name) (\(session.minutes) min)") {
                    session.load(into: m)
                    openWindow(id: SessionMenu.window)
                }
            }
            // Only from the Ready screen.
            .disabled(m.phase != .idle || Beta.needsNotice(version: AppVersion.current.marketing, seen: betaNoticeSeen))
        }
    }
}
