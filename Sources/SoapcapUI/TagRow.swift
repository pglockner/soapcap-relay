import SwiftUI

/// A transcript's tags and the way to add one: each tag with a × that takes
/// it off, then + Tag, which turns into a field where it stands.
struct TagRow: View {
    static let height: CGFloat = 22
    /// + Tag holds the room the empty field needs, so that opening the field
    /// moves nothing.
    static let slot = TagField.width(showing: "") + 16

    private enum Focus: Hashable { case tag(String), add }

    @EnvironmentObject var m: SessionModel
    @EnvironmentObject var editor: TagEditor
    let id: UUID
    let tags: [String]
    /// The day and time of the transcript, to tell one row's buttons from another's.
    let when: String
    @FocusState private var focus: Focus?

    private var isEditing: Bool { editor.editing == id }

    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(tags, id: \.self) { tag in chip(tag) }
            slot.frame(minWidth: Self.slot, minHeight: Self.height, alignment: .leading)
        }
        .onChange(of: editor.returnTo) {
            guard editor.returnTo == id else { return }
            editor.returnTo = nil
            // + Tag is back a moment after the field has gone.
            DispatchQueue.main.async { focus = .add }
        }
    }

    private func chip(_ tag: String) -> some View {
        HStack(spacing: 1) {
            // Never cut short: a row too narrow for it gets it to itself.
            Text(tag).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Button { remove(tag) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.quiet)
                    .frame(width: 18, height: 18)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focused($focus, equals: .tag(tag))
            .help("Remove")
            .accessibilityLabel("Remove tag \(tag), \(when)")
        }
        .padding(.leading, 9).padding(.trailing, 2)
        .frame(minHeight: Self.height)
        .background(.quaternary.opacity(0.7), in: Capsule())
        // Taking a tag off leaves the field beside it open.
        .background { TagFieldPart(editor: editor, isPart: isEditing) }
    }

    @ViewBuilder private var slot: some View {
        if isEditing {
            TagField(editor: editor, id: id)
                .frame(width: TagField.width(showing: editor.entry.shown))
                .padding(.horizontal, 8)
                .frame(height: Self.height)
                .background(Color(nsColor: .textBackgroundColor), in: Capsule())
                .overlay { Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5) }
                .background { TagFieldPart(editor: editor) }
                .anchorPreference(key: TagFieldBounds.self, value: .bounds) { TagFieldBounds.Value(field: $0) }
        } else {
            Button { editor.open(id, in: m.recent) } label: {
                Text("+ Tag").font(.system(size: 12)).foregroundStyle(.quiet)
                    .padding(.horizontal, 9)
                    .frame(height: Self.height)
                    .overlay { Capsule().strokeBorder(.quiet.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2])) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .focused($focus, equals: .add)
            .accessibilityLabel("Add a tag to \(when)")
        }
    }

    private func remove(_ tag: String) {
        let next = tags.firstIndex(of: tag).map { i in tags.filter { $0 != tag }.dropFirst(i).first ?? tags.filter { $0 != tag }.last }
        m.recent.removeTag(tag, from: id)
        editor.tagsChanged()
        // With the field open here, typing goes on. Otherwise the keyboard
        // stays on the next tag, or on + Tag.
        if !isEditing { focus = next.flatMap { $0 }.map(Focus.tag) ?? .add }
    }
}

/// One after another, onto the next line when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + row.height / 2), anchor: .leading, proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for (i, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            // Wider than a whole row: it wraps within itself.
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            var row = rows[rows.count - 1]
            if !row.items.isEmpty, row.width + spacing + size.width > width {
                row = Row()
                rows.append(row)
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append((i, size))
            rows[rows.count - 1] = row
        }
        return rows
    }
}
