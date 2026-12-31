import Foundation
import GalleryCore
import Observation

enum FolderView: String {
    case all = "一覧"
    case day = "日付別"
    case chat = "チャット別"
    case folders = "フォルダ別"
}

enum FolderSort: String, CaseIterable {
    case newest = "新着順"
    case name = "フォルダ名順"
    case count = "件数が多い順"

    func ordered(_ rows: [GalleryRow], marks: MarkSnapshot, matches: Set<URL>?) -> [GalleryRow] {
        let filtered = marks.hasHidden || matches != nil
        if self == .newest && !filtered { return rows }
        var entries: [(row: GalleryRow, count: Int, path: [String])] = []
        for row in rows {
            guard case .folder(let folder, _, _) = row.id else { continue }
            let count = filtered ? row.images.lazy.filter {
                marks.flags[$0]?.contains(.hidden) != true && matches?.contains($0) != false
            }.count : row.images.count
            guard count > 0 else { continue }
            entries.append((row, count, self == .newest ? [] : folder.pathComponents))
        }
        if self != .newest {
            entries.sort { lhs, rhs in
                if self == .count && lhs.count != rhs.count { return lhs.count > rhs.count }
                for (a, b) in zip(lhs.path, rhs.path) where a != b {
                    let order = a.localizedStandardCompare(b)
                    return order == .orderedSame ? a < b : order == .orderedAscending
                }
                return lhs.path.count < rhs.path.count
            }
        }
        return entries.map(\.row)
    }
}

@MainActor @Observable
final class RowViewport {
    var topRow: GalleryRowID?
    var atTop = true
}

/// One window owns its navigation, temporary browsing mode and visible snapshot.
@MainActor @Observable
final class GallerySession {
    private enum Mode {
        case browsing
        case searching(String)
        case shuffled(ShuffleSession)
    }

    let library: Library
    let catalog: GalleryCatalog
    let recent: RecentFolders
    let pull = PullToRefresh()
    private(set) var section: GallerySection = .folder
    private(set) var folder: URL?
    private var mediaSources: [GallerySection: MediaSource] = [:]
    private(set) var load = GalleryLoad() {
        didSet {
            guard oldValue.displayed?.id != load.displayed?.id else { return }
            folderCache = nil
            // Reconcile against the accepted snapshot, not a pending or cancelled scan.
            if !selectedFolderTags.isEmpty {
                selectedFolderTags = selectedFolderTags.filter { load.displayed?.rows.folderTags[$0] != nil }
            }
            updateRowMatches()
        }
    }
    private var mode: Mode = .browsing
    private(set) var matches: Set<URL>? {
        didSet { updateRowMatches() }
    }
    private(set) var selectedFolderTags: Set<String> = []
    private(set) var rowMatches: Set<URL>?

    private(set) var gridPosition = ScrollOffset()
    private(set) var shufflePosition = ScrollOffset()
    private(set) var rowPositions: [GalleryRowID: ScrollOffset] = [:]
    private(set) var dayViewport = RowViewport()
    private(set) var chatViewport = RowViewport()
    private(set) var folderViewport = RowViewport()
    private var folderViews: [String: FolderView] = [:]
    @ObservationIgnored private var folderCache: (sort: FolderSort, revision: Int, matches: Set<URL>?, rows: [GalleryRow])?
    var folderSort: FolderSort {
        didSet {
            guard folderSort != oldValue else { return }
            defaults?.set(folderSort.rawValue, forKey: "folderSort")
            folderViewport.topRow = visibleRows(for: .folders).first?.id
        }
    }
    static let folderDepths = 0...10
    private(set) var folderDepth: Int?
    private(set) var includeDeeperFolders: Bool
    private let defaults: UserDefaults?

    init(folder: URL?, library: Library, catalog: GalleryCatalog, recent: RecentFolders,
         defaults: UserDefaults? = nil) {
        self.folder = folder
        self.library = library
        self.catalog = catalog
        self.recent = recent
        self.defaults = defaults
        folderSort = defaults?.string(forKey: "folderSort").flatMap(FolderSort.init(rawValue:)) ?? .newest
        includeDeeperFolders = defaults?.object(forKey: "includeDeeperFolders") as? Bool ?? true
        if let depth = defaults?.object(forKey: "folderDepth") as? Int, Self.folderDepths.contains(depth) {
            folderDepth = depth
        }
        let saved = defaults?.string(forKey: "downloadsView").flatMap(FolderView.init(rawValue:))
        let legacy = (defaults?.object(forKey: "downloadsByDay") as? Bool).map { $0 ? FolderView.day : .all }
        folderViews[GallerySection.folder.orderScope(folder: library.downloadsRoot)] =
            saved == .chat ? legacy : (saved ?? legacy)
    }

    // The open folder remains the context when browsing a media tab or album.
    var showsGeneratedImages: Bool { library.isDownloads(folder) || library.supportsChats(in: folder) }
    var showsSourcePicker: Bool { section.hasSourcePicker && showsGeneratedImages }
    var albums: [GallerySection] {
        GallerySection.allCases.dropFirst().filter { folder != nil || $0.media == nil }
    }
    var source: MediaSource? {
        guard section.media != nil else { return nil }
        if showsSourcePicker { return mediaSources[section] ?? .combined }
        return folder.map(MediaSource.folder)
    }
    var orderScope: String { section.orderScope(folder: source?.folderURL) }
    var availableViews: [FolderView] {
        if section.hasSourcePicker, source != nil { return [.all, .folders] }
        guard section == .folder, let folder else { return [] }
        return library.supportsChats(in: folder) ? [.all, .day, .chat, .folders] : [.all, .day, .folders]
    }

    var folderView: FolderView {
        get {
            folderViews[orderScope] ?? (section == .folder && library.isDownloads(folder) ? .day : .all)
        }
        set {
            guard availableViews.contains(newValue), newValue != folderView else { return }
            let changesScan = newValue == .folders || folderView == .folders
            folderViews[orderScope] = newValue
            if section == .folder && library.isDownloads(folder) {
                defaults?.set(newValue.rawValue, forKey: "downloadsView")
            }
            if changesScan {
                // Folder rows use a different file set. Invalidate even an in-flight scan.
                pull.cancel()
                matches = nil
                load = GalleryLoad()
            }
        }
    }

    var availableFolderTags: [String] {
        guard let rows = load.displayed?.rows else { return [] }
        guard catalog.marks.hasHidden || matches != nil else { return rows.tagNames }
        return rows.tagNames.filter { name in
            selectedFolderTags.contains(name) || hasSelectableFiles(rows.folderTags[name])
        }
    }

    private func hasSelectableFiles(_ files: Set<URL>?) -> Bool {
        guard let files else { return false }
        let marks = catalog.marks
        let filter = matches
        return files.contains { marks.flags[$0]?.contains(.hidden) != true && filter?.contains($0) != false }
    }

    // Keep each folder's complete order. Only the visible items and prefetch targets are filtered.
    private func updateRowMatches() {
        guard !selectedFolderTags.isEmpty, let rows = load.displayed?.rows else {
            rowMatches = matches
            return
        }
        var filters = selectedFolderTags.compactMap { rows.folderTags[$0] }
        if let matches { filters.append(matches) }
        filters.sort { $0.count < $1.count }
        var result = filters.first ?? []
        for filter in filters.dropFirst() {
            if result.isEmpty { break }
            result.formIntersection(filter)
        }
        rowMatches = result
    }

    func toggleFolderTag(_ name: String) {
        guard folderView == .folders else { return }
        if selectedFolderTags.contains(name) {
            selectedFolderTags.remove(name)
        } else {
            guard hasSelectableFiles(load.displayed?.rows.folderTags[name]) else { return }
            selectedFolderTags.insert(name)
        }
        didChangeTags()
    }

    func clearFolderTags() {
        guard !selectedFolderTags.isEmpty else { return }
        selectedFolderTags.removeAll()
        didChangeTags()
    }

    private func didChangeTags() {
        pull.cancel()
        updateRowMatches()
        let rows = visibleRows(for: .folders)
        if let top = folderViewport.topRow, rows.contains(where: { $0.id == top }) { return }
        folderViewport.topRow = rows.first?.id
        folderViewport.atTop = true
    }

    func selectFolderDepth(_ depth: Int?) {
        guard folderView == .folders, folderDepth != depth,
              depth.map(Self.folderDepths.contains) ?? true else { return }
        folderDepth = depth
        defaults?.set(depth, forKey: "folderDepth")
        refreshFolderRows()
    }

    func setIncludeDeeperFolders(_ include: Bool) {
        guard folderView == .folders, includeDeeperFolders != include else { return }
        includeDeeperFolders = include
        defaults?.set(include, forKey: "includeDeeperFolders")
        if folderDepth != nil { refreshFolderRows() }
    }

    private func refreshFolderRows() {
        pull.cancel()
        if folderViewport.atTop { folderViewport.topRow = nil }
        load.refresh(replacingPending: true)
    }

    var showsStart: Bool { section == .folder && (folder == nil || (load.initial && load.failure != nil)) }
    var files: [URL] {
        section.media == nil ? section.members(catalog.marks) : load.displayed?.files ?? []
    }
    private var shuffleSource: [URL] { section.media == nil ? catalog.marks.newest : files }
    var candidates: [URL] { section.visibleFiles(shuffleSource, marks: catalog.marks) }
    var canShuffle: Bool {
        let section = self.section
        guard section != .hidden else { return false }
        let marks = catalog.marks
        let source = shuffleSource
        if section.media != nil && !marks.hasHidden { return source.count >= 2 }
        var count = 0
        for url in source where section.includes(marks.flags[url] ?? []) {
            count += 1
            if count == 2 { return true }
        }
        return false
    }

    func visibleRows(for view: FolderView) -> [GalleryRow] {
        guard let groups = load.displayed?.rows else { return [] }
        let marks = catalog.marks
        let filter = view == .folders ? rowMatches : matches
        let rows: [GalleryRow]
        switch view {
        case .all: return []
        case .day: rows = groups.days
        case .chat: rows = groups.chats
        case .folders:
            let sort = folderSort
            if let cache = folderCache, cache.sort == sort, cache.revision == marks.revision,
               cache.matches == filter { return cache.rows }
            let ordered = sort.ordered(groups.folders, marks: marks, matches: filter)
            folderCache = (sort, marks.revision, filter, ordered)
            return ordered
        }
        if !marks.hasHidden && filter == nil { return rows }
        return rows.filter { row in
            row.images.contains { marks.flags[$0]?.contains(.hidden) != true && filter?.contains($0) != false }
        }
    }

    func openFolder(_ url: URL) {
        mode = .browsing
        matches = nil
        let target = library.supportsChats(in: url) ? library.generatedRoot : url
        if section == .folder && folder == target {
            refresh()
            return
        }
        folder = target
        changeLocation(to: .folder)
    }

    func selectAlbum(_ album: GallerySection) {
        guard albums.contains(album), section != album else { return }
        changeLocation(to: album)
    }

    func selectMediaSource(_ next: MediaSource) {
        guard showsSourcePicker, source != next else { return }
        changeLocation(to: section, mediaSource: next)
    }

    private func changeLocation(to destination: GallerySection, mediaSource: MediaSource? = nil) {
        let carryFolders = destination.hasSourcePicker && folderView == .folders
        pull.cancel()
        if shuffle != nil { mode = .browsing }
        matches = nil
        section = destination
        if let mediaSource { mediaSources[section] = mediaSource }
        // Preserve a deliberate choice for this tab and source on subsequent visits.
        if carryFolders, folderViews[orderScope] == nil { folderViews[orderScope] = .folders }
        gridPosition = ScrollOffset()
        rowPositions = [:]
        dayViewport = RowViewport()
        chatViewport = RowViewport()
        folderViewport = RowViewport()
        load = GalleryLoad()
    }

    func refresh() {
        pull.cancel()
        if dayViewport.atTop { dayViewport.topRow = nil }
        if chatViewport.atTop { chatViewport.topRow = nil }
        if folderViewport.atTop { folderViewport.topRow = nil }
        load.refresh()
    }

    func didTrash(_ url: URL) {
        guard load.loading || files.contains(url) else { return }
        pull.cancel()
        // A scan started before the move must not put the item back.
        load.refresh(replacingPending: true)
    }

    func loadContent(for request: UUID) async {
        guard accepts(request) else { return }
        if section == .folder && folder == nil {
            load.finish(request)
            return
        }
        do {
            try await catalog.refresh()
            guard accepts(request) else { return }
            guard let media = section.media, let source else {
                load.finish(request)
                return
            }
            var result = try await library.snapshot(from: source, media: media, byFolder: folderView == .folders,
                                                    maxFolderDepth: folderDepth, includeDeeperFolders: includeDeeperFolders)
            guard accepts(request) else { return }
            // Resolve the first view before publishing an empty grid. A manual view wins even mid-scan.
            if load.initial, section == .folder, folderViews[orderScope] == nil, result.files.isEmpty {
                let grouped = try await library.snapshot(from: source, media: media, byFolder: true,
                                                         maxFolderDepth: folderDepth, includeDeeperFolders: includeDeeperFolders)
                guard accepts(request) else { return }
                if folderViews[orderScope] == nil, !grouped.files.isEmpty {
                    folderViews[orderScope] = .folders
                    result = grouped
                }
            }
            if load.initial, section == .folder, let folder { recent.record(folder) }
            let rows = result.rows.days + result.rows.chats + result.rows.folders
            rowPositions = Dictionary(uniqueKeysWithValues: rows.map {
                ($0.id, rowPositions[$0.id] ?? ScrollOffset())
            })
            for viewport in [dayViewport, chatViewport, folderViewport] {
                if let id = viewport.topRow, rowPositions[id] == nil {
                    viewport.topRow = nil
                    viewport.atTop = true
                }
            }
            load.finish(request, files: result.files, rows: result.rows, modified: result.modified)
        } catch {
            if accepts(request) { load.finish(request, error: error.localizedDescription) }
        }
    }

    private func accepts(_ request: UUID) -> Bool {
        !Task.isCancelled && load.accepts(request)
    }

    var searchPresented: Bool {
        if case .searching = mode { return true }
        return false
    }

    var searchText: String {
        get {
            if case .searching(let text) = mode { return text }
            return ""
        }
        set {
            guard searchPresented else { return }
            mode = .searching(newValue)
        }
    }

    var query: GalleryQuery { GalleryQuery(searchText, files: searchText.isEmpty ? [] : files) }

    func beginSearch() {
        guard case .browsing = mode else { return }
        mode = .searching("")
    }

    func closeSearch() {
        guard searchPresented else { return }
        mode = .browsing
        matches = nil
    }

    func search(_ request: GalleryQuery) async {
        if !request.text.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        guard !Task.isCancelled, request == query else { return }
        let result = try? await request.matches()
        guard !Task.isCancelled, request == query else { return }
        matches = result
    }

    var shuffle: ShuffleSession? {
        if case .shuffled(let draw) = mode { return draw }
        return nil
    }

    func draw() {
        let previous = shuffle?.files ?? gridPosition.displayedFiles
        guard !searchPresented, section != .hidden,
              let next = ShuffleSession(candidates, avoiding: previous) else { return }
        pull.cancel()
        shufflePosition = ScrollOffset()
        mode = .shuffled(next)
    }

    func keepShuffledFiles(_ available: [URL]) {
        guard var draw = shuffle else { return }
        draw.keepOnly(Set(available))
        if draw.files.isEmpty { endShuffle() }
        else { mode = .shuffled(draw) }
    }

    func endShuffle(showing url: URL? = nil) {
        guard shuffle != nil else { return }
        pull.cancel()
        mode = .browsing
        gridPosition.focus(url)
    }
}
