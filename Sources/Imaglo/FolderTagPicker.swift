import GalleryCore
import SwiftUI

struct FolderTagControl {
    let selected: Bool
    let combined: Bool
    let toggle: () -> Void

    @MainActor init?(session: GallerySession, id: GalleryRowID) {
        guard case .folder = id else { return nil }
        let expanded = session.folderTag?.id == id
        selected = expanded
        combined = session.source == .combined
        toggle = { session.selectFolderTag(expanded ? nil : id) }
    }
}

struct FolderTagOption: Identifiable {
    let id: GalleryRowID
    let name: String

    @MainActor static func options(in session: GallerySession) -> [Self] {
        guard let folder = session.folder else { return [] }
        let source = session.source
        return session.visibleRows(for: .folders).compactMap { row in
            guard case .folder(let url, _, let folded) = row.id else { return nil }
            let root = row.id.root(in: session.library, source: source, fallback: folder)
            let name = GalleryRowHeader.folderName(url, in: root, includesDescendants: folded,
                                                   combined: source == .combined)
            return Self(id: row.id, name: name)
        }
    }

    static func matching(_ query: String, in options: [Self]) -> [Self] {
        let term = query.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .joined(separator: " / ")
        return term.isEmpty ? options : options.filter { $0.name.localizedStandardContains(term) }
    }
}

struct FolderTagPicker: View {
    let session: GallerySession
    let compact: Bool
    @State private var presented = false

    var body: some View {
        let selected = session.folderTag != nil
        Button {
            presented.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: selected ? "tag.fill" : "tag")
                    .foregroundStyle(selected ? Color.accentColor : .primary)
                if !compact { Text("タグ") }
            }
        }
        .fixedSize()
        .controlSize(compact ? .small : .regular)
        .accessibilityLabel("フォルダタグで絞り込む")
        .help("フォルダタグで絞り込む")
        .disabled(session.load.initial)
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            FolderTagList(options: FolderTagOption.options(in: session), selected: session.folderTag?.id) { id in
                session.selectFolderTag(id)
                presented = false
            }
            .buttonStyle(.plain)
        }
    }
}

struct FolderTagList: View {
    let options: [FolderTagOption]
    let selected: GalleryRowID?
    let select: (GalleryRowID?) -> Void
    @State private var query = ""

    var body: some View {
        let results = FolderTagOption.matching(query, in: options)
        VStack(spacing: 8) {
            TextField("フォルダ名で検索", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let first = results.first { select(first.id) } }
            FolderTagChoice(option: nil, selected: selected == nil) { select(nil) }
            Divider()
            if results.isEmpty {
                Text("該当するフォルダがありません").foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(results) { option in
                            FolderTagChoice(option: option, selected: option.id == selected) { select(option.id) }
                                .help(option.id.folderURL?.path ?? option.name)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 312, height: 100 + CGFloat(min(10, max(1, options.count))) * 30)
    }

}

private struct FolderTagChoice: View {
    let option: FolderTagOption?
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    private var fill: Color {
        if selected { return .accentColor.opacity(0.14) }
        return hovered ? .secondary.opacity(0.12) : .clear
    }

    var body: some View {
        let name = option?.name ?? "すべてのフォルダ"
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: option == nil ? "square.grid.2x2" : "tag")
                Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark") }
            }
            .padding(.horizontal, 6).frame(height: 28)
            .background(fill, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .onHover { hovered = $0 }
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
