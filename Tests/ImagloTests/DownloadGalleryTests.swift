import GalleryCore
import ImageIO
import SwiftUI
import Testing
@testable import Imaglo

enum TestFolder: String, CaseIterable {
    case downloads, generated, ordinary
}

@MainActor
@Test(arguments: TestFolder.allCases)
func folderGalleriesSwitchBetweenAllDaysAndSupportedChats(_ kind: TestFolder) async throws {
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
    let gallery = Gallery(folder: folder, library: library,
                          catalog: GalleryCatalog(store: MarkStore(directory: root)),
                          book: OrderBook(store: OrderStore(directory: root)),
                          recent: RecentFolders(defaults: defaults))
    let frame = NSRect(x: 0, y: 0, width: 1280, height: 720)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    defer { window.contentView = nil }
    let host = NSHostingView(rootView: gallery.defaultAppStorage(defaults))
    host.frame = frame
    window.contentView = host
    func grids(_ view: NSView) -> [CollectionGrid] {
        if let grid = view as? GalleryCollectionView, let source = grid.dataSource as? CollectionGrid.Source {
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
    let initial = try await waitForGrids(kind == .downloads ? 2 : 1)
    let modes = try #require(picker(host))
    let labels = (0..<modes.segmentCount).compactMap { modes.label(forSegment: $0) }
    #expect(labels == (kind == .generated ? ["一覧", "日付別", "チャット別"] : ["一覧", "日付別"]))
    if kind != .downloads {
        #expect(initial.first?.horizontal == false)
        try select(1)
    }
    let rows = try await waitForGrids(2)
    #expect(RecentFolders(defaults: defaults).folders == [folder])
    #expect(!window.isVisible)
    #expect(rows.count == 2)
    #expect(rows.allSatisfy { $0.horizontal && $0.size == .medium && !$0.square })
    #expect(rows.map { $0.files.map(\.lastPathComponent) }.sorted { $0.count > $1.count } == [["2.png", "1.png"], ["0.png"]])
    if kind == .generated {
        try select(2)
        let chats = try await waitForGrids(3)
        #expect(chats.count == 3 && chats.allSatisfy { $0.horizontal && $0.files.count == 1 })
        try select(1)
        let days = try await waitForGrids(2)
        #expect(days.map(\.files).map(\.count).sorted() == [1, 2])
    }
    try select(0)
    let combined = try await waitForGrids(1)
    #expect(combined.count == 1)
    #expect(combined.first?.horizontal == false)
    #expect(combined.first?.files.map(\.lastPathComponent) == ["2.png", "1.png", "0.png"])
    if kind == .downloads { #expect(defaults.object(forKey: "downloadsByDay") as? Bool == false) }
    else { #expect(defaults.object(forKey: "downloadsByDay") == nil) }
}
