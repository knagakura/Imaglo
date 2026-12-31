import SwiftUI
import GalleryCore

struct Gallery: View {
    private let makeSession: () -> GallerySession
    private let book: OrderBook?

    init(folder: URL? = Gallery.initialFolder(from: .standard), library: Library = Library(),
         catalog: GalleryCatalog = .shared, book: OrderBook? = nil,
         recent: RecentFolders = .shared, defaults: UserDefaults = .standard) {
        self.book = book
        makeSession = {
            GallerySession(folder: folder, library: library, catalog: catalog, recent: recent, defaults: defaults)
        }
    }

    static func initialFolder(from defaults: UserDefaults) -> URL? {
        guard let path = defaults.string(forKey: "startupFolder"), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    var body: some View {
        // A WindowGroup can mount the same root value more than once.
        GalleryBrowser(session: makeSession(), book: book ?? OrderBook())
    }
}

struct GalleryBrowser: View {
    @State var session: GallerySession
    @State var book: OrderBook
    @State private var transfer = ImageTransfer()
    @State private var trashURL: URL?
    @State private var preview: PreviewTarget?
    @FocusState private var searching: Bool
    @AppStorage("tileWidth") private var size = TileSize.medium
    @AppStorage("squareCrop") private var square = false
    @Environment(\.undoManager) private var undoManager

    private var activeView: FolderView { session.shuffle == nil ? session.folderView : .all }
    private var showsRows: Bool { activeView != .all }
    private var viewport: RowViewport {
        switch activeView {
        case .folders: session.folderViewport
        case .chat: session.chatViewport
        case .all, .day: session.dayViewport
        }
    }

    private var actions: ImageActions {
        ImageActions(marks: session.catalog.marks, transfer: transfer,
                     requestTrash: { trashURL = $0 }, mark: session.catalog.toggle)
    }

    private var shuffleActions: ImageActions {
        var result = actions
        result.showInGallery = { session.endShuffle(showing: $0) }
        result.exitShuffle = { session.endShuffle() }
        return result
    }

    private func showPreview(_ target: PreviewTarget) {
        session.pull.cancel()
        preview = target
    }

    private var atTop: Bool {
        if showsRows && session.folderTag == nil { return viewport.atTop }
        let position: ScrollOffset
        if session.shuffle != nil { position = session.shufflePosition }
        else if session.folderTag != nil { position = session.tagPosition }
        else { position = session.gridPosition }
        guard let scroll = position.grid?.enclosingScrollView else { return true }
        return scroll.contentView.bounds.minY <= 1 - scroll.contentInsets.top
    }

    private func refreshFromTop() {
        guard !session.load.loading, preview == nil, atTop else { return }
        session.refresh()
    }

    private func rowPull(_ phase: PullToRefresh.Phase, _ delta: CGFloat) {
        guard showsRows, session.folderTag == nil, !session.load.loading else { return }
        session.pull.receive(phase, dy: delta, atTop: viewport.atTop, refresh: refreshFromTop)
    }

    var body: some View {
        GeometryReader { geometry in
            browser(width: geometry.size.width)
                .copyFeedback(transfer)
                .sheet(item: $preview) { target in
                    ImagePreview(target: target, actions: session.shuffle == nil ? actions : shuffleActions)
                        .frame(width: max(240, geometry.size.width - 32),
                               height: max(160, geometry.size.height - 64))
                }
        }
        .frame(minWidth: 280, minHeight: 220)
        .modifier(TrashConfirmation(url: $trashURL))
        .onReceive(NotificationCenter.default.publisher(for: TrashItem.didMove)) { event in
            if let url = event.object as? URL { session.didTrash(url) }
        }
        .onChange(of: session.orderScope) { resetOrdering() }
        .alert("画像の印を保存できませんでした", isPresented: Binding(
            get: { session.catalog.error != nil }, set: { if !$0 { session.catalog.error = nil } }
        )) { Button("OK") { session.catalog.error = nil } } message: { Text(session.catalog.error ?? "") }
        .onChange(of: activeView) { session.pull.cancel(); resetOrdering() }
        .alert("並び順を保存できませんでした", isPresented: Binding(
            get: { book.failure != nil }, set: { if !$0 { book.failure = nil } }
        )) {
            Button("再試行") { book.retry() }
            Button("閉じる", role: .cancel) {}
        } message: { Text(book.failure ?? "") }
    }

    private func resetOrdering() {
        undoManager?.removeAllActions(withTarget: book)
        book.sort = .manual
    }

    private var title: String {
        if session.section != .folder { return session.section.rawValue }
        return session.library.supportsChats(in: session.folder) ? "生成画像" : session.folder?.lastPathComponent ?? "Imaglo"
    }

    private var folderStart: FolderStart {
        FolderStart(recent: session.recent, generatedRoot: session.library.generatedRoot, failure: session.load.failure,
                    retry: session.refresh, choose: choose, open: session.openFolder)
    }

    private func browser(width: CGFloat) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if session.shuffle != nil {
                    Button("元の並びに戻る", systemImage: "arrow.uturn.backward") { session.endShuffle() }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("元の並びに戻る")
                    Button("もう一度", systemImage: "shuffle", action: session.draw)
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("もう一度").disabled(!session.canShuffle)
                } else if session.searchPresented {
                    TextField("ファイル名を検索", text: $session.searchText)
                        .textFieldStyle(.roundedBorder).focused($searching)
                        .onAppear { searching = true }
                        .onExitCommand(perform: session.closeSearch)
                    Button("閉じる", systemImage: "xmark.circle.fill", action: session.closeSearch)
                        .labelStyle(.iconOnly).buttonStyle(.plain).help("検索を終了")
                } else {
                    GalleryLocations(session: session, rowMode: $session.folderView, choose: choose)
                }
                if activeView == .folders {
                    FolderTagPicker(session: session, compact: width < 700)
                }
                if !session.searchPresented { Spacer(minLength: 0) }
                ViewControls(size: $size, square: $square, showingRows: showsRows, compact: width < 560)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 12).padding(.top, 8)
            Group {
                if session.showsStart {
                    folderStart
                } else if session.load.initial && session.load.loading {
                    ProgressView()
                } else if session.load.initial, let error = session.load.failure {
                    ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
                } else {
                    ZStack {
                        if showsRows, let folder = session.folder {
                            if let tag = session.folderTag {
                                rowGrid(tag, in: folder).id(tag.id)
                            } else {
                                rowList(in: folder, mode: activeView, viewport: viewport).id(activeView)
                            }
                        } else {
                            OrderedGrid(book: book, section: session.section, actions: actions,
                                        matches: session.matches, filtering: !session.searchText.isEmpty,
                                        scope: session.orderScope,
                                        files: session.files, size: size, square: square,
                                        showsFolderCopy: session.source?.folderURL != nil && session.shuffle == nil,
                                        position: session.gridPosition, preview: showPreview,
                                        allowsPlayback: session.shuffle == nil && preview == nil,
                                        snapshot: session.load.displayed)
                                .opacity(session.shuffle != nil ? 0 : 1)
                                .allowsHitTesting(session.shuffle == nil)
                                .accessibilityHidden(session.shuffle != nil)
                        }
                        if let shuffle = session.shuffle {
                            CollectionGrid(files: shuffle.files, size: size, square: square,
                                           position: session.shufflePosition, preview: showPreview, actions: shuffleActions,
                                           canReorder: false, allowsPlayback: preview == nil,
                                           snapshot: session.load.displayed, commit: { _ in })
                                .id(shuffle.id)
                                .task { session.shufflePosition.focus() }
                                .onChange(of: session.candidates, initial: true) { _, available in
                                    session.keepShuffledFiles(available)
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, Masonry.gap)
                    .background(PullRegion(pull: session.pull, atTop: { !session.load.loading && atTop }, refresh: refreshFromTop))
                    .overlay(alignment: .top) { PullIndicator(pull: session.pull, load: session.load, retry: session.refresh) }
                    .id(session.orderScope)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(title)
        .toolbar {
            if session.showsSourcePicker { MediaSourceMenu(session: session).disabled(session.shuffle != nil) }
            Button("フォルダを開く", systemImage: "folder", action: choose)
                .keyboardShortcut("o")
            if !session.showsStart && !session.recent.folders.isEmpty { folderStart.menu }
            Button("検索", systemImage: "magnifyingglass") {
                session.beginSearch()
                searching = true
            }.keyboardShortcut("f").disabled(session.shuffle != nil || (session.section == .folder && session.folder == nil))
            Menu("並び順", systemImage: "arrow.up.arrow.down") {
                SortOptions(session: session, book: book)
                Divider()
                Button("シャッフル", systemImage: "shuffle", action: session.draw)
                    .disabled(showsRows || session.searchPresented || !session.canShuffle)
            }.help(activeView == .folders && session.folderTag == nil
                ? "フォルダ: \(session.folderSort.rawValue) / フォルダ内: \(book.sort.rawValue)"
                : "並び順: " + book.sort.rawValue)
            .disabled(session.shuffle != nil || session.load.initial)
            Button("再読み込み", systemImage: "arrow.clockwise", action: session.refresh)
                .keyboardShortcut("r").disabled(session.load.loading || (session.section == .folder && session.folder == nil))
        }
        .task(id: session.query) { [query = session.query] in
            await session.search(query)
        }
        .task(id: session.load.request) { [request = session.load.request] in
            await session.loadContent(for: request)
        }
    }

    private func rowGrid(_ row: GalleryRow, in folder: URL) -> some View {
        let root = row.id.root(in: session.library, source: session.source, fallback: folder)
        let tag = FolderTagControl(combined: session.source == .combined, select: session.selectFolderTag)
        let position = row.id.tagName != nil ? session.tagPosition : (session.rowPositions[row.id] ?? ScrollOffset())
        return OrderedGrid(book: book, section: session.section, actions: actions,
                           matches: session.matches, filtering: !session.searchText.isEmpty,
                           scope: row.id.orderScope(in: folder, library: session.library),
                           files: row.images, size: size, square: square,
                           row: (row.id, root), tag: tag, position: position,
                           preview: showPreview, chatPull: rowPull, allowsPlayback: preview == nil,
                           snapshot: session.load.displayed)
            .buttonStyle(.borderless)
    }

    @ViewBuilder private func rowList(in folder: URL, mode: FolderView, viewport: RowViewport) -> some View {
        @Bindable var position = viewport
        let visibleRows = session.visibleRows(for: mode)
        if visibleRows.isEmpty {
            ContentUnavailableView(session.section.emptyMessage(filtered: session.matches != nil), systemImage: "photo")
                .onAppear { position.atTop = true }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(visibleRows.indices.lazy.map { (index: $0, row: visibleRows[$0]) }, id: \.row.id) { index, row in
                        rowGrid(row, in: folder)
                            .containerRelativeFrame(.horizontal, alignment: .leading)
                            .background(RowPrefetch.Visibility(index: index))
                    }
                }.scrollTargetLayout()
                .modifier(RowPrefetch(rows: visibleRows, folder: folder, library: session.library,
                                      book: book, size: size, marks: session.catalog.marks, matches: session.matches,
                                      snapshotID: preview == nil ? session.load.displayed?.id : nil))
                .padding(.top, 4)
                .onGeometryChange(for: Bool.self) { geometry in
                    geometry.frame(in: .scrollView(axis: .vertical)).minY >= -1
                } action: { position.atTop = $0 }
            }.scrollPosition(id: $position.topRow, anchor: .top)
                .scrollBounceBehavior(.always, axes: .vertical)
        }
    }

    private func choose() {
        if let url = FolderPicker.choose() { session.openFolder(url) }
    }
}

struct GalleryRowHeader: View {
    let id: GalleryRowID
    let folder: URL
    let count: Int
    var tag: FolderTagControl?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            title.frame(maxWidth: .infinity, alignment: .leading)
            Text("\(count.formatted())\(unit)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .lineLimit(1)
    }

    private var unit: String {
        switch id {
        case .folder(_, let media, _), .tag(_, let media, _):
            return media == .videos ? "本" : media == .gifs ? "枚" : "件"
        case .day, .chat: return "枚"
        }
    }

    @ViewBuilder private var title: some View {
        switch id {
        case .folder(let url, _, let includesDescendants):
            let components = url.pathComponents.dropFirst(folder.pathComponents.count)
            if let tag, !components.isEmpty {
                FolderTagPath(components: Array(components), source: tag.combined ? folder.lastPathComponent : nil,
                              select: tag.select)
            } else {
                let name = Self.folderName(url, in: folder, includesDescendants: includesDescendants)
                Label(name, systemImage: "folder").font(.headline).truncationMode(.middle)
                    .help(url.path).accessibilityAddTraits(.isHeader)
            }
        case .tag(let name, _, _):
            Button { tag?.select(nil) } label: {
                Label {
                    Text(verbatim: name).truncationMode(.middle)
                } icon: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.accentColor)
                }
                .font(.headline).contentShape(Rectangle())
            }
            .accessibilityLabel("\(name)、絞り込みを解除")
            .help("「\(name)」の絞り込みを解除")
        case .chat(let url):
            ChatRowTitle(title: url == folder ? "直下の画像" : url.lastPathComponent)
                .buttonStyle(.plain)
        case .day(let day):
            Group {
                if let day {
                    Text(day, format: .dateTime.year().month().day().weekday(.abbreviated).locale(Locale(identifier: "ja_JP")))
                } else {
                    Text("日付不明")
                }
            }
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
        }
    }

    static func folderName(_ url: URL, in root: URL, includesDescendants: Bool = false) -> String {
        let relative = url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: " / ")
        if !relative.isEmpty { return relative }
        return includesDescendants ? root.lastPathComponent : "\(root.lastPathComponent) 直下"
    }
}

extension GalleryRowID {
    func root(in library: Library, source: MediaSource?, fallback: URL) -> URL {
        guard case .folder(let url, _, _) = self else { return fallback }
        if let selected = source?.folderURL { return selected }
        let generated = library.generatedRoot
        return url.path == generated.path || url.path.hasPrefix(generated.path + "/")
            ? generated : library.downloadsRoot
    }

    func orderScope(in folder: URL, library: Library) -> String {
        switch self {
        case .folder(let url, let media, let includesDescendants):
            let kind = includesDescendants ? "tree" : "folder"
            return "downloads:\(kind):\(media.rawValue):" + url.path
        case .tag(let name, let media, let source):
            return "tag:\(media.rawValue):\(name)/" + (source.folderURL?.path ?? "combined")
        case .chat(let url): return "chat:" + url.path
        case .day(let day):
            let stamp = day.map { String(Int($0.timeIntervalSince1970)) } ?? "unknown"
            // Keep the original key for existing Downloads orders.
            if library.isDownloads(folder) { return "downloads:day:" + stamp }
            return "day:" + stamp + ":" + folder.standardizedFileURL.path
        }
    }
}

struct ChatRowTitle: View {
    let title: String

    var chatURL: URL? {
        guard let id = UUID(uuidString: title) else { return nil }
        return URL(string: "codex://threads/" + id.uuidString.lowercased())
    }

    private var label: some View {
        Text(verbatim: title)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .lineLimit(1).minimumScaleFactor(0.7).truncationMode(.middle)
    }

    var body: some View {
        Group {
            if let chatURL {
                Link(destination: chatURL) {
                    HStack(spacing: 4) {
                        label
                        Image(systemName: "arrow.up.right").font(.caption).accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Codexでチャットを開く: \(title)")
                .help("Codexでチャットを開く\n\(title)")
            } else {
                label.help(title)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }
}
