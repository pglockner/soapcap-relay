import AppKit
import SoapcapDeidentify
import SwiftUI
import UniformTypeIdentifiers

/// The last step: the exact text that will go, and the ways it can.
struct HandoffScreen: View {
    @EnvironmentObject var m: SessionModel
    /// Whether the question about the account is being asked.
    @State private var asksAboutAccount = false
    /// Why the file couldn't be saved, while that is being said.
    @State private var saveError: String?

    var body: some View {
        if let text = m.handoffText?.text, let session = m.session {
            VStack(alignment: .leading, spacing: 10) {
                SessionHeader(session: session) {}
                HStack {
                    Picker("Note format", selection: $m.format) {
                        ForEach(SessionModel.formats, id: \.self) {
                            Text($0 == SessionModel.noPrompt ? "No prompt" : $0.uppercased()).tag($0)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    Text("\(text.split(whereSeparator: \.isWhitespace).count.formatted()) words, exactly what will be copied")
                        .foregroundStyle(.secondary)
                        // In two lines at the smallest width.
                        .multilineTextAlignment(.trailing)
                }
                ReadingText(text: text)
                notes
                if let message = clipboardMessage(for: text) { strip(message) }
                buttons
            }
            // Something else may have been copied meanwhile.
            .onAppear { m.lookAtClipboard() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                m.lookAtClipboard()
            }
            .alert("Is your \(m.service.name) account covered by a BAA?", isPresented: $asksAboutAccount) {
                Button("Cancel", role: .cancel) {}
                Button("Yes, it’s covered") {
                    m.accountIsCovered()
                    m.handOff()
                }
            } message: {
                Text("""
                    De-identifying can miss things, so this is still patient information. It should only go to an account \
                    whose provider has signed a business associate agreement with you.

                    \(m.service.uncoveredAccounts) Relay can’t tell which account you’re signed in to.

                    You’ll be asked once for \(m.service.name).
                    """)
            }
            .alert("The file couldn't be saved", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
        }
    }

    /// What to take care over before the text goes.
    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let silent = m.silentSide {
                let then = m.format == SessionModel.noPrompt
                    ? "That side of the session is missing."
                    : "The text asks for that side’s sections to be left for you to complete."
                Text("Nothing was heard from the \(silent.rawValue.lowercased()). \(then)")
            }
            Text("Treat this as patient information. Paste it only into \(account) covered by a BAA.")
        }
        .font(.caption).foregroundStyle(.caution)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var account: String {
        switch m.service {
        case .chatGPT, .claude: "a \(m.service.name) account"
        case .copyOnly: "an account"
        }
    }

    /// What the strip says while the clipboard holds what Relay copied, or
    /// once it has been cleared. It names the session, so that one client's
    /// isn't pasted for another's.
    private func clipboardMessage(for text: String) -> Text? {
        if m.cleared { return Text(SessionModel.clearedNotice) }
        guard let copied = m.copied else { return nil }
        let dates = m.recentDates
        if copied.session != m.session?.id {
            guard let other = m.recent[copied.session] else { return Text("The clipboard holds what you copied before.") }
            return Text("The clipboard holds what you copied from the \(dates.when(other.details.began)) session.")
        }
        // Another format has been chosen since.
        if copied.text != text { return Text("The clipboard holds what you copied before.") }
        guard let began = m.session?.details.began else { return nil }
        let paste = copied.to == .copyOnly ? "" : " In \(copied.to.name), start a new chat and paste with ⌘V."
        return Text("\(Text("Copied the \(dates.time(began)) session").bold()) (\(dates.day(began))).\(paste)")
    }

    private func strip(_ message: Text) -> some View {
        HStack {
            message.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if m.copied != nil { Button("Clear clipboard") { m.clearClipboard() } }
        }
        .foregroundStyle(.quiet)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .readingBox()
    }

    /// In one row where there is room, and at the window's smallest in two.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                copyButton
                servicePicker
                saveButton
                Spacer()
                DeleteButton()
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    copyButton
                    servicePicker
                }
                HStack {
                    saveButton
                    Spacer()
                    DeleteButton()
                }
            }
        }
    }

    /// Names the session it copies, so that it can't be taken for another.
    private var copyButton: some View {
        let session = m.session.map { "\(m.recentDates.time($0.details.began)) session" } ?? "session"
        return Button(m.service == .copyOnly ? "Copy \(session)" : "Copy \(session) and open \(m.service.name)") {
            if m.mustAskAboutAccount { asksAboutAccount = true } else { m.handOff() }
        }
        .buttonStyle(.borderedProminent)
    }

    private var servicePicker: some View {
        Picker("AI service", selection: $m.service) {
            ForEach(AIService.allCases, id: \.self) { Text($0.name).tag($0) }
        }
        .labelsHidden().fixedSize()
    }

    private var saveButton: some View { Button("Save as text…", action: save) }

    /// Named for the day the session began where the Mac is.
    static func fileName(for began: Date, in zone: TimeZone = .current) -> String {
        "Session \(began.formatted(Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: zone).year().month().day())).txt"
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Tags aren’t in the file."
        panel.nameFieldStringValue = Self.fileName(for: m.session?.details.began ?? Date())
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try m.save(to: url) } catch { saveError = error.localizedDescription }
    }
}
