import GalleryCore
import Foundation
import Testing
@testable import Imaglo

@MainActor
private func withSession(_ test: (GallerySession, MarkStore) async throws -> Void) async throws {
    let suite = "ImagloTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let library = Library(generatedRoot: root.appendingPathComponent("Generated", isDirectory: true),
                          downloadsRoot: root.appendingPathComponent("Downloads", isDirectory: true))
    try FileManager.default.createDirectory(at: library.downloadsRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: library.generatedRoot, withIntermediateDirectories: false)
    for name in ["one.png", "two.png", "three.png"] {
        try Data().write(to: library.downloadsRoot.appendingPathComponent(name))
    }
    let store = MarkStore(directory: root)
    let session = GallerySession(folder: library.downloadsRoot, library: library,
                                 catalog: GalleryCatalog(store: store),
                                 recent: RecentFolders(defaults: defaults))
    try await test(session, store)
}

@Test @MainActor func changingLocationDropsStaleRequestsAndKeepsIndependentMediaSources() async throws {
    try await withSession { session, _ in
        let downloads = session.library.downloadsRoot
        let generated = session.library.generatedRoot
        let stale = session.load.request
        session.openFolder(generated)
        #expect(!session.canShuffle)
        await session.loadContent(for: stale)
        #expect(session.load.initial && session.recent.folders.isEmpty)
        await session.loadContent(for: session.load.request)
        #expect(session.recent.folders == [generated])
        session.byChat = true
        session.rowsAtTop = false
        session.topRow = .chat(generated)
        let previous = session.gridPosition
        session.selectAlbum(.videos)
        #expect(!session.byChat && session.rowsAtTop && session.topRow == nil)
        #expect(session.gridPosition !== previous && session.load.initial)
        #expect(session.source == .combined)
        session.selectMediaSource(.folder(downloads))
        let request = session.load.request
        session.selectMediaSource(.folder(downloads))
        #expect(session.load.request == request)
        session.selectAlbum(.gifs)
        #expect(session.source == .combined)
        session.selectMediaSource(.folder(generated))
        session.selectAlbum(.videos)
        #expect(session.source == .folder(downloads))
        await session.loadContent(for: session.load.request)
        #expect(session.recent.folders == [generated])
        session.openFolder(downloads)
        await session.loadContent(for: session.load.request)
        #expect(session.recent.folders == [downloads, generated])
        #expect(session.files.count == 3)
        #expect(session.canShuffle)
    }
}

@Test @MainActor func refreshingRetainsTheViewportAndCommitsFilesAndRowsTogether() async throws {
    try await withSession { session, _ in
        await session.loadContent(for: session.load.request)
        let first = try #require(session.visibleRows.first)
        let position = try #require(session.rowPositions[first.id])
        let before = session.load.displayed?.id
        let folder = try #require(session.files.first).deletingLastPathComponent()
        let added = folder.appendingPathComponent("new.png")
        try Data().write(to: added)
        session.refresh()
        let request = session.load.request
        session.refresh()
        #expect(session.load.request == request && session.load.displayed?.id == before)
        #expect(!session.files.contains(added))
        await session.loadContent(for: request)
        #expect(session.files.contains(added))
        #expect(session.visibleRows.flatMap(\.images).contains(added))
        #expect(session.rowPositions[first.id] === position)
        session.selectAlbum(.favorites)
        #expect(session.visibleRows.isEmpty && session.rowPositions.isEmpty)
    }
}

@Test @MainActor func searchesAndShufflesNeverOverlapOrRestoreAnOldFilter() async throws {
    try await withSession { session, _ in
        await session.loadContent(for: session.load.request)
        session.beginSearch()
        session.searchText = "one"
        let old = session.query
        session.draw()
        #expect(session.shuffle == nil)
        await session.search(old)
        #expect(session.matches?.map(\.lastPathComponent) == ["one.png"])
        let visible = session.section.visibleFiles(session.files, marks: session.catalog.marks, matching: session.matches)
        #expect(visible.map(\.lastPathComponent) == ["one.png"])
        session.closeSearch()
        session.draw()
        let draw = try #require(session.shuffle)
        session.beginSearch()
        await session.search(old)
        #expect(session.matches == nil && !session.searchPresented)
        #expect(session.shuffle?.id == draw.id)
        session.keepShuffledFiles(Array(draw.files.dropFirst()))
        #expect(session.shuffle?.files == Array(draw.files.dropFirst()))
        session.openFolder(session.library.generatedRoot)
        #expect(session.shuffle == nil && session.files.isEmpty)
        #expect(!session.searchPresented && session.matches == nil)
    }
}

@Test @MainActor func shuffleEligibilityCountsOnlyVisibleAlbumMembers() async throws {
    try await withSession { session, store in
        let files = try await session.library.images(in: session.library.downloadsRoot)
        _ = try await store.toggle(.favorite, for: files)
        _ = try await store.toggle(.uploaded, for: [files[0], files[1]])
        _ = try await store.toggle(.hidden, for: [files[0]])
        await session.loadContent(for: session.load.request)
        #expect(session.canShuffle)
        #expect(Set(session.candidates) == Set(files.dropFirst()))
        session.selectAlbum(.favorites)
        #expect(session.canShuffle)
        #expect(Set(session.candidates) == Set(files.dropFirst()))
        session.selectAlbum(.uploaded)
        #expect(!session.canShuffle)
        #expect(session.candidates == [files[1]])
        session.selectAlbum(.hidden)
        #expect(!session.canShuffle)
        #expect(session.candidates == [files[0]])
    }
}
