import SoapcapCore
import SwiftUI

// The checks screen, which is also the setup screen on a first run.

private let ready = [Check("Microphone", .ok, "Relay can hear your side."),
                     Check("Call audio", .ok, "Relay can hear what the Mac is playing."),
                     Check("Speech recognition", .ok, "Ready for en-US, on this Mac only.")]

#Preview("Checks, all ready") {
    sampleScreen { $0.phase = .checks(ready + [ModelSetup.check(state: .ready)]) }
}

#Preview("Checks, de-identify model damaged") {
    sampleScreen {
        $0.setup.show(.damaged(nil))
        $0.phase = .checks(ready + [ModelSetup.check(state: .damaged(nil))])
    }
}

/// The Test under the De-identify line shows only where the model is installed.
#Preview("Checks, de-identification tested with a problem") {
    sampleScreen {
        $0.phase = .checks(ready + [ModelSetup.check(state: .ready)])
        $0.deidentifyTest.show(.missedName)
    }
}

#Preview("Checks, first run") {
    sampleScreen {
        $0.setup.show(.missing)
        $0.phase = .checks([
            Check("Microphone", .warning, "Needed to hear your side. macOS will ask whether Relay may use the microphone; choose Allow.",
                  fix: .init(label: "Allow the microphone", action: .askForMicrophone)),
            Check("Call audio", .warning,
                  "Needed to hear the other side. macOS will ask whether Relay may record your system audio; choose Allow. Only sound is heard, never the screen, and none of it is kept.",
                  fix: .init(label: "Allow call audio", action: .askForCallAudio)),
            ready[2],
            ModelSetup.check(state: .missing),
        ])
    }
}

#Preview("Checks, no microphone connected") {
    sampleScreen {
        $0.phase = .checks([
            ready[0],
            Check("Microphone input", .warning, "No microphone is connected. Connect one, such as a headset or AirPods, before a session."),
            ready[1], ready[2],
        ])
    }
}
