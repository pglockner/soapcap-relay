import SoapcapCapture
import SwiftUI

/// The choices that outlast a session, kept in the app's user defaults.
struct SessionSettings {
    enum Key {
        static let micLabel = "micLabel"
        static let systemLabel = "systemLabel"
        static let language = "language"
        static let format = "format"
        static let deidentify = "deidentify"
        /// Set once the de-identification model was installed and found working.
        static let deidentifyModelInstalled = "deidentifyModelInstalled"
        static let echoCancellation = "echoCancellation"
        /// The last version whose beta notice was acknowledged.
        static let betaNoticeSeen = "betaNoticeSeen"
    }

    var defaults: UserDefaults = .standard

    private func label(_ key: String, default fallback: String) -> String {
        let value = (defaults.string(forKey: key) ?? "").trimmingCharacters(in: .whitespaces)
        // A colon would break "Label: text" lines apart in the wrong place.
        return value.isEmpty || value.contains(":") ? fallback : value
    }

    /// Who the microphone is.
    var micLabel: String { label(Key.micLabel, default: "Therapist") }
    /// Who the call audio is.
    var systemLabel: String { label(Key.systemLabel, default: "Client") }

    /// The language to transcribe; the Mac's unless one was chosen.
    var locale: Locale {
        let id = defaults.string(forKey: Key.language) ?? ""
        return Locale(identifier: id.isEmpty ? Locale.current.identifier : id)
    }

    var format: String {
        get { defaults.string(forKey: Key.format).flatMap { SessionModel.formats.contains($0) ? $0 : nil } ?? "soap" }
        nonmutating set { defaults.set(newValue, forKey: Key.format) }
    }

    /// Whether a transcript is de-identified as soon as the session stops,
    /// once the model is installed. Otherwise De-identify waits to be chosen.
    var deidentify: Bool {
        get { defaults.object(forKey: Key.deidentify) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Key.deidentify) }
    }

    /// Whether the microphone is heard through echo cancellation, which keeps
    /// what the speakers play out of your side. Read as a session starts.
    var echoCancellation: Bool { defaults.object(forKey: Key.echoCancellation) as? Bool ?? true }
}

struct SettingsView: View {
    @AppStorage(SessionSettings.Key.micLabel) private var micLabel = ""
    @AppStorage(SessionSettings.Key.systemLabel) private var systemLabel = ""
    @AppStorage(SessionSettings.Key.language) private var language = ""
    @AppStorage(SessionSettings.Key.deidentify) private var deidentify = true
    @AppStorage(SessionSettings.Key.echoCancellation) private var echoCancellation = true
    @State private var languages: [Locale] = []
    /// Trying the de-identification model on a made-up sentence. Watched
    /// here too: what keeps it from running while a session is being
    /// recorded keeps Remove from it as well.
    @ObservedObject var deidentifyTest: DeidentifyTest
    @ObservedObject var setup = ModelSetup.shared

    var body: some View {
        Form {
            Section {
                TextField("Your microphone", text: $micLabel, prompt: Text("Therapist"))
                TextField("The call", text: $systemLabel, prompt: Text("Client"))
            } header: {
                Text("Speaker labels")
            } footer: {
                Text("Each transcript line starts with one of these.").foregroundStyle(.secondary)
            }
            Section("Language") {
                Picker("Transcribe in", selection: $language) {
                    Text("This Mac's language").tag("")
                    Divider()
                    ForEach(languages, id: \.identifier) { locale in
                        Text(Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier)
                            .tag(locale.identifier(.bcp47))
                    }
                }
            }
            Section {
                Toggle("Echo cancellation", isOn: $echoCancellation)
            } header: {
                Text("Microphone")
            } footer: {
                Text("Keeps the call, when it plays from the Mac's own speakers, out of your side of the transcript. It isn't used with headphones. If your transcripts show problems, such as your words missing or cut short, turn it off. A change counts from the next session.")
                    .foregroundStyle(.secondary)
            }
            Section {
                switch setup.state {
                case .ready:
                    HStack {
                        Label("The model is installed.", systemImage: "checkmark.circle.fill")
                        Spacer()
                        removeButton
                    }
                    deidentifyByDefault(modelReady: true)
                    DeidentifyTestView(test: deidentifyTest)
                case .working(let file, let fraction):
                    ProgressView(value: fraction) { Text(file.isEmpty ? "Setting up…" : "Getting \(file)…") }
                    // A session stopped meanwhile warns while this is on.
                    if setup.wasInstalled { deidentifyByDefault(modelReady: false) }
                case .missing, .failed:
                    if case .failed(let why) = setup.state { Text(why).foregroundStyle(.caution) }
                    Text("Needs OpenMed's PII model, a one-time 130 MB download from huggingface.co. Nothing from a session is sent.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Download model") { setup.install() }
                    // A model that was here and has gone warns while this is on,
                    // so it must stay where it can be turned off.
                    if setup.wasInstalled { deidentifyByDefault(modelReady: false) }
                case .damaged(let why):
                    if let why { Text(why).foregroundStyle(.caution) }
                    Text("The model on this Mac failed its check and isn't being used. Downloading it again replaces it: 130 MB from huggingface.co. Nothing from a session is sent.")
                        .foregroundStyle(.caution)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Download again") { setup.install() }
                        Spacer()
                        removeButton
                    }
                    if setup.ownCopy, deidentifyTest.isBlocked {
                        Text("Not while a session is being recorded.").font(.caption).foregroundStyle(.secondary)
                    }
                    deidentifyByDefault(modelReady: false)
                }
            } header: {
                Text("De-identification")
            } footer: {
                Text("Replaces names, phone numbers, dates and similar details with tokens like [FIRST_NAME_1]. Best effort: the model misses things, so read the result before sharing it.")
                    .foregroundStyle(.secondary)
            }
            Section {
                UninstallButton()
            } footer: {
                Text("Removes the model Soapcap Relay downloaded, its settings and its permissions, then moves Soapcap Relay to the Trash. It asks first.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // A fixed height that scrolls, to fit a laptop's screen.
        .frame(width: 440, height: 640)
        .task { languages = await Readiness.supportedLanguages() }
    }

    /// Deletes the de-identification model. Not offered for a folder
    /// SOAPCAP_DEIDENTIFY_MODEL names.
    @ViewBuilder private var removeButton: some View {
        if setup.ownCopy {
            Button("Remove") { setup.remove() }.disabled(deidentifyTest.isBlocked)
        }
    }

    /// The setting, and what it does with the model as it is now.
    @ViewBuilder private func deidentifyByDefault(modelReady: Bool) -> some View {
        Toggle("De-identify by default", isOn: $deidentify)
        Text(modelReady
             ? deidentify ? "Each transcript is de-identified as the session stops."
                 : "A transcript keeps its names until you choose De-identify above it, and can't be saved until then."
             : deidentify ? "The model isn't ready, so transcripts keep their names until it is downloaded again."
                 : "Transcripts keep their names, with no warning, and can't be saved.")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension SettingsView {
    /// The window as the app opens it, for this session's models.
    init(session m: SessionModel) { self.init(deidentifyTest: m.deidentifyTest) }
}

#Preview("Settings") { SettingsView(session: SessionModel()) }
