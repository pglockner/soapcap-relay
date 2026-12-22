import SoapcapCore
import SwiftUI

/// What the app needs in order to record, and what to do about anything missing.
struct ChecksView: View {
    let checks: [Check]
    /// Trying the de-identification model, offered on its row once the model is ready.
    @ObservedObject var deidentifyTest: DeidentifyTest
    @ObservedObject var setup: ModelSetup
    /// Does what a row's button stands for.
    let perform: (Check.Fix.Action) -> Void
    let again: () -> Void
    let back: () -> Void

    /// A row as it stands now: the de-identification model may have been
    /// downloaded, or found damaged, since the checks were gathered.
    private func current(_ check: Check) -> Check {
        check.title == "De-identify" ? ModelSetup.check(state: setup.state) : check
    }

    /// A row's status, with the trial of the model counted in: one that is
    /// there but left the test name in is not ready.
    private func status(of check: Check) -> Check.Status {
        if check.title == "De-identify", check.status == .ok, deidentifyTest.foundProblem { return .warning }
        return check.status
    }

    /// While a permission or the model is missing this screen is the way in,
    /// not a report.
    private var isSetup: Bool { checks.map(current).needSetUp }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(checks.allSatisfy { status(of: current($0)) == .ok } ? "Everything is ready" : isSetup ? "Set up Soapcap Relay" : "Some things need attention")
                .font(.title2.bold())
            if isSetup {
                Text(checks.lackPermission
                     ? "Relay needs two permissions from macOS before it can record. Each button below says what you are about to see."
                     : "Relay needs its de-identification model before anything can be handed off.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(checks.map(current)) { check in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            icon(status(of: check)).frame(width: 18)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(check.title).fontWeight(.medium)
                                Text(check.detail).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let fix = check.fix {
                                    Button(fix.label) { perform(fix.action) }.controlSize(.small).padding(.top, 2)
                                }
                                if check.title == "De-identify", case .working(_, let fraction) = setup.state {
                                    ProgressView(value: fraction).frame(maxWidth: 220)
                                }
                                if check.title == "De-identify", check.status == .ok, setup.state == .ready {
                                    DeidentifyTestView(test: deidentifyTest).controlSize(.small).padding(.top, 2)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            // In a box of its own, as the transcript is: a row cut off by
            // its edge shows that there are more below.
            .scrollIndicators(.visible)
            .scrollIndicatorsFlash(onAppear: true)
            .readingBox()
            HStack {
                if isSetup {
                    Button("Check again") { again() }
                    Spacer()
                    Button("Not now") { back() }
                } else {
                    Button("Back") { back() }.keyboardShortcut(.defaultAction)
                    Button("Check again") { again() }
                }
            }
        }
    }

    @ViewBuilder private func icon(_ status: Check.Status) -> some View {
        switch status {
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}
