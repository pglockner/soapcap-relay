import SoapcapCore
import SoapcapNote
import SwiftUI

// The Settings window: model downloads, the model tests, and its foot.

/// A download for each note model, on paths where nothing is installed:
/// the default model on this Mac, and Bonsai in a given state.
@MainActor private func downloads(bonsai state: ModelDownload.State) -> [ModelDownload] {
    NoteModel.all.map { model in
        let download = ModelDownload(file: model.weights, target: URL(fileURLWithPath: "/nonexistent/soapcap-preview/\(model.weights.name)"))
        download.show(model == .bonsai ? state : model.id == ModelCatalog.defaultModel ? .ready : .missing)
        return download
    }
}

/// The de-identification model in a given state, and whether it was ever installed.
@MainActor private func setup(_ state: ModelSetup.State, installed: Bool = true) -> ModelSetup {
    let defaults = MemoryDefaults()
    defaults.set(installed, forKey: SessionSettings.Key.deidentifyModelInstalled)
    let setup = ModelSetup(presence: { .complete }, defaults: defaults, delete: {})
    setup.show(state)
    return setup
}

#Preview("Settings, Bonsai to download") { SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.idle), downloads: downloads(bonsai: .missing)) }

#Preview("Settings, Bonsai downloading") {
    SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.idle),
                 downloads: downloads(bonsai: .working(FetchProgress(bytes: 2_100_000_000, total: 5_946_648_928, bytesPerSecond: 24_000_000))))
}

#Preview("Settings, Bonsai installed") { SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.idle), downloads: downloads(bonsai: .ready)) }

#Preview("Settings, model missing") { SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.idle), setup: setup(.missing, installed: false)) }

#Preview("Settings, model gone since it was installed") {
    SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.idle), setup: setup(.missing)).defaultScrollAnchor(.bottom)
}

#Preview("Settings, downloading") {
    SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.idle), setup: setup(.working(file: "weights.safetensors", fraction: 0.43)))
}

#Preview("Settings, model damaged") { SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.idle), setup: setup(.damaged(nil))) }

#Preview("Settings, model damaged, downloading again failed") {
    SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.idle),
                 setup: setup(.damaged("Couldn't download weights.safetensors: The Internet connection appears to be offline.")))
}

#Preview("Settings, de-identification tested good") {
    SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.good), setup: setup(.ready)).defaultScrollAnchor(.bottom)
}

#Preview("Settings, de-identification tested with a problem") {
    SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.missedName), setup: setup(.ready)).defaultScrollAnchor(.bottom)
}

#Preview("Settings, model tested good") { SettingsView(test: testedModel(.good(model: "gemma4-e4b", seconds: 48)), deidentifyTest: testedDeidentify(.idle)) }

#Preview("Settings, model being tested") {
    SettingsView(test: testedModel(.running("Drafting a SOAP note with Gemma 4 E4B…"), note: nil), deidentifyTest: testedDeidentify(.idle))
}

#Preview("Settings, the end") { SettingsView(test: SessionModel().modelTest, deidentifyTest: testedDeidentify(.idle)).defaultScrollAnchor(.bottom) }
