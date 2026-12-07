import SoapcapCore
import SwiftUI

// The checks screen, which is also the setup screen on a first run.

#Preview("Checks, all ready") {
    sampleScreen {
        $0.phase = .checks([
            Check("Microphone", .ok, "Soapcap can hear your side."),
            Check("Call audio", .ok, "Soapcap can hear what the Mac is playing."),
            Check("Speech recognition", .ok, "Ready for en-US, on this Mac only."),
            Check("Note model", .ok, "Gemma 4 E4B is ready to draft notes."),
            Check("De-identify", .ok, "The model is installed."),
            Check("Memory", .ok, "16 GB, about 10 GB free now."),
        ])
    }
}

#Preview("Checks, problems") {
    sampleScreen {
        $0.phase = .checks([
            Check("Microphone", .ok, "Soapcap can hear your side."),
            Check("Call audio", .ok, "Soapcap can hear what the Mac is playing."),
            Check("Speech recognition", .ok, "Ready for en-US, on this Mac only."),
            Check("Note model", .failed, "Gemma 4 E4B's model file isn't on this Mac. Get it in Settings (Cmd-comma).\nOr choose another model in Settings.",
                  fix: .init(label: "Open Settings", action: .showSettings)),
            Check("De-identify", .warning, "Optional and not set up. The model is a 130 MB download in Settings.",
                  fix: .init(label: "Open Settings", action: .showSettings)),
        ])
    }
}

#Preview("Checks, de-identify model damaged") {
    sampleScreen {
        $0.phase = .checks([
            Check("Microphone", .ok, "Soapcap can hear your side."),
            Check("Call audio", .ok, "Soapcap can hear what the Mac is playing."),
            Check("Speech recognition", .ok, "Ready for en-US, on this Mac only."),
            Check("Note model", .ok, "Gemma 4 E4B is ready to draft notes."),
            ModelSetup.check(state: .damaged(nil)),
            Check("Memory", .ok, "16 GB, about 10 GB free now."),
        ])
    }
}

/// The Test under the De-identify line shows only where the model is installed.
#Preview("Checks, de-identification tested with a problem") {
    sampleScreen {
        $0.phase = .checks([
            Check("Note model", .ok, "Gemma 4 E4B is ready to draft notes."),
            ModelSetup.check(state: .ready),
            Check("Memory", .ok, "16 GB, about 10 GB free now."),
        ])
        $0.deidentifyTest.show(.missedName)
    }
}

#Preview("Checks, first run") {
    sampleScreen {
        $0.phase = .checks([
            Check("Microphone", .warning, "Needed to hear your side. macOS will ask whether Soapcap may use the microphone; choose Allow.",
                  fix: .init(label: "Allow the microphone", action: .askForMicrophone)),
            Check("Call audio", .warning,
                  "Needed to hear the other side. macOS will ask whether Soapcap may record your system audio; choose Allow. Only sound is heard, never the screen, and none of it is kept.",
                  fix: .init(label: "Allow call audio", action: .askForCallAudio)),
            Check("Speech recognition", .ok, "Ready for en-US, on this Mac only."),
            Check("Note model", .ok, "Gemma 4 E4B is ready to draft notes."),
            Check("De-identify", .warning, "Optional and not set up. The model is a 130 MB download in Settings.",
                  fix: .init(label: "Open Settings", action: .showSettings)),
        ])
    }
}

#Preview("Checks, model tested with a problem") {
    sampleScreen {
        $0.phase = .checks([
            Check("Microphone", .ok, "Soapcap can hear your side."),
            Check("Call audio", .ok, "Soapcap can hear what the Mac is playing."),
            Check("Note model", .ok, "Gemma 4 E4B is ready to draft notes."),
            Check("Memory", .ok, "16 GB, about 10 GB free now."),
        ])
        $0.modelTest.show(.problem(model: "gemma4-e4b", reasons: ["ASSESSMENT is empty or \"Not addressed\""]), note: previewSampleNote)
    }
}

#Preview("Checks, no microphone connected") {
    sampleScreen {
        $0.phase = .checks([
            Check("Microphone", .ok, "Soapcap can hear your side."),
            Check("Microphone input", .warning, "No microphone is connected. Connect one, such as a headset or AirPods, before a session."),
            Check("Call audio", .ok, "Soapcap can hear what the Mac is playing."),
            Check("Speech recognition", .ok, "Ready for en-US, on this Mac only."),
            Check("Note model", .ok, "Gemma 4 E4B is ready to draft notes."),
        ])
    }
}

#Preview("Checks, model being tested") {
    sampleScreen {
        $0.phase = .checks([
            Check("Microphone", .ok, "Soapcap can hear your side."),
            Check("Call audio", .ok, "Soapcap can hear what the Mac is playing."),
            Check("Note model", .ok, "Gemma 4 E4B is ready to draft notes."),
            Check("Memory", .ok, "16 GB, about 10 GB free now."),
        ])
        $0.modelTest.show(.running("Drafting a SOAP note…", tokens: 240))
    }
}
