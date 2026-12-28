import SwiftUI

/// The transcripts that are kept, the newest first: what each is, its tags,
/// where it stands, and when it goes.
struct RecentScreen: View {
    @EnvironmentObject var m: SessionModel
    @EnvironmentObject var editor: TagEditor
    /// The one whose deleting is being asked about.
    @State private var deleting: UUID?
    @State private var deletesAll = false

    /// Whether nothing is listed and something is wrong with what is kept.
    /// Saying there are none, or that the next one is kept, would be untrue.
    private var isHidden: Bool { m.recent.sessions.isEmpty && !m.recent.notices.isEmpty }

    var body: some View {
        let summary = m.recentSummary
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Recent").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if !isHidden { Text(summary.count).foregroundStyle(.quiet) }
                Spacer()
                if !m.recent.sessions.isEmpty {
                    Button("Delete all…") { deletesAll = true }.foregroundStyle(.urgent)
                }
            }
            ForEach(m.recent.notices, id: \.text) { notice in
                NoticeRow(notice: notice) { Task { await m.recent.fix(notice.kind) } }
            }
            if m.recent.missed > 0 {
                HStack(spacing: 8) {
                    Text(RecentSummary.missed(m.recent.missed)).font(.caption).foregroundStyle(.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Dismiss") { m.recent.dismissMissed() }.controlSize(.small)
                }
            }
            if m.recent.sessions.isEmpty, !isHidden {
                VStack(spacing: 6) {
                    Text("No recent transcripts").font(.title3.weight(.semibold))
                    Text(summary.emptyWords).foregroundStyle(.quiet).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
            Text(summary.footer).font(.caption).foregroundStyle(.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
        .asksToDelete($deleting, of: m)
        .alert(m.recent.sessions.count == 1 ? "Delete the transcript?" : "Delete all \(m.recent.sessions.count) transcripts?",
               isPresented: $deletesAll) {
            Button("Cancel", role: .cancel) {}
            Button(m.recent.sessions.count == 1 ? "Delete" : "Delete all \(m.recent.sessions.count)", role: .destructive) {
                for id in m.recent.sessions.map(\.id) { m.delete(id) }
            }
        } message: {
            Text(Self.lostWithAll(m.recent.sessions.map(\.details)))
        }
    }

    static func lostWithAll(_ sessions: [KeptSession.Details]) -> String {
        switch sessions.count(where: { $0.handedOff == nil }) {
        case 0 where sessions.count == 1: "It has been handed off. It can’t be got back."
        case 0: "All have been handed off. They can’t be got back."
        case 1: "1 hasn’t been handed off. Deleted transcripts can’t be got back."
        case let left: "\(left) haven’t been handed off. They can’t be got back."
        }
    }

    private var list: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(m.recent.sessions) { session in
                        RecentRow(session: session, entry: m.entry(session)) { deleting = session.id }
                            .id(session.id)
                        Divider()
                    }
                }
            }
            // Added to what the rows say, not put in its place: the open
            // field is one of them.
            .transformAnchorPreference(key: TagFieldBounds.self, value: .bounds) { $0.port = $1 }
            .accessibilityLabel("Recent transcripts, newest first")
            // Its whole row comes into view as its field opens.
            .onChange(of: editor.editing, initial: true) {
                if let id = editor.editing { scroller.scrollTo(id) }
            }
        }
    }
}

/// One transcript in the list.
private struct RecentRow: View {
    @EnvironmentObject var m: SessionModel
    let session: KeptSession
    let entry: RecentEntry
    let delete: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { m.open(session.id) } label: { Text(entry.when).fontWeight(.semibold) }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .accessibilityLabel("Open \(entry.when)")
                Text("\(entry.minutes) min").foregroundStyle(entry.isUrgent ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
                Spacer()
                EntryState(entry: entry)
            }
            HStack(alignment: .top, spacing: 4) {
                TagRow(id: session.id, tags: session.details.tags, when: entry.when)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: delete) {
                    Image(systemName: "trash").frame(width: 24, height: TagRow.height).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete…")
                .accessibilityLabel("Delete \(entry.when)…")
            }
            if let detail = entry.detail {
                HStack(spacing: 8) {
                    Text(detail).font(.caption.weight(entry.isUrgent ? .bold : .regular))
                        .foregroundStyle(entry.isUrgent ? AnyShapeStyle(.urgent) : AnyShapeStyle(.quiet))
                        .fixedSize(horizontal: false, vertical: true)
                    if entry.kind == .namesNotRemoved, let fix = m.recent.blocked(session)?.fix {
                        Button(fix) { m.fix(session.id) }.controlSize(.small)
                            .accessibilityLabel("\(fix), \(entry.when)")
                    }
                }
            }
        }
        .padding(.vertical, 7)
        .padding(.leading, 10).padding(.trailing, 14)
        .urgentRow(entry.isUrgent, otherwise: isHovered ? AnyShapeStyle(.quaternary.opacity(0.4)) : AnyShapeStyle(.clear))
        // The whole row opens it.
        .contentShape(Rectangle())
        .onTapGesture { m.open(session.id) }
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(entry.when), \(entry.minutes) min, \(entry.words)\(entry.loses == .all && entry.kind != .namesNotRemoved ? ", not saved" : "")")
    }
}

/// Where an entry stands: a symbol and words, never a color alone.
struct EntryState: View {
    let entry: RecentEntry
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: entry.symbol)
                .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeat(.continuous),
                              isActive: entry.kind == .removingNames && !reduceMotion)
                .accessibilityHidden(true)
            Text(entry.words)
        }
        .font(.system(size: 12, weight: entry.isUrgent ? .bold : entry.kind == .toHandOff ? .semibold : .regular))
        .foregroundStyle(color)
        .lineLimit(1)
        .fixedSize()
    }

    private var color: AnyShapeStyle {
        switch entry.kind {
        case .removingNames: AnyShapeStyle(.quiet)
        case .toHandOff: AnyShapeStyle(.caution)
        case .lastDay, .namesNotRemoved: AnyShapeStyle(.urgent)
        case .handedOff: AnyShapeStyle(.done)
        }
    }
}

/// Trouble with saving or deleting transcripts: one quiet line, with the
/// button that does something about it where one can.
private struct NoticeRow: View {
    let notice: RecentSessions.Notice
    let fix: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.urgent).accessibilityHidden(true)
            Text(notice.text).font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let label = notice.fix { Button(label, action: fix).controlSize(.small) }
        }
        .padding(.vertical, 7)
        .padding(.leading, 10).padding(.trailing, 8)
        .urgentRow(true)
    }
}

extension View {
    /// What is about to be lost stands out by a red edge and a tint.
    func urgentRow(_ isUrgent: Bool, otherwise: AnyShapeStyle = AnyShapeStyle(.clear)) -> some View {
        background(isUrgent ? AnyShapeStyle(.urgentTint) : otherwise)
            .overlay(alignment: .leading) {
                if isUrgent { Rectangle().fill(.urgent).frame(width: 4) }
            }
    }
}
