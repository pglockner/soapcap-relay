import SoapcapCapture
import SoapcapNote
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
        static let noteModel = "noteModel"
        static let sessionType = "sessionType"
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

    private func text(_ key: String) -> String {
        (defaults.string(forKey: key) ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// The model that drafts notes, one of `NoteModel.all`. Chosen in
    /// Settings, or beside Draft note and Regenerate.
    var noteModel: String { Self.noteModel(stored: defaults.string(forKey: Key.noteModel) ?? "") }

    /// What a stored choice of model means: that model, or else the default
    /// one. A name left from a model the app no longer offers counts as none.
    static func noteModel(stored: String) -> String {
        NoteModel.named(stored.trimmingCharacters(in: .whitespaces))?.id ?? ModelCatalog.defaultModel
    }

    /// The second half of the note's first line, e.g. "53 minutes, telehealth".
    var sessionType: String { text(Key.sessionType).isEmpty ? "telehealth" : text(Key.sessionType) }
}

struct SettingsView: View {
    @AppStorage(SessionSettings.Key.micLabel) private var micLabel = ""
    @AppStorage(SessionSettings.Key.systemLabel) private var systemLabel = ""
    @AppStorage(SessionSettings.Key.language) private var language = ""
    @AppStorage(SessionSettings.Key.noteModel) private var noteModel = ""
    @AppStorage(SessionSettings.Key.sessionType) private var sessionType = ""
    @AppStorage(SessionSettings.Key.deidentify) private var deidentify = true
    @AppStorage(SessionSettings.Key.echoCancellation) private var echoCancellation = true
    @State private var languages: [Locale] = []
    /// The note models on this Mac.
    @State private var models: [String] = []
    /// Trying the chosen note model on the sample session.
    let test: ModelTest
    /// Trying the de-identification model on a made-up sentence. Watched
    /// here too: what keeps it from running while a session is being
    /// recorded keeps Remove from it as well.
    @ObservedObject var deidentifyTest: DeidentifyTest
    @ObservedObject var setup = ModelSetup.shared
    /// One for each note model, in `NoteModel.all`'s order.
    var downloads = ModelDownload.all
    /// Ends a draft and frees the note model, before the app is uninstalled.
    var stop: () async -> Void = {}

    /// The chosen model, read from the setting this view holds and not from
    /// the stored settings: a window is drawn again only for a setting its
    /// body has read, and otherwise the picker went on showing the model it had.
    private var chosenModel: String { SessionSettings.noteModel(stored: noteModel) }

    /// The installed models, plus the chosen one even if it has since gone.
    private var choices: [String] {
        models.contains(chosenModel) ? models : [chosenModel] + models
    }

    /// Where soapcap's installer put Bonsai. Looked at only to say why it
    /// isn't used; the app never reads it.
    private static var soapcapsBonsai: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/share/soapcap/bonsai/\(NoteModel.bonsai.weights.name)")
    }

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
                Picker("Draft with", selection: Binding(get: { chosenModel }, set: { noteModel = $0 })) {
                    ForEach(choices, id: \.self) { Text(ModelCatalog.displayName(of: $0)).tag($0) }
                }
                TextField("Session type", text: $sessionType, prompt: Text("telehealth"))
                // A model still to be downloaded can't be tried, as on the
                // checks screen.
                if models.contains(chosenModel) {
                    ModelTestView(test: test, model: chosenModel)
                } else {
                    Text("\(ModelCatalog.displayName(of: chosenModel)) can be tested once it is downloaded below.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Note")
            }
            ForEach(Array(zip(NoteModel.all, downloads)), id: \.0.id) { model, download in
                Section {
                    if model == .bonsai, !models.contains(model.id), FileManager.default.fileExists(atPath: Self.soapcapsBonsai.path) {
                        Text("The copy of Bonsai that soapcap installed isn't used: Soapcap only runs model files it downloaded and checked itself.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ModelDownloadRow(name: model.displayName, needGB: model.memoryNeedGB, download: download)
                } header: {
                    Text(model.id == ModelCatalog.defaultModel ? "\(model.displayName) (default)" : model.displayName)
                } footer: {
                    Text(model.description).foregroundStyle(.secondary)
                }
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
                UninstallButton(stop: stop)
            } footer: {
                Text("Removes the models Soapcap downloaded, its settings and its permissions, then moves Soapcap to the Trash. It asks first.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // A fixed height that scrolls: with nothing downloaded yet the
        // sections are taller than a laptop's screen.
        .frame(width: 440, height: 640)
        .task { languages = await Readiness.supportedLanguages() }
        // Asked again when a model arrives or goes, so the list above follows.
        .onReceive(ModelDownload.changes) { models = ModelCatalog.installed() }
    }

    /// Deletes the de-identification model, as the note models' Remove does
    /// theirs. Not offered for a folder SOAPCAP_DEIDENTIFY_MODEL names.
    @ViewBuilder private var removeButton: some View {
        if setup.ownCopy {
            Button("Remove") { setup.remove() }.disabled(deidentifyTest.isBlocked)
        }
    }

    /// The setting, and what it does with the model as it is now.
    @ViewBuilder private func deidentifyByDefault(modelReady: Bool) -> some View {
        Toggle("De-identify by default", isOn: $deidentify)
        Text(modelReady
             ? deidentify ? "Each transcript is de-identified as the session stops, and so is its note."
                 : "A transcript keeps its names until you choose De-identify above it, and can't be saved until then."
             : deidentify ? "The model isn't ready, so transcripts keep their names until it is downloaded again."
                 : "Transcripts keep their names, with no warning, and can't be saved.")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension SettingsView {
    /// The window as the app opens it, for this session's models.
    init(session m: SessionModel) { self.init(test: m.modelTest, deidentifyTest: m.deidentifyTest) }
}

#Preview("Settings") { let m = SessionModel(); SettingsView(test: m.modelTest, deidentifyTest: m.deidentifyTest) }
