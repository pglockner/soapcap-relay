import AVFoundation
import SoapcapCore
import Speech

/// Whether this app can capture and transcribe, read from macOS without recording anything.
public enum Readiness {
    static func pane(_ name: String) -> URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?\(name)")!
    }

    /// The pane where the call-audio permission is turned on.
    public static let callAudioPane = pane("Privacy_AudioCapture")

    /// Has macOS put its question about the microphone.
    public static func askForMicrophone() async { _ = await AVCaptureDevice.requestAccess(for: .audio) }

    /// Has macOS put its question about system audio. The answer counts at once.
    public static func askForCallAudio() async { await CallAudio.ask() }

    /// The two permissions and speech recognition. A permission not asked
    /// for yet counts as missing, and is not asked for here. (After
    /// `tccutil reset` the app doesn't know it has to ask again for call
    /// audio, so macOS puts its question at this point.)
    public static func checks(locale: Locale = Locale(identifier: Locale.current.identifier)) async -> [Check] {
        [microphone(AVCaptureDevice.authorizationStatus(for: .audio))]
            + input(connected: AudioDevice.format(of: AudioDevice.default(.input), .input) != nil)
            + [callAudio(await CallAudio.access())] + (await speech(locale: locale))
    }

    /// A line only when no microphone is connected, as on a Mac mini with
    /// nothing plugged in. A warning, not a permission: it doesn't stop the
    /// app opening on the Ready screen, since a headset or AirPods are
    /// often connected only when the call begins.
    static func input(connected: Bool) -> [Check] {
        connected ? [] : [Check("Microphone input", .warning, "No microphone is connected. Connect one, such as a headset or AirPods, before a session.")]
    }

    static func microphone(_ status: AVAuthorizationStatus) -> Check {
        switch status {
        case .authorized:
            return Check("Microphone", .ok, "Relay can hear your side.")
        case .notDetermined:
            return Check("Microphone", .warning, "Needed to hear your side. macOS will ask whether Soapcap Relay may use the microphone; choose Allow.",
                         fix: Check.Fix(label: "Allow the microphone", action: .askForMicrophone))
        default:
            return Check("Microphone", .failed, "Turn on Soapcap Relay under Microphone, and choose Quit & Reopen when macOS offers it: Relay only sees the change once it has been reopened. Check again won't show it before then.",
                         fix: Check.Fix(label: "Open Microphone settings", url: pane("Privacy_Microphone")))
        }
    }

    static func callAudio(_ access: CallAudioAccess) -> Check {
        switch access {
        case .allowed:
            return Check("Call audio", .ok, "Relay can hear what the Mac is playing.")
        case .notAsked:
            return Check("Call audio", .warning,
                         "Needed to hear the other side. macOS will ask whether Soapcap Relay may record your system audio; choose Allow. Only sound is heard, never the screen, and none of it is kept.",
                         fix: Check.Fix(label: "Allow call audio", action: .askForCallAudio))
        case .refused:
            return Check("Call audio", .failed,
                         "Relay can't hear what the Mac is playing, so the other side of a call would be missing. Turn on Soapcap Relay under System Audio Recording Only. If macOS offers Quit & Reopen, Later will do. Then choose Check again.",
                         fix: Check.Fix(label: "Open System Audio settings", url: callAudioPane))
        }
    }

    static func speech(locale: Locale) async -> [Check] {
        let title = "Speech recognition"
        let wanted = locale.identifier(.bcp47)
        guard SpeechTranscriber.isAvailable else {
            return [Check(title, .failed, "On-device speech recognition is not available on this Mac.")]
        }
        guard await SpeechTranscriber.supportedLocales.contains(where: { $0.identifier(.bcp47) == wanted }) else {
            return [Check(title, .failed, "The language \(wanted) is not supported. Choose another in Settings.")]
        }
        guard await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == wanted }) else {
            return [Check(title, .warning, "The \(wanted) model is not installed yet. It downloads the first time you record.")]
        }
        return [Check(title, .ok, "Ready for \(wanted), on this Mac only.")]
    }

    /// Languages the on-device recognizer can transcribe, by name.
    public static func supportedLanguages() async -> [Locale] {
        await SpeechTranscriber.supportedLocales.sorted {
            let name = { (l: Locale) in Locale.current.localizedString(forIdentifier: l.identifier) ?? l.identifier }
            return name($0) < name($1)
        }
    }
}
