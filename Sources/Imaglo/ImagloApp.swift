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
        Settings { GallerySettings() }
    }
}

private enum Location: Hashable {
    case folder(URL?)
    case album(GallerySection)
}

struct Gallery: View {
    private let catalog: GalleryCatalog
    private let recent: RecentFolders
    @State private var transfer = ImageTransfer()
    @State private var section: GallerySection = .folder
    @State private var mediaSources: [GallerySection: MediaSource] = [:]
    private var source: MediaSource? { section.source(browsing: folder, choices: mediaSources) }
    private var orderScope: String { section.orderScope(folder: source?.folderURL) }
    @State private var searchPresented = false
    @State private var searchText = ""
    @State private var matches: Set<URL>?
    @State private var shuffle: ShuffleSession?
    @State private var shufflePosition = ScrollOffset()
    @FocusState private var searching: Bool
    private var sourceFiles: [URL] { section.media != nil ? files : section.members(catalog.marks) }
    private var query: GalleryQuery { GalleryQuery(searchText, files: sourceFiles) }
    private var actions: ImageActions {
        ImageActions(marks: catalog.marks, transfer: transfer, mark: catalog.toggle)
    }
    private var shuffleActions: ImageActions {
        var result = actions
        result.showInGallery = { endShuffle(showing: $0) }
        result.exitShuffle = { endShuffle() }
        return result
    }

    private var candidates: [URL] {
        sourceFiles.filter { section.includes(catalog.marks.flags[$0] ?? []) }
    }

    private func draw() {
        let current = gridPosition.grid?.dataSource as? CollectionGrid.Source
        let previous = shuffle?.files ?? current?.model.files
        shufflePosition = ScrollOffset()
        shuffle = ShuffleSession(candidates, avoiding: previous)
    }

    private func endShuffle(showing url: URL? = nil) {
        shuffle = nil
        gridPosition.focus(url)
    }
    @AppStorage("tileWidth") private var size = TileSize.medium
    @AppStorage("squareCrop") private var square = false
    @Environment(\.undoManager) private var undoManager
    @State private var book: OrderBook
    @State private var library: Library
    @State private var folder: URL?

    init(folder: URL? = Gallery.initialFolder(from: .standard), library: Library = Library(),
         catalog: GalleryCatalog = .shared, book: OrderBook = OrderBook(),
         recent: RecentFolders = .shared) {
        self.catalog = catalog
        self.recent = recent
        _book = State(initialValue: book)
        _library = State(initialValue: library)
        _folder = State(initialValue: folder)
    }

    static func initialFolder(from defaults: UserDefaults) -> URL? {
        guard let path = defaults.string(forKey: "startupFolder"), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    @State private var files: [URL] = []
    @State private var load = GalleryLoad()
    @State private var byChat = false
    @AppStorage("downloadsByDay") private var downloadsByDay = true
    private var grouping: RowGrouping? { section == .folder ? library.grouping(in: folder) : nil }
    private var rowMode: Binding<Bool> { grouping == .day ? $downloadsByDay : $byChat }
    private var showsRows: Bool { grouping != nil && rowMode.wrappedValue && shuffle == nil }
    @State private var pull = PullToRefresh()
    @State private var rowsAtTop = true
    @State private var gridPosition = ScrollOffset()
    @State private var rowPositions: [GalleryRowID: ScrollOffset] = [:]
    @State private var topRow: GalleryRowID?
    @State private var rows: [GalleryRow] = []
    @State private var preview: PreviewTarget?

    private func showPreview(_ target: PreviewTarget) {
        pull.cancel()
        preview = target
    }

    private var atTop: Bool {
        if showsRows { return rowsAtTop }
        let position = shuffle == nil ? gridPosition : shufflePosition
        guard let scroll = position.grid?.enclosingScrollView else { return true }
        return scroll.contentView.bounds.minY <= 1 - scroll.contentInsets.top
    }

    private func refreshFromTop() {
        guard !load.loading, preview == nil, atTop else { return }
        refresh()
    }

    private func refresh() {
        pull.cancel()
        if showsRows && rowsAtTop { topRow = nil }
        load.refresh()
    }

    private func rowPull(_ phase: PullToRefresh.Phase, _ delta: CGFloat) {
        guard showsRows, !load.loading else { return }
        pull.receive(phase, dy: delta, atTop: rowsAtTop, refresh: refreshFromTop)
    }

    var body: some View {
        GeometryReader { geometry in
            browser(width: geometry.size.width)
                .copyFeedback(transfer)
                .sheet(item: $preview) { target in
                    ImagePreview(target: target, actions: shuffle == nil ? actions : shuffleActions)
                        .frame(width: max(240, geometry.size.width - 32),
                               height: max(160, geometry.size.height - 64))
                }
        }
        .frame(minWidth: 280, minHeight: 220)
        .onChange(of: folder) { resetOrdering() }
        .onChange(of: section) { resetOrdering() }
        .alert("画像の印を保存できませんでした", isPresented: Binding(
            get: { catalog.error != nil }, set: { if !$0 { catalog.error = nil } }
        )) { Button("OK") { catalog.error = nil } } message: { Text(catalog.error ?? "") }
        .onChange(of: showsRows) { pull.cancel(); resetOrdering() }
        .onChange(of: shuffle?.id) { pull.cancel() }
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

    private func closeSearch() {
        searchPresented = false
        searchText = ""
        matches = nil
    }

    private var title: String {
        if section != .folder { return section.rawValue }
        return library.supportsChats(in: folder) ? "生成画像" : folder?.lastPathComponent ?? "Imaglo"
    }

    private func selectMediaSource(_ next: MediaSource) {
        guard section.hasSourcePicker, source != next else { return }
        pull.cancel()
        resetOrdering()
        mediaSources[section] = next
        gridPosition = ScrollOffset()
        load = GalleryLoad()
    }

    private var sourceMenu: some View {
        let current = source ?? .combined
        let downloads = MediaSource.folder(library.downloadsRoot)
        let generated = MediaSource.folder(library.generatedRoot)
        let combined = "Downloads + 生成画像"
        let name = current == generated ? "生成画像" : current.folderURL?.lastPathComponent ?? combined
        return Menu {
            Picker("表示元", selection: Binding(get: { current }, set: selectMediaSource)) {
                Text(combined).tag(MediaSource.combined)
                Text("Downloads").tag(downloads)
                Text("生成画像").tag(generated)
                if let custom = current.folderURL, current != downloads && current != generated {
                    Text(custom.lastPathComponent).tag(current)
                }
            }.pickerStyle(.inline)
            Divider()
            Button("フォルダを選択…") {
                if let url = FolderPicker.choose(initial: current.folderURL ?? folder) {
                    selectMediaSource(.folder(url.standardizedFileURL))
                }
            }
        } label: {
            Text(name).lineLimit(1).truncationMode(.middle)
        }
        .help("表示元: " + (current.folderURL?.path ?? combined))
    }

    private func locationPicker(compact: Bool = false) -> some View {
        Picker("場所", selection: Binding<Location>(
            get: { section == .folder ? .folder(folder) : .album(section) },
            set: { value in
                switch value {
                case .folder(let url):
                    if let url { openFolder(url) } else { choose() }
                case .album(let album):
                    guard section != album else { return }
                    byChat = false
                    section = album
                    gridPosition = ScrollOffset()
                    load = GalleryLoad()
                }
            }
        )) {
            if folder == nil { Text("場所").tag(Location.folder(nil)) }
            Text("Downloads").tag(Location.folder(library.downloadsRoot))
            Text("生成画像").tag(Location.folder(library.generatedRoot))
            if let folder, library.grouping(in: folder) == nil {
                Text(folder.lastPathComponent).tag(Location.folder(folder))
            }
            ForEach(GallerySection.allCases.dropFirst(), id: \.self) { album in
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

    private var rowLabel: String { grouping == .day ? "日付別" : "チャット別" }

    private var rowPicker: some View {
        Picker("表示", selection: rowMode) {
            Text("一覧").tag(false)
            Text(rowLabel).tag(true)
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    @ViewBuilder private var locations: some View {
        let hasRows = grouping != nil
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
                    Toggle(rowLabel, systemImage: grouping == .day ? "calendar" : "rectangle.stack", isOn: rowMode)
                        .labelStyle(.iconOnly).toggleStyle(.button).help(rowLabel)
                }
            }.controlSize(.small)
        }
    }

    private var showsStart: Bool {
        section == .folder && (folder == nil || (load.initial && load.failure != nil))
    }

    private var folderStart: FolderStart {
        FolderStart(recent: recent, generatedRoot: library.generatedRoot, failure: load.failure,
                    retry: refresh, choose: choose, open: openFolder)
    }

    private func browser(width: CGFloat) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if shuffle != nil {
                    Button("元の並びに戻る", systemImage: "arrow.uturn.backward") { endShuffle() }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("元の並びに戻る")
                    Button("もう一度", systemImage: "shuffle", action: draw)
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("もう一度").disabled(candidates.count < 2)
                } else if searchPresented {
                    TextField("ファイル名を検索", text: $searchText)
                        .textFieldStyle(.roundedBorder).focused($searching)
                        .onAppear { searching = true }
                        .onExitCommand(perform: closeSearch)
                    Button("閉じる", systemImage: "xmark.circle.fill", action: closeSearch)
                        .labelStyle(.iconOnly).buttonStyle(.plain).help("検索を終了")
                } else {
                    locations
                }
                if !searchPresented { Spacer(minLength: 0) }
                ViewControls(size: $size, square: $square, showingRows: showsRows, compact: width < 560)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 12).padding(.top, 8)
            Group {
                if showsStart {
                    folderStart
                } else if load.initial && load.loading {
                    ProgressView()
                } else if load.initial, let error = load.failure {
                    ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
                } else {
                    ZStack {
                        if grouping != .day || !showsRows {
                            OrderedGrid(book: book, section: section, actions: actions,
                                        matches: matches, filtering: !searchText.isEmpty,
                                        scope: orderScope,
                                        files: sourceFiles, size: size, square: square, position: gridPosition, preview: showPreview,
                                        allowsPlayback: !showsRows && shuffle == nil && preview == nil, snapshot: load.displayed)
                                .opacity(showsRows || shuffle != nil ? 0 : 1)
                                .allowsHitTesting(!showsRows && shuffle == nil)
                                .accessibilityHidden(showsRows || shuffle != nil)
                        }
                        if let shuffle {
                            CollectionGrid(files: shuffle.files, size: size, square: square,
                                           position: shufflePosition, preview: showPreview, actions: shuffleActions,
                                           canReorder: false, allowsPlayback: preview == nil, snapshot: load.displayed, commit: { _ in })
                                .id(shuffle.id)
                                .task { shufflePosition.focus() }
                                .onChange(of: candidates, initial: true) { _, available in
                                    self.shuffle?.keepOnly(Set(available))
                                    if self.shuffle?.files.isEmpty == true { endShuffle() }
                                }
                        }
                        if grouping == .chat || showsRows {
                            rowList.opacity(showsRows ? 1 : 0).allowsHitTesting(showsRows).accessibilityHidden(!showsRows)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PullRegion(pull: pull, atTop: { !load.loading && atTop }, refresh: refreshFromTop))
                    .overlay(alignment: .top) { PullIndicator(pull: pull, load: load, retry: refresh) }
                    .id(orderScope)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(title)
        .toolbar {
            if section.hasSourcePicker { sourceMenu.disabled(shuffle != nil) }
            Button("フォルダを開く", systemImage: "folder", action: choose)
                .keyboardShortcut("o")
            if !showsStart && !recent.folders.isEmpty { folderStart.menu }
            Button("検索", systemImage: "magnifyingglass") {
                searchPresented = true
                searching = true
            }.keyboardShortcut("f").disabled(shuffle != nil || (section == .folder && folder == nil))
            Menu("並び順", systemImage: "arrow.up.arrow.down") {
                Picker("並び順", selection: $book.sort) {
                    ForEach(GallerySort.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }.pickerStyle(.inline)
                Divider()
                Button("シャッフル", systemImage: "shuffle", action: draw)
                    .disabled(showsRows || searchPresented || section == .hidden || candidates.count < 2)
            }.help("並び順: " + book.sort.rawValue).disabled(shuffle != nil || load.initial)
            Button("再読み込み", systemImage: "arrow.clockwise", action: refresh)
                .keyboardShortcut("r").disabled(load.loading || (section == .folder && folder == nil))
        }
        .task(id: query) { [query] in
            if !query.text.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            guard !Task.isCancelled else { return }
            let next = try? await query.matches()
            if !Task.isCancelled { matches = next }
        }
        .task(id: load.request) { [request = load.request, folder, section, source] in
            guard load.loading else { return }
            if section == .folder && folder == nil {
                load.finish(request)
                return
            }
            do {
                try await catalog.refresh()
                guard request == load.request, !Task.isCancelled else { return }
                guard let media = section.media, let source else {
                    load.finish(request)
                    return
                }
                let result = try await library.snapshot(from: source, media: media)
                guard request == load.request, !Task.isCancelled else { return }
                if load.initial, section == .folder, let folder { recent.record(folder) }
                files = result.files
                rows = result.rows
                rowPositions = Dictionary(uniqueKeysWithValues: result.rows.map {
                    ($0.id, rowPositions[$0.id] ?? ScrollOffset())
                })
                load.finish(request, modified: result.modified)
            } catch {
                if !Task.isCancelled { load.finish(request, error: error.localizedDescription) }
            }
        }
    }

    @ViewBuilder private var rowList: some View {
        let visibleRows = rows.filter { row in
            row.images.contains { catalog.marks.flags[$0]?.contains(.hidden) != true && matches?.contains($0) != false }
        }
        if visibleRows.isEmpty {
            ContentUnavailableView(section.emptyMessage(filtered: matches != nil), systemImage: "photo")
                .onAppear { rowsAtTop = true }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(visibleRows) { row in
                        VStack(alignment: .leading) {
                            rowTitle(row.id)
                            OrderedGrid(book: book, section: .folder, actions: actions,
                                        matches: matches, filtering: !searchText.isEmpty,
                                        scope: row.id.orderScope, files: row.images, size: size, square: square,
                                        horizontal: true, position: rowPositions[row.id] ?? ScrollOffset(),
                                        preview: showPreview, chatPull: rowPull, allowsPlayback: showsRows && preview == nil,
                                        snapshot: load.displayed)
                                .frame(height: CGFloat(size.rawValue) + 16)
                        }
                        .padding(.horizontal, 12)
                        .containerRelativeFrame(.horizontal, alignment: .leading)
                    }
                }.scrollTargetLayout().padding(.top, 4)
                .onGeometryChange(for: Bool.self) { geometry in
                    geometry.frame(in: .scrollView(axis: .vertical)).minY >= -1
                } action: { rowsAtTop = $0 }
            }.scrollPosition(id: $topRow, anchor: .top)
                .scrollBounceBehavior(.always, axes: .vertical)
        }
    }

    @ViewBuilder private func rowTitle(_ id: GalleryRowID) -> some View {
        switch id {
        case .chat(let url):
            ChatRowTitle(title: url == folder ? "直下の画像" : url.lastPathComponent)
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

    private func choose() {
        if let url = FolderPicker.choose() { openFolder(url) }
    }

    private func openFolder(_ url: URL) {
        shuffle = nil
        closeSearch()
        let target = library.supportsChats(in: url) ? library.generatedRoot : url
        if section != .folder || folder != target {
            byChat = false
            gridPosition = ScrollOffset()
            rowPositions = [:]
            topRow = nil
            load = GalleryLoad()
        } else {
            refresh()
        }
        section = .folder
        folder = target
    }
}

extension GalleryRowID {
    var orderScope: String {
        switch self {
        case .chat(let url): "chat:" + url.path
        case .day(let day): "downloads:day:" + (day.map { String(Int($0.timeIntervalSince1970)) } ?? "unknown")
        }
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
    let book: OrderBook
    let section: GallerySection
    let actions: ImageActions
    let matches: Set<URL>?
    let filtering: Bool
    let scope: String
    let files: [URL]
    let size: TileSize
    let square: Bool
    var horizontal = false
    let position: ScrollOffset
    let preview: (PreviewTarget) -> Void
    var chatPull: ((PullToRefresh.Phase, CGFloat) -> Void)?
    let allowsPlayback: Bool
    let snapshot: GalleryLoad.Snapshot?
    @Environment(\.undoManager) private var undoManager
    @State private var order: ImageOrder?
    @State private var named: [URL] = []

    private struct Load: Equatable {
        let urls: [URL]
        let byName: Bool
    }

    private func sorted(_ list: ImageOrder) -> [URL] {
        switch book.sort {
        case .manual: list.manual
        case .newest: list.newest
        case .name: named.isEmpty ? list.manual : named
        }
    }

    var body: some View {
        Group {
            if let order {
                let visible = sorted(order).filter {
                    section.includes(actions.marks.flags[$0] ?? []) && matches?.contains($0) != false
                }
                if visible.isEmpty {
                    ContentUnavailableView(section.emptyMessage(filtered: matches != nil),
                                           systemImage: section.symbol)
                } else {
                    CollectionGrid(files: visible, size: size, square: square,
                                   horizontal: horizontal, position: position, preview: preview,
                                   actions: actions, canReorder: !filtering && matches == nil,
                                   chatPull: chatPull, allowsPlayback: allowsPlayback, snapshot: snapshot) { next in
                        book.move(next, in: order, undo: undoManager)
                    }
                }
            } else {
                ProgressView()
            }
        }
        .task(id: Load(urls: files, byName: book.sort == .name)) {
            let names = book.sort == .name ? await GalleryQuery.byName(files) : []
            guard !Task.isCancelled else { return }
            let loaded = await book.load(files, scope: scope)
            if !Task.isCancelled {
                named = names
                order = loaded
            }
        }
    }
}
