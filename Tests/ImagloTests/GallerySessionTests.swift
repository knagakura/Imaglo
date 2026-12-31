import GalleryCore
import SwiftUI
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

@Test @MainActor func trashRefreshSupersedesPendingScansAndUpdatesRows() async throws {
    try await withSession { session, _ in
        await session.loadContent(for: session.load.request)
        let file = try #require(session.files.first)
        let item = try await TrashItem.inspect(file)
        session.refresh()
        let previous = session.load.request
        try await item.move { try FileManager.default.moveItem(at: $0, to: $0.appendingPathExtension("moved")) }
        session.didTrash(file)
        #expect(session.load.request != previous)
        await session.loadContent(for: previous)
        #expect(session.load.loading)
        await session.loadContent(for: session.load.request)
        #expect(session.files.count == 2 && !session.files.contains(file))
        #expect(!session.visibleRows(for: .day).flatMap(\.images).contains(file))
    }
}

@Test @MainActor func downloadsFoldersRememberTheViewAndIsolateMediaRowsAndStaleScans() async throws {
    try await withSession { original, _ in
        let library = original.library
        let downloads = library.downloadsRoot
        let child = downloads.appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        for name in ["photo.jpg", "animated.gif", "movie.mp4"] {
            try Data().write(to: child.appendingPathComponent(name))
        }
        let suite = "ImagloTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "downloadsByDay")
        @MainActor func reopen() -> GallerySession {
            GallerySession(folder: downloads, library: library, catalog: original.catalog, recent: original.recent,
                           defaults: defaults)
        }
        let session = reopen()
        #expect(session.folderView == .all)
        let initial = session.load.request
        session.folderView = .folders
        #expect(reopen().folderView == .folders)
        let folders = session.load.request
        session.folderView = .day
        await session.loadContent(for: folders)
        await session.loadContent(for: initial)
        #expect(session.load.initial)
        await session.loadContent(for: session.load.request)
        #expect(session.files.count == 3 && session.visibleRows(for: .folders).isEmpty)

        session.folderView = .folders
        await session.loadContent(for: session.load.request)
        #expect(session.visibleRows(for: .folders).count == 2)
        let movie = try #require(session.files.first { $0.lastPathComponent == "movie.mp4" })
        #expect(movie.resolvingSymlinksInPath() == child.appendingPathComponent("movie.mp4").resolvingSymlinksInPath())
        let row = try #require(session.visibleRows(for: .folders).first { $0.images.contains(movie) })
        let names = session.visibleRows(for: .folders).compactMap { row -> String? in
            guard case .folder(let url, _, _) = row.id else { return nil }
            return GalleryRowHeader.folderName(url, in: row.id.root(in: library, source: session.source, fallback: downloads))
        }
        #expect(names.sorted() == ["Album", "Downloads 直下"])
        let position = try #require(session.rowPositions[row.id])
        session.refresh()
        await session.loadContent(for: session.load.request)
        #expect(session.rowPositions[row.id] === position)
        session.beginSearch()
        session.searchText = "movie"
        await session.search(session.query)
        #expect(session.visibleRows(for: .folders).map(\.id) == [row.id])
        session.closeSearch()

        var scopes = Set([row.id.orderScope(in: downloads, library: library)])
        for (tab, file) in [(GallerySection.gifs, "animated.gif"), (.videos, "movie.mp4")] {
            session.selectAlbum(tab)
            #expect(session.source == .combined && session.availableViews == [.all, .folders])
            #expect(session.folderView == .folders)
            session.selectMediaSource(.folder(downloads))
            #expect(session.folderView == .folders)
            await session.loadContent(for: session.load.request)
            let group = try #require(session.visibleRows(for: .folders).first)
            #expect(group.images.map(\.lastPathComponent) == [file])
            scopes.insert(group.id.orderScope(in: downloads, library: library))
            session.selectMediaSource(.folder(library.generatedRoot))
            #expect(session.availableViews == [.all, .folders] && session.folderView == .folders)
            session.folderView = .all
            session.selectMediaSource(.combined)
            #expect(session.folderView == .folders)
            session.selectMediaSource(.folder(library.generatedRoot))
            #expect(session.folderView == .all)
            session.selectMediaSource(.combined)
            #expect(session.folderView == .folders)
        }
        #expect(scopes.count == 3)
        session.openFolder(downloads)
        #expect(session.folderView == .folders && reopen().folderView == .folders)
    }
}

@Test @MainActor func depthChangesReplacePendingScansAndSurviveRelaunch() async throws {
    try await withSession { original, _ in
        let suite = "ImagloTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let downloads = original.library.downloadsRoot
        let nested = downloads.appendingPathComponent("a/b", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data().write(to: nested.appendingPathComponent("clip.gif"))
        @MainActor func reopen() -> GallerySession {
            GallerySession(folder: downloads, library: original.library, catalog: original.catalog,
                           recent: original.recent, defaults: defaults)
        }
        let session = reopen()
        session.folderView = .folders
        #expect(session.folderDepth == nil && session.includeDeeperFolders)
        await session.loadContent(for: session.load.request)
        #expect(session.files.count == 4)
        session.selectFolderDepth(0)
        let stale = session.load.request
        #expect(reopen().folderDepth == 0)
        session.selectFolderDepth(1)
        let latest = session.load.request
        session.selectFolderDepth(1)
        #expect(latest != stale && session.load.request == latest)
        await session.loadContent(for: stale)
        #expect(session.load.loading && session.files.count == 4)
        await session.loadContent(for: latest)
        #expect(session.files.count == 4 && reopen().folderDepth == 1)
        let grouped = try #require(session.visibleRows(for: .folders).first { $0.images.count == 1 })
        let parent = downloads.appendingPathComponent("a", isDirectory: true)
        #expect(grouped.id == .folder(parent, media: .images, includesDescendants: true))
        let scope = grouped.id.orderScope(in: downloads, library: session.library)
        #expect(scope != GalleryRowID.folder(parent, media: .images).orderScope(in: downloads, library: session.library))
        session.setIncludeDeeperFolders(false)
        let cutoff = session.load.request
        session.setIncludeDeeperFolders(true)
        let regroup = session.load.request
        session.setIncludeDeeperFolders(false)
        #expect(!reopen().includeDeeperFolders)
        await session.loadContent(for: cutoff)
        await session.loadContent(for: regroup)
        #expect(session.load.loading && session.files.count == 4)
        await session.loadContent(for: session.load.request)
        #expect(session.files.count == 3)
        session.selectAlbum(.gifs)
        session.folderView = .folders
        await session.loadContent(for: session.load.request)
        #expect(session.files.isEmpty)
        session.setIncludeDeeperFolders(true)
        await session.loadContent(for: session.load.request)
        #expect(session.files.map(\.lastPathComponent) == ["clip.gif"] && reopen().includeDeeperFolders)
        session.selectFolderDepth(0)
        await session.loadContent(for: session.load.request)
        let root = try #require(session.visibleRows(for: .folders).first)
        #expect(root.id == .folder(downloads, media: .gifs, includesDescendants: true))
        #expect(GalleryRowHeader.folderName(downloads, in: downloads, includesDescendants: true) ==
                downloads.lastPathComponent)
        session.selectFolderDepth(nil)
        await session.loadContent(for: session.load.request)
        #expect(session.files.count == 1 && reopen().folderDepth == nil)
    }
}

@Test @MainActor func folderRowsStartAtTheOpenFolderAndIgnorePreviousScans() async throws {
    try await withSession { session, _ in
        let root = session.library.downloadsRoot.deletingLastPathComponent().appendingPathComponent("Photos", isDirectory: true)
        let album = root.appendingPathComponent("Album", isDirectory: true)
        let nested = album.appendingPathComponent("Trip", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data().write(to: nested.appendingPathComponent("one.jpg"))

        session.openFolder(root)
        let initial = session.load.request
        await session.loadContent(for: initial)
        #expect(session.folderView == .folders && session.load.displayed?.id == initial)
        #expect(session.files.map(\.lastPathComponent) == ["one.jpg"])
        session.selectFolderDepth(1)
        let stale = session.load.request
        session.openFolder(album)
        #expect(session.folderView == .all)
        session.folderView = .folders
        await session.loadContent(for: session.load.request)
        await session.loadContent(for: stale)
        let child = try #require(session.visibleRows(for: .folders).first)
        #expect(child.id == .folder(nested, media: .images, includesDescendants: true))
        #expect(child.images.map(\.lastPathComponent) == ["one.jpg"])
        session.folderView = .day

        session.openFolder(root)
        #expect(session.folderView == .folders && session.folderDepth == 1)
        await session.loadContent(for: session.load.request)
        let parent = try #require(session.visibleRows(for: .folders).first)
        #expect(parent.id == .folder(album, media: .images, includesDescendants: true))
        #expect(parent.images == child.images)
        session.openFolder(album)
        #expect(session.folderView == .day)
    }
}

@Test @MainActor func automaticFolderRowsRespectDirectFilesAndExplicitViews() async throws {
    try await withSession { original, _ in
        let root = original.library.downloadsRoot.deletingLastPathComponent().appendingPathComponent("Collection", isDirectory: true)
        let child = root.appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let suite = "ImagloTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        @MainActor func start() async -> GallerySession {
            let session = GallerySession(folder: root, library: original.library, catalog: original.catalog,
                                         recent: original.recent, defaults: defaults)
            await session.loadContent(for: session.load.request)
            return session
        }
        let empty = await start()
        #expect(empty.folderView == .all && empty.files.isEmpty)
        try Data().write(to: child.appendingPathComponent("nested.jpg"))
        let session = await start()
        #expect(session.folderView == .folders && session.visibleRows(for: .folders).count == 1)
        #expect(defaults.object(forKey: "downloadsView") == nil)
        session.folderView = .all
        await session.loadContent(for: session.load.request)
        #expect(session.folderView == .all && session.files.isEmpty)
        session.openFolder(child)
        session.openFolder(root)
        await session.loadContent(for: session.load.request)
        #expect(session.folderView == .all && session.files.isEmpty)

        defaults.set(0, forKey: "folderDepth")
        defaults.set(false, forKey: "includeDeeperFolders")
        let limited = await start()
        #expect(limited.files.isEmpty && !limited.includeDeeperFolders)
        defaults.set(true, forKey: "includeDeeperFolders")
        try Data().write(to: root.appendingPathComponent("direct.png"))
        let direct = await start()
        #expect(direct.folderView == .all && direct.files.map(\.lastPathComponent) == ["direct.png"])
    }
}

@Test @MainActor func folderTagsIntersectWithinRowsAndRespectSearchAndVisibility() async throws {
    try await withSession { session, store in
        let folder = session.library.downloadsRoot
        for name in ["A/Photos/first.png", "B/Photos/second.png", "Hidden/private.png"] {
            let file = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }
        session.folderView = .folders
        await session.loadContent(for: session.load.request)
        let request = session.load.request
        let hidden = try #require(session.files.first { $0.lastPathComponent == "private.png" })
        _ = try await store.toggle(.hidden, for: [hidden])
        try await session.catalog.refresh()
        session.folderSort = .name
        let tags = session.availableFolderTags
        #expect(tags == ["A", "B", "Photos"])
        session.toggleFolderTag("Hidden")
        #expect(session.selectedFolderTags.isEmpty)
        session.toggleFolderTag("Photos")
        let both = session.visibleRows(for: .folders)
        #expect(both.map { $0.images.map(\.lastPathComponent) } == [["first.png"], ["second.png"]])
        session.pull.receive(.began, dy: 80, atTop: true, refresh: {})
        session.toggleFolderTag("A")
        #expect(!session.pull.armed && session.rowMatches?.map(\.lastPathComponent) == ["first.png"])
        session.toggleFolderTag("B")
        #expect(session.visibleRows(for: .folders).isEmpty && session.rowMatches == [])
        session.toggleFolderTag("B")
        #expect(session.visibleRows(for: .folders).map(\.id) == [both[0].id])
        session.beginSearch()
        session.searchText = "second"
        await session.search(session.query)
        #expect(session.selectedFolderTags == ["A", "Photos"] && session.visibleRows(for: .folders).isEmpty)
        #expect(session.availableFolderTags == ["A", "B", "Photos"])
        session.toggleFolderTag("A")
        #expect(session.selectedFolderTags == ["Photos"] && session.rowMatches?.map(\.lastPathComponent) == ["second.png"])
        session.toggleFolderTag("B")
        session.clearFolderTags()
        #expect(session.rowMatches == session.matches && session.visibleRows(for: .folders).count == 1)
        session.closeSearch()
        session.clearFolderTags()
        #expect(session.selectedFolderTags.isEmpty && session.rowMatches == nil && session.load.request == request)
        #expect(session.availableFolderTags == tags)
        session.toggleFolderTag("Photos")
        session.toggleFolderTag("A")
        session.refresh()
        let old = session.load.request
        session.toggleFolderTag("A")
        session.toggleFolderTag("B")
        await session.loadContent(for: old)
        #expect(session.selectedFolderTags == ["B", "Photos"] && session.rowMatches?.count == 1)
        try FileManager.default.moveItem(at: folder.appendingPathComponent("B"), to: folder.appendingPathComponent("C"))
        session.refresh()
        await session.loadContent(for: session.load.request)
        #expect(session.selectedFolderTags == ["Photos"] && session.visibleRows(for: .folders).count == 2)
        session.refresh()
        session.clearFolderTags()
        await session.loadContent(for: session.load.request)
        #expect(session.selectedFolderTags.isEmpty && session.rowMatches == nil)
    }
}

@Test @MainActor func folderTagsFollowAcceptedSnapshotsAndNeverCrossSources() async throws {
    try await withSession { session, _ in
        let library = session.library
        let downloads = library.downloadsRoot
        for root in [downloads, library.generatedRoot] {
            let album = root.appendingPathComponent("Album", isDirectory: true)
            try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
            for name in ["photo.gif", "video.mov"] { try Data().write(to: album.appendingPathComponent(name)) }
        }
        session.folderView = .folders
        var scopes = Set<String>()
        for tab in [GallerySection.gifs, .videos] {
            session.selectAlbum(tab)
            await session.loadContent(for: session.load.request)
            #expect(session.availableFolderTags == ["Album"])
            session.toggleFolderTag("Album")
            let combined = session.visibleRows(for: .folders)
            let name = tab == .gifs ? "photo.gif" : "video.mov"
            #expect(combined.count == 2 && combined.flatMap(\.images).map(\.lastPathComponent) == [name, name])
            scopes.formUnion(combined.map { $0.id.orderScope(in: downloads, library: library) })
            session.selectMediaSource(.folder(downloads))
            #expect(session.selectedFolderTags.isEmpty)
            await session.loadContent(for: session.load.request)
            session.toggleFolderTag("Album")
            let single = try #require(session.visibleRows(for: .folders).first)
            #expect(single.images.map(\.lastPathComponent) == [name])
            #expect(scopes.contains(single.id.orderScope(in: downloads, library: library)))
        }
        #expect(scopes.count == 4)
        session.openFolder(downloads)
        #expect(session.selectedFolderTags.isEmpty)
        await session.loadContent(for: session.load.request)
        session.toggleFolderTag("Album")
        let album = try #require(session.visibleRows(for: .folders).first)
        let position = try #require(session.rowPositions[album.id])
        try Data().write(to: downloads.appendingPathComponent("Album/new.jpg"))
        session.refresh()
        await session.loadContent(for: session.load.request)
        #expect(session.rowMatches?.count == 3 && session.rowPositions[album.id] === position)
        session.selectFolderDepth(0)
        let obsolete = session.load.request
        session.selectFolderDepth(1)
        await session.loadContent(for: obsolete)
        #expect(session.selectedFolderTags == ["Album"])
        await session.loadContent(for: session.load.request)
        #expect(session.selectedFolderTags == ["Album"] && session.rowMatches?.count == 3)
        session.selectFolderDepth(0)
        await session.loadContent(for: session.load.request)
        #expect(session.rowMatches?.count == 3 && session.visibleRows(for: .folders).count == 1)
        session.setIncludeDeeperFolders(false)
        await session.loadContent(for: session.load.request)
        #expect(session.selectedFolderTags.isEmpty)
        session.toggleFolderTag("Album")
        #expect(session.selectedFolderTags.isEmpty)
        session.setIncludeDeeperFolders(true)
        await session.loadContent(for: session.load.request)
        session.toggleFolderTag("Album")
        #expect(session.rowMatches?.count == 3)
        session.folderView = .all
        #expect(session.selectedFolderTags.isEmpty && session.rowMatches == nil)
    }
}

@Test @MainActor func folderOrderComparesPathsOneComponentAtATime() async throws {
    try await withSession { session, _ in
        let root = session.library.downloadsRoot.appendingPathComponent("Root", isDirectory: true)
        let paths = ["Album2", "Album2/Scene2", "Album2/Scene2/Z", "Album2/Scene10",
                     "Album10/Scene1", "Album10/Scene2"]
        let expected = [root] + paths.map { root.appendingPathComponent($0, isDirectory: true) }
        for folder in expected.reversed() {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent("photo.jpg"))
        }
        let snapshot = try await session.library.snapshot(from: .folder(root), media: .images, byFolder: true)
        let rows = snapshot.rows.folders
        for sort in [FolderSort.name, .count] {
            for input in [rows, Array(rows.reversed())] {
                let ordered = sort.ordered(input, marks: .empty, matches: nil)
                #expect(ordered.map(\.id) == expected.map { GalleryRowID.folder($0, media: .images) })
            }
        }
    }
}

@Test @MainActor func folderSortMenuOrdersVisibleRowsWithoutReorderingFiles() async throws {
    _ = NSApplication.shared
    try await withSession { original, store in
        let library = original.library
        let root = library.downloadsRoot.deletingLastPathComponent().appendingPathComponent("Albums", isDirectory: true)
        let suite = "ImagloTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fm = FileManager.default
        for (index, count) in [(10, 3), (2, 1), (3, 2)] {
            let folder = root.appendingPathComponent("Album\(index)", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for n in 0..<count {
                let file = folder.appendingPathComponent(n == 0 ? "keep.gif" : "\(n).gif")
                try Data().write(to: file)
                let stamp = 1_700_000_000 + (index == 10 ? 0 : index)
                try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: Double(stamp))], ofItemAtPath: file.path)
            }
        }
        @MainActor func start() -> GallerySession {
            GallerySession(folder: root, library: library, catalog: original.catalog,
                           recent: original.recent, defaults: defaults)
        }
        let session = start()
        let book = OrderBook(store: OrderStore(directory: root))
        @MainActor func names() -> [String] {
            session.visibleRows(for: .folders).compactMap {
                guard case .folder(let url, _, _) = $0.id else { return nil }
                return url.lastPathComponent
            }
        }
        @MainActor func choose(_ sort: FolderSort) throws {
            if #available(macOS 14.4, *) {
                let menu = NSHostingMenu(rootView: SortOptions(session: session, book: book))
                menu.update()
                let index = menu.indexOfItem(withTitle: sort.rawValue)
                try #require(index >= 0)
                menu.performActionForItem(at: index)
            } else {
                session.folderSort = sort
            }
            #expect(session.folderSort == sort)
        }
        await session.loadContent(for: session.load.request)
        let snapshot = session.load.displayed?.id
        let newest = ["Album3", "Album2", "Album10"]
        let byName = ["Album2", "Album3", "Album10"]
        let byCount = ["Album10", "Album3", "Album2"]
        #expect(names() == newest)
        let before = session.visibleRows(for: .folders)
        book.sort = .name
        try choose(.name)
        #expect(names() == byName)
        try choose(.count)
        #expect(names() == byCount && start().folderSort == .count)
        #expect(session.load.displayed?.id == snapshot && book.sort == .name)
        for row in session.visibleRows(for: .folders) {
            #expect(row.images == before.first { $0.id == row.id }?.images)
        }
        session.beginSearch()
        session.searchText = "keep"
        await session.search(session.query)
        #expect(names() == byName)
        session.closeSearch()
        #expect(names() == byCount)
        let largest = try #require(before.first { $0.images.count == 3 })
        _ = try await store.toggle(.hidden, for: largest.images.filter { $0.lastPathComponent != "keep.gif" })
        try await session.catalog.refresh()
        #expect(names() == ["Album3", "Album2", "Album10"])
        try choose(.newest)
        #expect(names() == newest)
        try choose(.count)
        for name in ["new1.gif", "new2.gif"] {
            try Data().write(to: root.appendingPathComponent("Album2/\(name)"))
        }
        session.refresh()
        await session.loadContent(for: session.load.request)
        #expect(names() == byName)
        session.selectAlbum(.gifs)
        await session.loadContent(for: session.load.request)
        #expect(names() == byName)
        session.openFolder(root)
        session.folderView = .all
        if #available(macOS 14.4, *) {
            let menu = NSHostingMenu(rootView: SortOptions(session: session, book: book))
            menu.update()
            #expect(menu.item(withTitle: "名前順") != nil && menu.item(withTitle: "フォルダ名順") == nil)
        }
    }
}

@Test @MainActor func mediaFolderDepthFollowsEachSourceAndIgnoresStaleResults() async throws {
    try await withSession { session, _ in
        let library = session.library
        let custom = library.downloadsRoot.deletingLastPathComponent().appendingPathComponent("Other", isDirectory: true)
        for folder in [library.downloadsRoot, library.generatedRoot, custom] {
            let nested = folder.appendingPathComponent("Album/Sub", isDirectory: true)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            for ext in ["gif", "mov", "jpg"] {
                for path in ["root", "Album/one", "Album/Sub/two"] {
                    try Data().write(to: folder.appendingPathComponent("\(path).\(ext)"))
                }
            }
        }

        session.folderView = .folders
        session.selectFolderDepth(1)
        for (tab, ext) in [(GallerySection.videos, "mov"), (.gifs, "gif")] {
            session.selectAlbum(tab)
            #expect(session.source == .combined && session.folderView == .folders)
            await session.loadContent(for: session.load.request)
            #expect(session.files.count == 6 && session.files.allSatisfy { $0.pathExtension == ext })
            #expect(session.visibleRows(for: .folders).map(\.images.count).sorted() == [1, 1, 2, 2])
            for root in [library.generatedRoot, custom, library.downloadsRoot] {
                session.selectMediaSource(.folder(root))
                #expect(session.availableViews == [.all, .folders] && session.folderView == .folders)
                await session.loadContent(for: session.load.request)
                let rows = session.visibleRows(for: .folders)
                #expect(rows.count == 2 && session.files.count == 3)
                let album = try #require(rows.first { $0.images.count == 2 })
                let base = album.id.root(in: library, source: session.source, fallback: library.downloadsRoot)
                guard case .folder(let directory, _, true) = album.id else {
                    Issue.record("Expected a grouped folder")
                    continue
                }
                #expect(base == root && GalleryRowHeader.folderName(directory, in: base) == "Album")
                #expect(Set(album.images.map(\.lastPathComponent)) == ["one.\(ext)", "two.\(ext)"])
                session.setIncludeDeeperFolders(false)
                await session.loadContent(for: session.load.request)
                #expect(Set(session.files.map(\.lastPathComponent)) == ["root.\(ext)", "one.\(ext)"])
                session.setIncludeDeeperFolders(true)
            }
            let stale = session.load.request
            session.selectMediaSource(.folder(custom))
            session.folderView = .all
            await session.loadContent(for: session.load.request)
            await session.loadContent(for: stale)
            #expect(session.files.map(\.lastPathComponent) == ["root.\(ext)"])
            session.selectMediaSource(.combined)
            #expect(session.folderView == .folders)
        }
        session.openFolder(custom)
        session.selectAlbum(.videos)
        #expect(session.folderView == .all && !session.showsSourcePicker)
        session.folderView = .folders
        await session.loadContent(for: session.load.request)
        #expect(session.visibleRows(for: .folders).map(\.images.count).sorted() == [1, 2])
        #expect(session.files.allSatisfy { $0.pathExtension == "mov" })
        session.selectAlbum(.gifs)
        #expect(session.folderView == .all)
    }
}

@Test @MainActor func onlyTheTwoLibraryRootsOfferCombinedMediaAndGeneratedImages() async throws {
    try await withSession { original, _ in
        let library = original.library
        let start = GallerySession(folder: nil, library: library, catalog: original.catalog, recent: original.recent)
        #expect(!start.showsGeneratedImages && !start.showsSourcePicker)
        #expect(!start.albums.contains(.gifs) && !start.albums.contains(.videos))
        for root in [library.downloadsRoot, library.generatedRoot] {
            let session = GallerySession(folder: root, library: library, catalog: original.catalog, recent: original.recent)
            #expect(session.showsGeneratedImages && session.source == .folder(root))
            session.selectAlbum(.videos)
            #expect(session.showsGeneratedImages && session.showsSourcePicker)
            #expect(session.source == .combined && session.orderScope == "videos:combined")
            session.selectMediaSource(.folder(library.generatedRoot))
            #expect(session.orderScope == "videos:" + library.generatedRoot.path)
            session.selectAlbum(.gifs)
            #expect(session.source == .combined)
            session.selectAlbum(.favorites)
            #expect(session.source == nil && !session.showsSourcePicker)
        }
    }
}

@Test @MainActor func ordinaryMediaFollowsTheOpenFolderWithoutChangingLibraryPreferences() async throws {
    try await withSession { session, _ in
        let library = session.library
        let first = library.downloadsRoot.appendingPathComponent("Pictures", isDirectory: true)
        let second = first.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        for root in [first, second, library.downloadsRoot, library.generatedRoot] {
            for name in ["sample.gif", "clip.mov", "photo.png"] {
                try Data().write(to: root.appendingPathComponent(name))
            }
        }
        session.selectAlbum(.gifs)
        session.selectMediaSource(.folder(library.generatedRoot))
        let stale = session.load.request
        for folder in [first, second] {
            session.openFolder(folder)
            #expect(!session.showsGeneratedImages && session.source == .folder(folder))
            #expect(session.availableViews == [.all, .day, .folders])
            session.folderView = .chat
            #expect(session.folderView == .all)
            for (tab, name) in [(GallerySection.gifs, "sample.gif"), (.videos, "clip.mov")] {
                session.selectAlbum(tab)
                #expect(session.availableViews == [.all, .folders] && session.folderView == .all)
                let request = session.load.request
                session.selectMediaSource(.combined)
                #expect(!session.showsSourcePicker && !session.showsGeneratedImages)
                #expect(session.load.request == request && session.source == .folder(folder))
                #expect(session.orderScope == tab.orderScope(folder: folder))
                await session.loadContent(for: request)
                await session.loadContent(for: stale)
                let expected = folder.appendingPathComponent(name).resolvingSymlinksInPath()
                #expect(session.files.map { $0.resolvingSymlinksInPath() } == [expected])
            }
        }
        session.openFolder(library.downloadsRoot)
        session.selectAlbum(.gifs)
        #expect(session.showsSourcePicker && session.source == .folder(library.generatedRoot))
        session.selectAlbum(.videos)
        #expect(session.source == .combined)
    }
}

@Test @MainActor func locationTabsReplaceDownloadsWhenStartingInAnOrdinaryFolder() async throws {
    _ = NSApplication.shared
    try await withSession { original, _ in
        let root = original.library.downloadsRoot.appendingPathComponent("Pictures", isDirectory: true)
        let session = GallerySession(folder: root, library: original.library, catalog: original.catalog, recent: original.recent)
        let frame = NSRect(x: 0, y: 0, width: 1280, height: 64)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        defer { window.contentView = nil }
        let host = NSHostingView(rootView: GalleryLocations(session: session, rowMode: .constant(.all), choose: {}))
        window.contentView = host
        @MainActor func labels(_ view: NSView) -> [String] {
            if let picker = view as? NSSegmentedControl {
                return (0..<picker.segmentCount).compactMap { picker.label(forSegment: $0) }
            }
            return view.subviews.flatMap { labels($0) }
        }
        @MainActor func check(_ prefix: [String], media: Bool = false) async throws {
            func matches() -> Bool {
                let titles = labels(host)
                return titles.starts(with: prefix) && (!media || titles.suffix(2) == ["一覧", "フォルダ別"])
            }
            let deadline = ContinuousClock.now + .seconds(2)
            while ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                if matches() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(matches())
        }
        try await check(["Pictures", "GIF", "動画"])
        for tab in [GallerySection.gifs, .videos] {
            session.selectAlbum(tab)
            try await check(["Pictures", "GIF", "動画"], media: true)
        }
        session.openFolder(original.library.downloadsRoot)
        try await check(["Downloads", "生成画像", "GIF", "動画"])
        #expect(!window.isVisible)
    }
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
        session.folderView = .chat
        session.chatViewport.atTop = false
        session.chatViewport.topRow = .chat(generated)
        let previous = session.gridPosition
        session.selectAlbum(.videos)
        #expect(session.folderView == .all && session.chatViewport.atTop && session.chatViewport.topRow == nil)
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

@Test @MainActor func changingRowViewsReusesTheSnapshotAndKeepsSeparatePositions() async throws {
    try await withSession { session, _ in
        let generated = session.library.generatedRoot
        let chat = generated.appendingPathComponent("A", isDirectory: true)
        try FileManager.default.createDirectory(at: chat, withIntermediateDirectories: false)
        try Data().write(to: chat.appendingPathComponent("one.png"))
        session.openFolder(generated)
        let request = session.load.request
        await session.loadContent(for: request)

        session.folderView = .day
        let day = try #require(session.visibleRows(for: .day).first?.id)
        let dayPosition = try #require(session.rowPositions[day])
        session.dayViewport.topRow = day
        session.dayViewport.atTop = false
        session.folderView = .chat
        let group = try #require(session.visibleRows(for: .chat).first?.id)
        let chatPosition = try #require(session.rowPositions[group])
        #expect(dayPosition !== chatPosition)
        #expect(session.chatViewport.topRow == nil && session.chatViewport.atTop)
        session.folderView = .day
        #expect(session.dayViewport.topRow == day && session.load.request == request)

        session.refresh()
        await session.loadContent(for: session.load.request)
        #expect(session.rowPositions[day] === dayPosition)
        #expect(session.rowPositions[group] === chatPosition)
        session.openFolder(chat)
        #expect(session.folderView == .all && session.availableViews == [.all, .day, .folders])
        session.openFolder(generated)
        #expect(session.folderView == .day)
    }
}

@Test @MainActor func refreshingRetainsTheViewportAndCommitsFilesAndRowsTogether() async throws {
    try await withSession { session, _ in
        await session.loadContent(for: session.load.request)
        let first = try #require(session.visibleRows(for: .day).first)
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
        #expect(session.visibleRows(for: .day).flatMap(\.images).contains(added))
        #expect(session.rowPositions[first.id] === position)
        session.selectAlbum(.favorites)
        #expect(session.visibleRows(for: .day).isEmpty && session.rowPositions.isEmpty)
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
