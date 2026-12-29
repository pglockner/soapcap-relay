#if DEBUG
import SoapcapCapture
import SoapcapCore
import SwiftUI

// Ready, Transcribing and Paused, and what follows Stop.

/// A call that nothing is heard from but `lines`.
private final class PreviewCall: Capturing {
    let live: AsyncStream<LiveLine>
    /// Whether it never comes up.
    var isStuck = false
    init(_ lines: [LiveLine]) { live = AsyncStream { for line in lines { $0.yield(line) } } }
    func start(micLabel: String, systemLabel: String, locale: Locale, echoCancellation: Bool) async throws {
        if isStuck { try await Task.sleep(for: .seconds(3600)) }
    }
    func pause() {}
    func resume() {}
    func stop() async -> [Segment] { [] }
}

/// A recording that has run for so many seconds.
@MainActor private func recordingScreen(seconds: Int, lines: [LiveLine] = previewLines, isPaused: Bool = false) -> some View {
    var ahead: TimeInterval = 0
    let m = SessionModel(makeCapture: { PreviewCall(lines) }, now: { Date() + ahead })
    m.start()
    Task {
        while m.phase != .recording { try? await Task.sleep(for: .milliseconds(10)) }
        ahead = TimeInterval(seconds)
        m.tick()
        if isPaused { m.pause() }
    }
    return ContentView().environmentObject(m).frame(width: 560, height: 420)
}

#Preview("Ready") { sampleScreen { _ in } }

#Preview("Ready, wide window") {
    ContentView().environmentObject(SessionModel()).frame(width: 900, height: 420)
}

#Preview("Ready, with something needing attention") {
    sampleScreen { $0.needsAttention = true }
}

#Preview("Waiting to begin") {
    let call = PreviewCall([])
    call.isStuck = true
    let m = SessionModel(makeCapture: { call })
    m.start()
    return ContentView().environmentObject(m).frame(width: 560, height: 420)
}

#Preview("Recording") {
    recordingScreen(seconds: 754)
}

#Preview("Recording, dark") {
    recordingScreen(seconds: 754).preferredColorScheme(.dark)
}

#Preview("Transcribing, just started") {
    recordingScreen(seconds: 4, lines: [])
}

#Preview("Paused") {
    recordingScreen(seconds: 754, isPaused: true)
}

#Preview("Finishing a session") {
    sampleScreen { $0.phase = .working("Finishing transcription…") }
}

#Preview("Error") {
    sampleScreen {
        $0.phase = .error("Relay can't use the microphone. Turn it on for Soapcap Relay in System Settings > Privacy & Security > Microphone, then quit and reopen Soapcap Relay.")
    }
}
#endif
