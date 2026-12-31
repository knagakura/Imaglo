import SwiftUI

struct FolderTagControl {
    let combined: Bool
    let select: (String?) -> Void
}

struct FolderTagPath: View {
    let components: [String]
    let source: String?
    let select: (String?) -> Void

    private func button(_ name: String) -> some View {
        Button { select(name) } label: {
            Text(verbatim: name).padding(.vertical, 2).contentShape(Rectangle())
        }
        .help("「\(name)」で絞り込む")
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Image(systemName: "tag").foregroundStyle(.secondary)
                if let source { Text(verbatim: source).foregroundStyle(.secondary) }
                ForEach(components.indices, id: \.self) { index in
                    if index > 0 || source != nil {
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                    button(components[index])
                }
            }
            .fixedSize()
            Menu {
                ForEach(components.indices, id: \.self) { index in button(components[index]) }
            } label: {
                let path = ([source].compactMap { $0 } + components).joined(separator: " / ")
                Label(path, systemImage: "tag").truncationMode(.middle).help(path)
            }
            .menuStyle(.borderlessButton)
        }
        .font(.headline).lineLimit(1)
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
            FolderTagList(options: session.availableFolderTags, selected: session.folderTag?.id.tagName) { name in
                session.selectFolderTag(name)
                presented = false
            }
            .buttonStyle(.plain)
        }
    }
}

struct FolderTagList: View {
    let options: [String]
    let selected: String?
    let select: (String?) -> Void
    @State private var query = ""

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = term.isEmpty ? options : options.filter { $0.localizedStandardContains(term) }
        VStack(spacing: 8) {
            TextField("タグ名で検索", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let first = results.first { select(first) } }
            FolderTagChoice(option: nil, selected: selected == nil) { select(nil) }
            Divider()
            if results.isEmpty {
                Text("該当するタグがありません").foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(results, id: \.self) { name in
                            FolderTagChoice(option: name, selected: name == selected) { select(name) }
                                .help(name)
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
    let option: String?
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    private var fill: Color {
        if selected { return .accentColor.opacity(0.14) }
        return hovered ? .secondary.opacity(0.12) : .clear
    }

    var body: some View {
        let name = option ?? "すべてのフォルダ"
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
