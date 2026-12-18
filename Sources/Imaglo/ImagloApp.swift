import SwiftUI
import GalleryCore


@main
struct ImagloApp: App {
    var body: some Scene {
        WindowGroup {
            Gallery().onAppear {
                if Bundle.main.bundleURL.pathExtension != "app",
                   let url = Bundle.module.url(forResource: "Tuna", withExtension: "icns"),
                   let icon = NSImage(contentsOf: url) {
                    NSApp.applicationIconImage = icon
                }
            }
        }
    }
}

struct Gallery: View {
    @AppStorage("startupFolder") private var startupFolder = ""
    @AppStorage("tileWidth") private var size = TileSize.medium
    @AppStorage("squareCrop") private var square = false
    @State private var library = Library()
    @State private var folder: URL? = initialFolder(from: .standard)

    static func initialFolder(from defaults: UserDefaults) -> URL? {
        guard let path = defaults.string(forKey: "startupFolder"), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    @State private var files: [URL] = []
    @State private var error: String?
    @State private var completed: UUID?
    @State private var revision = UUID()
    @State private var byChat = false
    @State private var gridPosition = ScrollOffset()
    @State private var rowPositions: [URL: ScrollOffset] = [:]
    @State private var topChat: URL?
    @State private var rows: [ChatRow]?
    @State private var preview: PreviewTarget?

    private func showPreview(_ url: URL) {
        preview = PreviewTarget(url: url)
    }

    var body: some View {
        GeometryReader { geometry in
            browser
                .sheet(item: $preview) { target in
                    ImagePreview(url: target.url)
                        .frame(width: max(240, geometry.size.width - 32),
                               height: max(160, geometry.size.height - 64))
                }
        }
        .frame(minWidth: 280, minHeight: 220)
    }

    private var browser: some View {
        VStack(spacing: 8) {
            HStack {
                Picker("場所", selection: Binding(
                    get: { folder },
                    set: { if let url = $0 { openFolder(url) } }
                )) {
                    Text("Downloads").tag(Optional(URL.downloadsDirectory))
                    Text("生成画像").tag(Optional(library.generatedRoot))
                    if let folder, folder != .downloadsDirectory, !library.supportsChats(in: folder) {
                        Text(folder.lastPathComponent).tag(Optional(folder))
                    }
                }.pickerStyle(.segmented).labelsHidden()
                if library.supportsChats(in: folder) {
                    Picker("表示", selection: $byChat) {
                        Text("一覧").tag(false)
                        Text("チャット別").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }.padding(.horizontal).padding(.top, 8)
            Group {
            if folder != nil && completed != revision {
                ProgressView()
            } else if let error {
                ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
            } else if folder == nil {
                Button("フォルダを開く…", action: choose)
            } else {
                ZStack {
                    Group {
                        if files.isEmpty {
                            ContentUnavailableView("画像がありません", systemImage: "photo")
                        } else {
                            OrderedGrid(scope: "folder:" + (folder?.path ?? ""), files: files, size: size,
                                        square: square, position: gridPosition, preview: showPreview)
                        }
                    }
                    .opacity(byChat ? 0 : 1).allowsHitTesting(!byChat).accessibilityHidden(byChat)
                    chatList
                        .opacity(byChat ? 1 : 0).allowsHitTesting(byChat).accessibilityHidden(!byChat)
                }
                .id(revision)
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(library.supportsChats(in: folder) ? "生成画像" : folder?.lastPathComponent ?? "Imaglo")
        .toolbar {
            Button("フォルダを開く", systemImage: "folder", action: choose)
                .keyboardShortcut("o")
            if let folder {
                let pinned = startupFolder == folder.path
                let label = pinned ? "起動時のフォルダ指定を解除" : "起動時にこのフォルダを開く"
                Button(label, systemImage: pinned ? "house.fill" : "house") {
                    startupFolder = pinned ? "" : folder.path
                }
                .help(label)
            }
            Picker("サイズ", selection: $size) {
                ForEach(TileSize.allCases, id: \.self) { value in
                    Text("\(value.rawValue) pt").tag(value)
                }
            }.fixedSize()
            if byChat {
                Toggle("正方形", systemImage: "square", isOn: $square)
                    .help("正方形に切り抜く")
            } else {
                Picker("並べ方", selection: $square) {
                    Image(systemName: "rectangle.grid.2x2").tag(false).help("段組み").accessibilityLabel("段組み")
                    Image(systemName: "square.grid.2x2").tag(true).help("正方形グリッド").accessibilityLabel("正方形グリッド")
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Button("再読み込み", systemImage: "arrow.clockwise") { revision = UUID() }
                .keyboardShortcut("r").disabled(folder == nil)
        }
        .task(id: revision) { [revision, folder] in
            guard let folder else { return }
            rows = nil
            error = nil
            do {
                let result = try await library.snapshot(in: folder)
                guard revision == self.revision, !Task.isCancelled else { return }
                files = result.files
                rows = result.rows
                rowPositions = Dictionary(uniqueKeysWithValues: result.rows.map {
                    ($0.id, rowPositions[$0.id] ?? ScrollOffset())
                })
            } catch {
                guard revision == self.revision, !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            completed = revision
        }
    }

    @ViewBuilder private var chatList: some View {
        if let rows {
            if rows.isEmpty {
                ContentUnavailableView("画像がありません", systemImage: "photo")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(rows) { row in
                            VStack(alignment: .leading) {
                                ChatRowTitle(title: row.id == folder ? "直下の画像" : row.id.lastPathComponent)
                                OrderedGrid(scope: "chat:" + row.id.path, files: row.images, size: size, square: square,
                                            horizontal: true, position: rowPositions[row.id] ?? ScrollOffset(),
                                            preview: showPreview)
                                    .frame(height: CGFloat(size.rawValue) + 16)
                            }
                            .padding(.horizontal, 12)
                            .containerRelativeFrame(.horizontal, alignment: .leading)
                        }
                    }.scrollTargetLayout().padding(.top, 4)
                }.scrollPosition(id: $topChat, anchor: .top)
            }
        } else if byChat {
            ProgressView()
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { openFolder(url) }
    }

    private func openFolder(_ url: URL) {
        let target = library.supportsChats(in: url) ? library.generatedRoot : url
        if folder != target {
            byChat = false
            gridPosition = ScrollOffset()
            rowPositions = [:]
            topChat = nil
        }
        folder = target
        revision = UUID()
    }
}

struct ChatRowTitle: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .lineLimit(1).minimumScaleFactor(0.8).truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(title)
    }
}

private struct OrderedGrid: View {
    private static let orders = Bundle.main.bundleIdentifier == "local.imaglo.viewer.preview"
        ? OrderStore(directory: URL.applicationSupportDirectory.appending(path: "Imaglo Preview/Orders"))
        : OrderStore.shared

    let scope: String
    let files: [URL]
    let size: TileSize
    let square: Bool
    var horizontal = false
    let position: ScrollOffset
    let preview: (URL) -> Void
    @State private var order: [URL]?
    @State private var failure: String?
    @State private var saving = false

    var body: some View {
        Group {
            if let order {
                CollectionGrid(files: order, size: size, square: square,
                               horizontal: horizontal, position: position, preview: preview) { next in
                    self.order = next
                    guard !saving else { return }
                    saving = true
                    Task {
                        var persisted = order
                        defer { saving = false }
                        // Coalesce rapid drops without letting an older write undo a newer one.
                        while let latest = self.order, latest != persisted {
                            do {
                                try await Self.orders.save(latest, scope: scope)
                                persisted = latest
                            } catch {
                                if self.order == latest {
                                    self.order = persisted
                                    failure = error.localizedDescription
                                    return
                                }
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .task(id: scope) {
            guard order == nil else { return }
            let restored = await Self.orders.restore(files, scope: scope)
            if !Task.isCancelled { order = restored }
        }
        .alert("並び順を保存できませんでした", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) { Button("OK") { failure = nil } } message: { Text(failure ?? "") }
    }
}
