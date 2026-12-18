import GalleryCore
import ImageIO
import SwiftUI
import Testing
@testable import Imaglo

@MainActor
@Test func downloadsOpensWithOneHorizontalGridPerDayAndSwitchesBackToOneList() async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
    try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "ImagloTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let image = try #require(CGContext(data: nil, width: 40, height: 80, bitsPerComponent: 8,
        bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1735689600))
    for (index, delta) in [-60, 0, 60].enumerated() {
        let file = downloads.appendingPathComponent("\(index).png")
        let writer = try #require(CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        try #require(CGImageDestinationFinalize(writer))
        try FileManager.default.setAttributes([.creationDate: midnight.addingTimeInterval(Double(delta))],
                                              ofItemAtPath: file.path)
    }
    let gallery = Gallery(folder: downloads, library: Library(downloadsRoot: downloads),
                          catalog: GalleryCatalog(store: MarkStore(directory: root)),
                          book: OrderBook(store: OrderStore(directory: root)),
                          recent: RecentFolders(defaults: defaults))
    let frame = NSRect(x: 0, y: 0, width: 960, height: 720)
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
    let rows = try await waitForGrids(2)
    #expect(RecentFolders(defaults: defaults).folders == [downloads])
    #expect(!window.isVisible)
    #expect(rows.count == 2)
    #expect(rows.allSatisfy { $0.horizontal && $0.size == .medium && !$0.square })
    #expect(rows.map { $0.files.map(\.lastPathComponent) }.sorted { $0.count > $1.count } == [["2.png", "1.png"], ["0.png"]])
    defaults.set(false, forKey: "downloadsByDay")
    let combined = try await waitForGrids(1)
    #expect(combined.count == 1)
    #expect(combined.first?.horizontal == false)
    #expect(combined.first?.files.map(\.lastPathComponent) == ["2.png", "1.png", "0.png"])
}
