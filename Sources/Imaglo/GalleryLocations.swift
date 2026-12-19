import SwiftUI
import GalleryCore

private enum Location: Hashable {
    case folder(URL?)
    case album(GallerySection)
}

struct GalleryLocations: View {
    let session: GallerySession
    @Binding var rowMode: Bool
    let choose: () -> Void

    private func locationPicker(compact: Bool = false) -> some View {
        let section = session.section
        let folder = session.folder
        let library = session.library
        return Picker("場所", selection: Binding<Location>(
            get: { section == .folder ? .folder(folder) : .album(section) },
            set: { value in
                switch value {
                case .folder(let url):
                    if let url { session.openFolder(url) } else { choose() }
                case .album(let album):
                    session.selectAlbum(album)
                }
            }
        )) {
            if let folder, !session.showsGeneratedImages {
                Text(verbatim: folder.lastPathComponent).tag(Location.folder(folder))
            } else {
                if folder == nil { Text("場所").tag(Location.folder(nil)) }
                Text("Downloads").tag(Location.folder(library.downloadsRoot))
                if session.showsGeneratedImages {
                    Text("生成画像").tag(Location.folder(library.generatedRoot))
                }
            }
            ForEach(session.albums, id: \.self) { album in
                if !compact || album.media != nil || album == section {
                    Text(album.rawValue).tag(Location.album(album))
                }
            }
        }.labelsHidden()
    }

    private var locationMenu: some View {
        Menu("場所", systemImage: "folder") {
            locationPicker().pickerStyle(.inline)
        }
        .labelStyle(.iconOnly).fixedSize().help("場所")
    }

    private var rowLabel: String { session.grouping == .day ? "日付別" : "チャット別" }

    private var rowPicker: some View {
        Picker("表示", selection: $rowMode) {
            Text("一覧").tag(false)
            Text(rowLabel).tag(true)
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    var body: some View {
        let hasRows = session.grouping != nil
        ViewThatFits(in: .horizontal) {
            HStack {
                locationPicker().pickerStyle(.segmented)
                if hasRows { rowPicker }
            }.fixedSize()
            HStack {
                locationMenu
                locationPicker(compact: true).pickerStyle(.segmented)
                if hasRows { rowPicker }
            }.fixedSize()
            HStack {
                locationPicker().pickerStyle(.menu)
                if hasRows { rowPicker }
            }.fixedSize()
            HStack(spacing: 6) {
                locationMenu
                if hasRows {
                    Toggle(rowLabel, systemImage: session.grouping == .day ? "calendar" : "rectangle.stack", isOn: $rowMode)
                        .labelStyle(.iconOnly).toggleStyle(.button).help(rowLabel)
                }
            }.controlSize(.small)
        }
    }
}

struct MediaSourceMenu: View {
    let session: GallerySession

    var body: some View {
        let library = session.library
        let current = session.source ?? .combined
        let downloads = MediaSource.folder(library.downloadsRoot)
        let generated = MediaSource.folder(library.generatedRoot)
        let combined = "Downloads + 生成画像"
        let name = current == generated ? "生成画像" : current.folderURL?.lastPathComponent ?? combined
        return Menu {
            Picker("表示元", selection: Binding(get: { current }, set: session.selectMediaSource)) {
                Text(combined).tag(MediaSource.combined)
                Text("Downloads").tag(downloads)
                Text("生成画像").tag(generated)
                if let custom = current.folderURL, current != downloads && current != generated {
                    Text(custom.lastPathComponent).tag(current)
                }
            }.pickerStyle(.inline)
            Divider()
            Button("フォルダを選択…") {
                if let url = FolderPicker.choose(initial: current.folderURL ?? session.folder) {
                    session.selectMediaSource(.folder(url.standardizedFileURL))
                }
            }
        } label: {
            Text(name).lineLimit(1).truncationMode(.middle)
        }
        .help("表示元: " + (current.folderURL?.path ?? combined))
    }
}
