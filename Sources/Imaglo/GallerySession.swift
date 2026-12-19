import Foundation
import GalleryCore
import Observation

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
    private(set) var load = GalleryLoad()
    private var mode: Mode = .browsing
    private(set) var matches: Set<URL>?

    private(set) var gridPosition = ScrollOffset()
    private(set) var shufflePosition = ScrollOffset()
    private(set) var rowPositions: [GalleryRowID: ScrollOffset] = [:]
    var topRow: GalleryRowID?
    var rowsAtTop = true
    var byChat = false

    init(folder: URL?, library: Library, catalog: GalleryCatalog, recent: RecentFolders) {
        self.folder = folder
        self.library = library
        self.catalog = catalog
        self.recent = recent
    }

    // The open folder remains the context when browsing a media tab or album.
    var showsGeneratedImages: Bool { library.grouping(in: folder) != nil }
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
    var grouping: RowGrouping? { section == .folder ? library.grouping(in: folder) : nil }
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

    var visibleRows: [GalleryRow] {
        let rows = load.displayed?.rows ?? []
        let marks = catalog.marks
        let filter = matches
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
        mediaSources[section] = next
        changeLocation(to: section)
    }

    private func changeLocation(to destination: GallerySection) {
        pull.cancel()
        if shuffle != nil { mode = .browsing }
        matches = nil
        section = destination
        byChat = false
        gridPosition = ScrollOffset()
        rowPositions = [:]
        topRow = nil
        rowsAtTop = true
        load = GalleryLoad()
    }

    func refresh() {
        pull.cancel()
        if rowsAtTop { topRow = nil }
        load.refresh()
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
            let result = try await library.snapshot(from: source, media: media)
            guard accepts(request) else { return }
            if load.initial, section == .folder, let folder { recent.record(folder) }
            rowPositions = Dictionary(uniqueKeysWithValues: result.rows.map {
                ($0.id, rowPositions[$0.id] ?? ScrollOffset())
            })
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
