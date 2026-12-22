import GalleryCore
import SwiftUI
import Testing
@testable import Imaglo

private func withImages(_ test: @MainActor (URL, Library, GalleryLoad.Snapshot) async throws -> Void) async throws {
    let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: folder) }
    let image = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let data = NSMutableData()
    let out = try #require(CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, 1, nil))
    CGImageDestinationAddImage(out, image, nil)
    try #require(CGImageDestinationFinalize(out))
    for index in 0..<36 {
        let url = folder.appendingPathComponent("\(index).gif", isDirectory: false)
        try data.write(to: url, options: [])
        let date = Date(timeIntervalSince1970: 1735732800 - Double((index / 6) * 86400 + index))
        try manager.setAttributes([.creationDate: date], ofItemAtPath: url.path)
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let library = Library(calendar: calendar)
    let result = try await library.snapshot(in: folder)
    var load = GalleryLoad()
    load.finish(load.request, files: result.files, rows: result.rows, modified: result.modified)
    try await test(folder, library, try #require(load.displayed))
}

@MainActor
@Test(arguments: [true, false])
func nextTilesAreReadyAtBindTimeWithoutMountingThemEarly(square: Bool) async throws {
    _ = NSApplication.shared
    try await withImages { _, _, snapshot in
        let model = CollectionGrid(files: snapshot.files, size: .medium, square: square,
                                   snapshot: snapshot, commit: { _ in })
        let source = model.makeCoordinator()
        let scroll = model.makeScrollView(source: source)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 400),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = scroll
        defer { CollectionGrid.dismantleNSView(scroll, coordinator: source); window.contentView = nil }
        scroll.layoutSubtreeIfNeeded()
        let grid = try #require(scroll.documentView as? GalleryCollectionView)
        grid.reloadData()
        grid.layoutSubtreeIfNeeded()
        let initial = grid.indexPathsForVisibleItems()
        let last = try #require(initial.map(\.item).max())
        let next = snapshot.files.dropFirst(last + 1).prefix(initial.count)
        try #require(next.count == initial.count)
        let deadline = ContinuousClock.now + .seconds(4)
        while next.contains(where: { ThumbnailQueue.shared.cached($0, snapshotID: snapshot.id) == nil }),
              ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(grid.indexPathsForVisibleItems() == initial)
        #expect(next.allSatisfy { ThumbnailQueue.shared.cached($0, snapshotID: snapshot.id) != nil })
        let final = try #require(snapshot.files.last)
        #expect(ThumbnailQueue.shared.cached(final, snapshotID: snapshot.id) == nil)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 260))
        scroll.reflectScrolledClipView(scroll.contentView)
        grid.layoutSubtreeIfNeeded()
        let entered = grid.indexPathsForVisibleItems().subtracting(initial)
        try #require(!entered.isEmpty && !window.isVisible)
        for path in entered {
            let tile = try #require(grid.item(at: path) as? Tile)
            #expect(tile.url == snapshot.files[path.item] && tile.thumbnail != nil)
        }
    }
}

@Test @MainActor func groupedLookaheadWarmsOnlyTheNextRowsInFilteredManualOrder() async throws {
    _ = NSApplication.shared
    try await withImages { folder, library, snapshot in
        let rows = snapshot.rows.days
        try #require(rows.count >= 6 && rows[2].images.count == 6)
        let upcoming = rows[2]
        let files = upcoming.images
        let store = OrderStore(directory: folder)
        try await store.save(files.reversed(), scope: upcoming.id.orderScope(in: folder, library: library))
        let marks = try await MarkStore(directory: folder).toggle(.hidden, for: [files[5]])
        let matches = Set(snapshot.files).subtracting([files[4]])
        let view = ScrollView {
            LazyVStack(spacing: 16) {
                ForEach(rows.indices, id: \.self) { index in
                    Color.clear.frame(height: index == 2 ? 1024 : 112)
                        .background(RowPrefetch.Visibility(index: index))
                }
            }.modifier(RowPrefetch(rows: rows, folder: folder, library: library, book: OrderBook(store: store),
                                   size: .medium, marks: marks, matches: matches, snapshotID: snapshot.id))
        }.frame(width: 300, height: 240)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 240),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        defer { window.contentView = nil }
        @MainActor func cached(_ url: URL) -> Bool {
            ThumbnailQueue.shared.cached(url, snapshotID: snapshot.id) != nil
        }
        let deadline = ContinuousClock.now + .seconds(4)
        let expected = Array(files[1...3]) + Array(rows[3].images.prefix(3))
        while expected.contains(where: { !cached($0) }) && ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!window.isVisible)
        #expect(files.filter { cached($0) } == Array(files[1...3]))
        #expect(rows[3].images.filter { cached($0) } == Array(rows[3].images.prefix(3)))
        #expect(!cached(rows[0].images[0]) && !cached(rows[5].images[0]))
    }
}
