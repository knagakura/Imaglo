import GalleryCore
import ImageIO
import SwiftUI
import Testing
@testable import Imaglo

enum TestFolder: String, CaseIterable {
    case downloads, generated, ordinary
}

private struct PressTagButtons: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onAppear { configuration.trigger() }
    }
}

@Test @MainActor func folderTagListSelectsAndClearsUsingButtons() async throws {
    _ = NSApplication.shared
    let options = ["Photos", "Travel"]
    var selections = Set<String?>()
    let list = FolderTagList(options: options, selected: ["Photos"],
                             toggle: { selections.insert($0) }, clear: { selections.insert(nil) })
    let host = NSHostingView(rootView: list.buttonStyle(PressTagButtons()))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 312, height: 160),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    defer { window.contentView = nil }
    let deadline = ContinuousClock.now + .seconds(2)
    while selections.count < 3 && ContinuousClock.now < deadline {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(selections == [nil, "Photos", "Travel"])
    #expect(!window.isVisible)
}

@Test @MainActor func folderTagHeaderOffersEachComponentAndClearsTheActiveTag() async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory
    let path = root.appendingPathComponent("Travel/Kyoto/Night", isDirectory: true)
    var selections: Set<String> = ["Kyoto"]
    let control = FolderTagControl(combined: true, selected: selections) { selections.formSymmetricDifference([$0]) }
    let headers = GalleryRowHeader(id: .folder(path, media: .images), folder: root, count: 1, tag: control)
    let host = NSHostingView(rootView: headers.buttonStyle(PressTagButtons()))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 100),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    defer { window.contentView = nil }
    let deadline = ContinuousClock.now + .seconds(2)
    while selections != ["Travel", "Night"] && ContinuousClock.now < deadline {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(selections == ["Travel", "Night"])
    #expect(!window.isVisible)
}

@MainActor
@Test func horizontalRowFitsTallestImageAndShrinksWhenFiltered() async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = [root.appendingPathComponent("wide.gif"), root.appendingPathComponent("tall.gif")]
    for (url, height) in zip(files, [32, 128]) {
        let image = try #require(CGContext(data: nil, width: 64, height: height, bitsPerComponent: 8,
            bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let writer = try #require(CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        try #require(CGImageDestinationFinalize(writer))
    }
    let position = ScrollOffset()
    func row(_ urls: [URL], size: TileSize = .medium, square: Bool = false) -> some View {
        ScrollView {
            CollectionGrid(files: urls, size: size, square: square, horizontal: true,
                           position: position, allowsPlayback: false, commit: { _ in })
        }
    }
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 696, height: 800),
                          styleMask: .borderless, backing: .buffered, defer: false)
    let host = NSHostingView(rootView: row(files))
    window.contentView = host
    defer { window.contentView = nil }
    func check(width: CGFloat, heights: [CGFloat]) async throws {
        let expectedHeight = ceil(try #require(heights.max())) + 16
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            if let grid = position.grid, grid.enclosingScrollView?.frame.height == expectedHeight,
               grid.displayedFiles?.count == heights.count,
               heights.indices.allSatisfy({ index in
                   let tile = grid.item(at: IndexPath(item: index, section: 0)) as? Tile
                   return tile?.thumbnail != nil && abs((tile?.view.frame.height ?? 0) - heights[index]) < 1
               }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let grid = try #require(position.grid)
        #expect(grid.enclosingScrollView?.frame.height == expectedHeight)
        for (index, height) in heights.enumerated() {
            let frame = try #require(grid.item(at: IndexPath(item: index, section: 0))?.view.frame)
            #expect(abs(frame.width - width) < 1)
            #expect(abs(frame.height - height) < 1)
            #expect(frame.minY == 0)
        }
    }
    try await check(width: 168, heights: [84, 336])
    host.rootView = row([files[0]])
    try await check(width: 168, heights: [84])
    host.rootView = row(files, square: true)
    try await check(width: 168, heights: [168, 168])
    host.rootView = row(files, size: .small)
    try await check(width: 132.8, heights: [66.4, 265.6])
    #expect(!window.isVisible)
}

@MainActor
@Test(.serialized, arguments: TestFolder.allCases, [false, true])
func folderGalleriesSwitchBetweenAllDaysAndSupportedChats(_ kind: TestFolder, square: Bool) async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let folder = root.appendingPathComponent(kind.rawValue, isDirectory: true)
    let library = Library(generatedRoot: root.appendingPathComponent("generated", isDirectory: true),
                          downloadsRoot: root.appendingPathComponent("downloads", isDirectory: true))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "ImagloTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(square, forKey: "squareCrop")
    let image = try #require(CGContext(data: nil, width: 40, height: 80, bitsPerComponent: 8,
        bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1735689600))
    for (index, delta) in [-60, 0, 60].enumerated() {
        let target = kind == .generated && index < 2 ? folder.appendingPathComponent("chat-\(index)") : folder
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let file = target.appendingPathComponent("\(index).png")
        let writer = try #require(CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        try #require(CGImageDestinationFinalize(writer))
        try FileManager.default.setAttributes([.creationDate: midnight.addingTimeInterval(Double(delta))],
                                              ofItemAtPath: file.path)
    }
    let nested = kind == .generated ? ["chat-0/Photos/a.png"] : ["A/Photos/a.png", "B/More/c.png", "B/Photos/b.png"]
    for name in nested {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder.appendingPathComponent("2.png"), to: url)
    }
    let session = GallerySession(folder: folder, library: library, catalog: GalleryCatalog(store: MarkStore(directory: root)),
                                 recent: RecentFolders(defaults: defaults), defaults: defaults)
    let gallery = GalleryBrowser(session: session, book: OrderBook(store: OrderStore(directory: root)))
    let frame = NSRect(x: 0, y: 0, width: 1280, height: 1440)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    defer { window.contentView = nil }
    let host = NSHostingView(rootView: gallery.defaultAppStorage(defaults))
    host.frame = frame
    window.contentView = host
    func grids(_ view: NSView) -> [CollectionGrid] {
        if let grid = view as? GalleryCollectionView, let source = grid.dataSource as? CollectionGrid.Source {
            // LazyVStack can park removed rows as hidden AppKit views for reuse.
            if grid.isHiddenOrHasHiddenAncestor { return [] }
            return [source.model]
        }
        return view.subviews.flatMap { grids($0) }
    }
    func waitForGrids(_ count: Int) async throws -> [CollectionGrid] {
        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            let visible = grids(host)
            if visible.count == count { return visible }
            try await Task.sleep(for: .milliseconds(20))
        }
        return grids(host)
    }
    func picker(_ view: NSView) -> NSSegmentedControl? {
        if let control = view as? NSSegmentedControl, control.segmentCount > 0,
           control.label(forSegment: 0) == "一覧" { return control }
        for child in view.subviews {
            if let found = picker(child) { return found }
        }
        return nil
    }
    func select(_ index: Int) throws {
        let control = try #require(picker(host))
        let action = try #require(control.action)
        control.selectedSegment = index
        try #require(control.sendAction(action, to: control.target))
    }
    func checkSizes(_ models: [CollectionGrid]) async throws {
        let gap: CGFloat = 8
        let reference = Masonry(width: host.bounds.width - 2 * gap, side: 168,
                                ratios: [square ? 1 : 2]).frames[0].size
        for model in models {
            let grid = try #require(model.position.grid)
            let scroll = try #require(grid.enclosingScrollView)
            let path = IndexPath(item: 0, section: 0)
            let deadline = ContinuousClock.now + .seconds(3)
            while ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                if let tile = grid.item(at: path) as? Tile, tile.thumbnail != nil,
                   abs(tile.view.frame.height - reference.height) < 1,
                   scroll.contentSize.height >= reference.height { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let tile = try #require(grid.item(at: path) as? Tile)
            #expect(tile.url == model.files[0])
            let first = host.convert(tile.view.bounds, from: tile.view)
            let viewport = host.convert(scroll.bounds, from: scroll)
            #expect(first.minX == gap)
            #expect(host.bounds.maxX - viewport.maxX == gap)
            if model.files.count > 1 {
                let second = try #require(grid.item(at: IndexPath(item: 1, section: 0)))
                let next = host.convert(second.view.bounds, from: second.view)
                #expect(abs(next.minX - first.maxX - gap) < 1)
            }
            #expect(abs(tile.view.frame.width - reference.width) < 1)
            #expect(abs(tile.view.frame.height - reference.height) < 1)
            #expect(scroll.contentSize.height >= tile.view.frame.maxY)
        }
    }
    let initial = try await waitForGrids(kind == .downloads ? 2 : 1)
    let modes = try #require(picker(host))
    let labels = (0..<modes.segmentCount).compactMap { modes.label(forSegment: $0) }
    let extra = kind == .generated ? ["チャット別"] : []
    #expect(labels == ["一覧", "日付別"] + extra + ["フォルダ別"])
    if kind != .downloads {
        #expect(initial.first?.horizontal == false)
        try select(1)
    }
    let rows = try await waitForGrids(2)
    #expect(RecentFolders(defaults: defaults).folders == [folder])
    #expect(!window.isVisible)
    #expect(rows.count == 2)
    #expect(rows.allSatisfy { $0.horizontal && $0.size == .medium && $0.square == square })
    try await checkSizes(rows)
    #expect(rows.map { $0.files.map(\.lastPathComponent) }.sorted { $0.count > $1.count } == [["2.png", "1.png"], ["0.png"]])
    if kind == .generated {
        try select(3)
        let folders = try await waitForGrids(4)
        #expect(folders.count == 4 && folders.allSatisfy { $0.horizontal && $0.files.count == 1 })
        #expect(Set(folders.flatMap(\.files).map(\.lastPathComponent)) == ["0.png", "1.png", "2.png", "a.png"])
        try select(2)
        let chats = try await waitForGrids(3)
        #expect(chats.count == 3 && chats.allSatisfy { $0.horizontal && $0.files.count == 1 })
        try await checkSizes(chats)
        try select(1)
        let days = try await waitForGrids(2)
        #expect(days.map(\.files).map(\.count).sorted() == [1, 2])
    } else {
        try select(2)
        let grouped = try await waitForGrids(4)
        #expect(grouped.allSatisfy { $0.horizontal })
        #expect(grouped.map { $0.files.count }.sorted() == [1, 1, 1, 3])
        try await checkSizes(grouped)
        #expect(defaults.string(forKey: "downloadsView") == (kind == .downloads ? "フォルダ別" : nil))
        let snapshot = session.load.displayed?.id
        #expect(session.availableFolderTags == ["A", "B", "More", "Photos"])
        let rowPosition = try #require(grouped.first { $0.files.first?.lastPathComponent == "b.png" }?.position)
        session.toggleFolderTag("Photos")
        let photos = try await waitForGrids(2)
        #expect(photos.count == 2 && photos.allSatisfy { $0.horizontal && $0.files.count == 1 })
        #expect(photos.flatMap(\.files).map(\.lastPathComponent).sorted() == ["a.png", "b.png"])
        try await checkSizes(photos)
        session.toggleFolderTag("B")
        let focused = try await waitForGrids(1)
        #expect(focused.count == 1 && focused.first?.horizontal == true)
        #expect(focused.first?.files.map(\.lastPathComponent) == ["b.png"])
        #expect(focused.first?.position === rowPosition)
        #expect(focused.first?.square == square && focused.first?.size == .medium)
        try await checkSizes(focused)
        session.toggleFolderTag("Photos")
        let siblings = try await waitForGrids(2)
        #expect(siblings.flatMap(\.files).map(\.lastPathComponent).sorted() == ["b.png", "c.png"])
        session.clearFolderTags()
        let original = try await waitForGrids(4)
        #expect(original.count == 4 && original.allSatisfy { $0.horizontal })
        #expect(original.contains { $0.position === rowPosition })
        #expect(session.load.displayed?.id == snapshot && !session.load.loading)
        if #available(macOS 14.4, *) {
            // Host the same menu content without opening a popup on the user's desktop.
            func menu() -> NSMenu {
                let menu = NSHostingMenu(rootView: FolderDepthOptions(session: session))
                menu.update()
                return menu
            }
            let title = "下位フォルダも含める"
            let all = menu()
            let toggle = try #require(all.item(withTitle: title))
            #expect(toggle.state == .on && !toggle.isEnabled)
            let index = all.indexOfItem(withTitle: "1階層まで")
            try #require(index >= 0)
            all.performActionForItem(at: index)
            let folded = try await waitForGrids(3)
            #expect(folded.map { $0.files.count }.sorted() == [1, 2, 3])
            func checkRowOrder(_ sort: FolderSort, _ expected: [Int]) async throws {
                session.folderSort = sort
                var counts: [Int] = []
                let deadline = ContinuousClock.now + .seconds(3)
                while ContinuousClock.now < deadline {
                    host.layoutSubtreeIfNeeded()
                    let frames = grids(host).compactMap { model -> (CGFloat, Int)? in
                        guard let grid = model.position.grid else { return nil }
                        return (grid.convert(grid.bounds, to: nil).midY, model.files.count)
                    }
                    counts = frames.sorted { $0.0 > $1.0 }.map(\.1)
                    if counts == expected { return }
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(counts == expected)
            }
            try await checkRowOrder(.name, [3, 1, 2])
            try await checkRowOrder(.count, [3, 2, 1])
            session.toggleFolderTag("Photos")
            let filtered = try await waitForGrids(2)
            #expect(filtered.allSatisfy { $0.horizontal && $0.canReorder })
            #expect(filtered.flatMap(\.files).map(\.lastPathComponent).sorted() == ["a.png", "b.png"])
            session.toggleFolderTag("B")
            let intersection = try await waitForGrids(1)
            #expect(intersection.first?.files.map(\.lastPathComponent) == ["b.png"])
            session.clearFolderTags()
            try await checkRowOrder(.count, [3, 2, 1])
            func toggleMode(whileChecked checked: Bool) throws {
                let options = menu()
                let item = try #require(options.item(withTitle: title))
                try #require(item.isEnabled && item.state == (checked ? .on : .off))
                options.performActionForItem(at: options.index(of: item))
            }
            try toggleMode(whileChecked: true)
            let shallow = try await waitForGrids(1)
            #expect(shallow.count == 1 && shallow.first?.horizontal == true && shallow.first?.files.count == 3)
            #expect(defaults.integer(forKey: "folderDepth") == 1)
            #expect(defaults.object(forKey: "includeDeeperFolders") as? Bool == false)
            try toggleMode(whileChecked: false)
            let restored = try await waitForGrids(3)
            #expect(restored.map { $0.files.count }.sorted() == [1, 2, 3])
            #expect(defaults.bool(forKey: "includeDeeperFolders"))
        }
    }
    try select(0)
    let combined = try await waitForGrids(1)
    #expect(combined.count == 1)
    #expect(combined.first?.horizontal == false)
    try await checkSizes(combined)
    #expect(combined.first?.files.map(\.lastPathComponent) == ["2.png", "1.png", "0.png"])
    if kind == .downloads { #expect(defaults.string(forKey: "downloadsView") == "一覧") }
    else { #expect(defaults.object(forKey: "downloadsView") == nil) }
    if kind == .ordinary {
        session.openFolder(folder.appendingPathComponent("B", isDirectory: true))
        let automatic = try await waitForGrids(2)
        #expect(automatic.count == 2 && automatic.allSatisfy { $0.horizontal })
        #expect(Set(automatic.flatMap(\.files).map(\.lastPathComponent)) == ["b.png", "c.png"])
        #expect(picker(host)?.selectedSegment == 2)
        #expect(!window.isVisible)
    }
}
