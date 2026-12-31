import SwiftUI

struct FolderTagControl {
    let combined: Bool
    let selected: Set<String>
    let toggle: (String) -> Void
}

struct FolderTagPath: View {
    let components: [String]
    let source: String?
    let selected: Set<String>
    let toggle: (String) -> Void

    private func button(_ name: String) -> some View {
        let active = selected.contains(name)
        return Button { toggle(name) } label: {
            HStack(spacing: 4) {
                Text(verbatim: name)
                if active { Image(systemName: "xmark.circle.fill").font(.caption) }
            }
            .foregroundStyle(active ? Color.accentColor : .primary)
            .padding(.vertical, 2).contentShape(Rectangle())
        }
        .help(active ? "「\(name)」の絞り込みを解除" : "「\(name)」で絞り込む")
        .accessibilityAddTraits(active ? .isSelected : [])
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
                ForEach(components.indices, id: \.self) { index in
                    let name = components[index]
                    Toggle(name, isOn: Binding(get: { selected.contains(name) }, set: { _ in toggle(name) }))
                }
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
        let selected = session.selectedFolderTags
        let title = selected.isEmpty ? "タグ" : selected.sorted().joined(separator: " + ")
        HStack(spacing: 4) {
            Button {
                presented.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: selected.isEmpty ? "tag" : "tag.fill")
                        .foregroundStyle(selected.isEmpty ? Color.primary : .accentColor)
                    if !compact {
                        Text(verbatim: title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 110)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    if compact && !selected.isEmpty {
                        Text("\(selected.count)").monospacedDigit()
                    }
                }
            }
            .accessibilityLabel("フォルダタグで絞り込む")
            .accessibilityValue(Text(verbatim: selected.isEmpty ? "すべて" : title))
            .help(selected.isEmpty ? "フォルダタグで絞り込む" : title)
            .disabled(session.load.initial)
            .popover(isPresented: $presented, arrowEdge: .bottom) {
                FolderTagList(options: session.availableFolderTags, selected: session.selectedFolderTags,
                              toggle: session.toggleFolderTag, clear: session.clearFolderTags)
                    .buttonStyle(.plain)
            }
            if !selected.isEmpty {
                Button("タグをすべて解除", systemImage: "xmark.circle.fill", action: session.clearFolderTags)
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("タグをすべて解除")
            }
        }
        .fixedSize()
        .controlSize(compact ? .small : .regular)
    }
}

struct FolderTagList: View {
    let options: [String]
    let selected: Set<String>
    let toggle: (String) -> Void
    let clear: () -> Void
    @State private var query = ""

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = options.filter { !selected.contains($0) && (term.isEmpty || $0.localizedStandardContains(term)) }
        VStack(spacing: 8) {
            TextField("タグ名で検索", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if let first = results.first {
                        toggle(first)
                        query = ""
                    }
                }
            HStack {
                Text("選択したタグをすべて含む").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("すべて解除", action: clear).disabled(selected.isEmpty)
            }
            Divider()
            if results.isEmpty && selected.isEmpty {
                Text("該当するタグがありません").foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(selected.sorted(), id: \.self) { name in
                            FolderTagChoice(name: name, selected: true) { toggle(name) }
                                .help("「\(name)」の絞り込みを解除")
                        }
                        if !selected.isEmpty && !results.isEmpty { Divider() }
                        ForEach(results, id: \.self) { name in
                            FolderTagChoice(name: name, selected: false) { toggle(name) }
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
    let name: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    private var fill: Color {
        if selected { return .accentColor.opacity(0.14) }
        return hovered ? .secondary.opacity(0.12) : .clear
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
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
