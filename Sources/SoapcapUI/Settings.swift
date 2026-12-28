import SoapcapCapture
import SoapcapDeidentify
import SwiftUI

/// The choices that outlast a session, kept in the app's user defaults.
struct SessionSettings {
    enum Key {
        static let micLabel = "micLabel"
        static let systemLabel = "systemLabel"
        static let language = "language"
        static let format = "format"
        /// Where the hand-off text was last taken to.
        static let service = "service"
        /// Followed by a service's name: set once the clinician has said that
        /// their account with it is covered by a BAA.
        static let accountCovered = "baaConfirmed-"
        /// Set once the de-identification model was installed and found working.
        static let deidentifyModelInstalled = "deidentifyModelInstalled"
        static let echoCancellation = "echoCancellation"
        /// The last version whose beta notice was acknowledged.
        static let betaNoticeSeen = "betaNoticeSeen"
        /// Whether a transcript goes a day after it was handed off.
        static let deletesHandedOff = "deletesHandedOff"
        /// How many transcripts went without ever being handed off, until
        /// that has been read. A number, and nothing of what they were.
        static let missed = "missedTranscripts"
    }

    var defaults: UserDefaults = .standard

    /// The roles of the two sides, from what was chosen for each. Anything
    /// else stored counts as nothing chosen, and the sides never share a
    /// role: their lines couldn't be told apart.
    static func roles(mic: String?, system: String?) -> (mic: SpeakerRole, system: SpeakerRole) {
        let mine = mic.flatMap(SpeakerRole.init) ?? .therapist
        let theirs = system.flatMap(SpeakerRole.init) ?? .client
        return (mine, theirs != mine ? theirs : mine == .client ? .therapist : .client)
    }

    private var roles: (mic: SpeakerRole, system: SpeakerRole) {
        Self.roles(mic: defaults.string(forKey: Key.micLabel), system: defaults.string(forKey: Key.systemLabel))
    }

    /// Who the microphone is.
    var micLabel: String { roles.mic.rawValue }
    /// Who the call audio is.
    var systemLabel: String { roles.system.rawValue }

    /// The language asked for: the one chosen, else the Mac's. What is
    /// transcribed is `transcriptionLocale()`.
    var locale: Locale {
        let id = defaults.string(forKey: Key.language) ?? ""
        return Locale(identifier: id.isEmpty ? Locale.current.identifier : id)
    }

    /// The language to transcribe. Only English, since de-identifying has
    /// only been tested in English.
    func transcriptionLocale() async -> Locale {
        Self.transcription(asked: locale, mac: .current, supported: await Readiness.supportedLanguages())
    }

    /// `asked` if it is an English in `supported`, else the Mac's if that
    /// is, else US English.
    static func transcription(asked: Locale, mac: Locale, supported: [Locale]) -> Locale {
        Locale(identifier: english(asked, in: supported) ?? english(mac, in: supported) ?? "en-US")
    }

    /// What the language picker shows as chosen, which is what gets
    /// transcribed: the stored English language, else "" for this Mac's
    /// own, else US English.
    static func languageChoice(stored: String, mac: Locale, supported: [Locale]) -> String {
        english(Locale(identifier: stored), in: supported) ?? (english(mac, in: supported) == nil ? "en-US" : "")
    }

    /// `locale` as the recognizer writes it, if it is an English in
    /// `supported`. Only language and region count: a Mac can add settings of
    /// its own to them, such as another region's formats.
    static func english(_ locale: Locale, in supported: [Locale]) -> String? {
        guard locale.language.languageCode == .english, let region = locale.language.region else { return nil }
        let tag = "en-\(region.identifier)"
        // A Mac without speech recognition lists nothing; the checks say so.
        return supported.isEmpty || supported.contains { $0.identifier(.bcp47) == tag } ? tag : nil
    }

    var format: String {
        get { defaults.string(forKey: Key.format).flatMap { SessionModel.formats.contains($0) ? $0 : nil } ?? "soap" }
        nonmutating set { defaults.set(newValue, forKey: Key.format) }
    }

    var service: AIService {
        get { defaults.string(forKey: Key.service).flatMap(AIService.init) ?? .chatGPT }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.service) }
    }

    func isAccountCovered(_ service: AIService) -> Bool { defaults.bool(forKey: Key.accountCovered + service.rawValue) }
    func accountCovered(_ service: AIService) { defaults.set(true, forKey: Key.accountCovered + service.rawValue) }

    /// Whether the microphone is heard through echo cancellation, which keeps
    /// what the speakers play out of your side. Read as a session starts.
    var echoCancellation: Bool { defaults.object(forKey: Key.echoCancellation) as? Bool ?? true }

    /// Whether a transcript is deleted a day after its hand-off. Off at first.
    var deletesHandedOff: Bool { defaults.bool(forKey: Key.deletesHandedOff) }

    var missed: Int {
        get { defaults.object(forKey: Key.missed) as? Int ?? 0 }
        nonmutating set { defaults.set(newValue as Any?, forKey: Key.missed) }
    }
}

struct SettingsView: View {
    @AppStorage(SessionSettings.Key.micLabel) private var micLabel = ""
    @AppStorage(SessionSettings.Key.systemLabel) private var systemLabel = ""
    @AppStorage(SessionSettings.Key.language) private var language = ""
    @AppStorage(SessionSettings.Key.echoCancellation) private var echoCancellation = true
    @AppStorage(SessionSettings.Key.deletesHandedOff) private var deletesHandedOff = false
    /// How many turning the setting on would delete at once, while that is
    /// being asked about.
    @State private var due: Int?
    @State private var languages: [Locale] = []
    /// Trying the de-identification model on a made-up sentence. Watched
    /// here too: what keeps it from running while a session is being
    /// recorded keeps Remove from it as well.
    @ObservedObject var deidentifyTest: DeidentifyTest
    @ObservedObject var setup: ModelSetup
    /// The session on screen, which uninstalling would end.
    let session: SessionModel

    var body: some View {
        Form {
            Section {
                rolePicker("Your microphone", $micLabel, chosen: roles.mic, choices: SpeakerRole.allCases)
                rolePicker("The call", $systemLabel, chosen: roles.system, choices: SpeakerRole.allCases.filter { $0 != roles.mic })
            } header: {
                Text("Speaker labels")
            } footer: {
                Text("Each transcript line starts with one of these. They are roles, so a name can't get in that way.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Transcribe in", selection: shownLanguage) {
                    if SessionSettings.english(.current, in: languages) != nil {
                        Text("This Mac's language").tag("")
                        Divider()
                    }
                    ForEach(languages, id: \.identifier) { locale in
                        Text(Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier)
                            .tag(locale.identifier(.bcp47))
                    }
                }
            } header: {
                Text("Language")
            } footer: {
                Text("Relay transcribes in English only, because de-identifying has only been tested in English.")
                    .foregroundStyle(.secondary)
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
                Toggle("Delete transcripts one day after hand-off",
                       isOn: Binding(get: { deletesHandedOff }, set: { setDeletesHandedOff($0) }))
            } header: {
                Text("Recent transcripts")
            } footer: {
                Text("Only ones you’ve copied or saved, and never the one that’s open. Check the note first: Relay can’t tell whether it came out right.")
                    .foregroundStyle(.quiet)
            }
            Section {
                switch setup.state {
                case .ready:
                    HStack {
                        Label("The model is installed.", systemImage: "checkmark.circle.fill")
                        Spacer()
                        removeButton
                    }
                    DeidentifyTestView(test: deidentifyTest)
                case .working(let file, let fraction):
                    ProgressView(value: fraction) { Text(file.isEmpty ? "Setting up…" : "Getting \(file)…") }
                case .missing, .failed:
                    if case .failed(let why) = setup.state { Text(why).foregroundStyle(.caution) }
                    Text("Needs OpenMed's PII model, a one-time 130 MB download from huggingface.co. Nothing can be handed off without it. Nothing from a session is sent.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Download model") { setup.install() }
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
                }
            } header: {
                Text("De-identification")
            } footer: {
                Text("Every transcript is de-identified as its session stops: names, phone numbers, dates and similar details become tokens like [FIRST_NAME_1]. Best effort: the model misses things, so read the result.")
                    .foregroundStyle(.secondary)
            }
            Section {
                UninstallButton(session: session)
            } footer: {
                Text("Removes the model Soapcap Relay downloaded, your recent transcripts, its settings and its permissions, then moves Soapcap Relay to the Trash. It asks first.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // A fixed height that scrolls, to fit a laptop's screen.
        .frame(width: 440, height: 640)
        .task { languages = await Readiness.supportedLanguages().filter { $0.language.languageCode == .english } }
        .alert(due == 1 ? "Delete 1 handed-off transcript now?" : "Delete \(due ?? 0) handed-off transcripts now?",
               isPresented: Binding(get: { due != nil }, set: { if !$0 { due = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Delete and turn on", role: .destructive) { apply(true) }
        } message: {
            Text("""
                \(due == 1 ? "It was" : "They were") handed off more than a day ago. \(due == 1 ? "It" : "They") can’t be got back.

                From now on, each goes a day after its hand-off.
                """)
        }
    }

    /// Turning it on asks first when some would go at once.
    private func setDeletesHandedOff(_ on: Bool) {
        let waiting = session.recent.dueUnderSetting.count
        if on, waiting > 0 { due = waiting } else { apply(on) }
    }

    private func apply(_ on: Bool) {
        deletesHandedOff = on
        session.recent.sweep()
        // The list and the transcripts say when each goes.
        session.objectWillChange.send()
    }

    private var shownLanguage: Binding<String> {
        Binding(get: { SessionSettings.languageChoice(stored: language, mac: .current, supported: languages) },
                set: { language = $0 })
    }

    /// Deletes the de-identification model. Not offered for a folder
    /// SOAPCAP_DEIDENTIFY_MODEL names.
    @ViewBuilder private var removeButton: some View {
        if setup.ownCopy {
            Button("Remove") { setup.remove() }.disabled(deidentifyTest.isBlocked)
        }
    }

    /// The roles as they will be used.
    private var roles: (mic: SpeakerRole, system: SpeakerRole) { SessionSettings.roles(mic: micLabel, system: systemLabel) }

    private func rolePicker(_ title: String, _ stored: Binding<String>, chosen: SpeakerRole, choices: [SpeakerRole]) -> some View {
        Picker(title, selection: Binding(get: { chosen }, set: { stored.wrappedValue = $0.rawValue })) {
            ForEach(choices, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }
}

extension SettingsView {
    /// The window as the app opens it, for this session's models.
    init(session m: SessionModel) { self.init(deidentifyTest: m.deidentifyTest, setup: m.setup, session: m) }
}

#Preview("Settings") { SettingsView(session: SessionModel()) }
