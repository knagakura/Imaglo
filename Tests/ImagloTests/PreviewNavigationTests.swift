import GalleryCore
import SwiftUI
import Testing
@testable import Imaglo

@MainActor
func previewArrow(in window: NSWindow, forward: Bool, modified: Bool = false, repeatKey: Bool = false) throws -> NSEvent {
    let key = forward ? "\u{f703}" : "\u{f702}"
    return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
        modifierFlags: modified ? [.command, .function] : [.function], timestamp: 1, windowNumber: window.windowNumber,
        context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: repeatKey, keyCode: forward ? 124 : 123))
}

@Test @MainActor func previewUsesCurrentGridOrderAndStopsAtBothEnds() throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = (0..<8).map { root.appendingPathComponent("\($0).png") }
    var opened: PreviewTarget?
    func model(_ indices: [Int]) -> CollectionGrid {
        CollectionGrid(files: indices.map { files[$0] }, size: .tiny, square: true,
                       preview: { opened = $0 }, canReorder: false, commit: { _ in Issue.record("Unexpected move") })
    }
    let start = model([4, 2, 7, 0])
    let source = start.makeCoordinator()
    let scroll = start.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 460, height: 240)
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    try #require(grid.preview(at: IndexPath(item: 1, section: 0)))
    let target = try #require(opened)
    let identity = target.id
    #expect(target.url == files[2])
    target.move(forward: false)
    target.move(forward: false)
    #expect(target.url == files[4])
    target.move(forward: true)
    target.move(forward: true)
    #expect(target.url == files[7])
    source.update(model([7, 2, 0]), in: scroll)
    target.move(forward: true)
    #expect(target.url == files[2])
    source.update(model([7, 0]), in: scroll)
    target.move(forward: true)
    target.move(forward: true)
    #expect(target.url == files[0])
    #expect(target.id == identity)
    source.update(model([]), in: scroll)
    target.move(forward: false)
    #expect(target.url == files[0])
}

@Test(arguments: [false, true], [false, true])
@MainActor func previewArrowsStayInTheirWindowAndRevealWithoutSelecting(horizontal: Bool, square: Bool) async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = (0..<36).map { root.appendingPathComponent("\($0).png") }
    var opened: PreviewTarget?
    let model = CollectionGrid(files: files, size: .tiny, square: square, horizontal: horizontal,
                               preview: { opened = $0 }, commit: { _ in Issue.record("Unexpected move") })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    let frame = NSRect(x: 0, y: 0, width: 400, height: horizontal ? 104 : 260)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 320),
                         styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = scroll
    defer {
        CollectionGrid.dismantleNSView(scroll, coordinator: source)
        sheet.contentView = nil
        window.contentView = nil
    }
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    func path(_ index: Int) -> IndexPath { IndexPath(item: index, section: 0) }
    grid.selectionIndexPaths = [path(1), path(3)]
    let initial = scroll.contentView.bounds.origin
    try #require(grid.preview(at: path(3)))
    let target = try #require(opened)
    target.returnToGrid()
    #expect(scroll.contentView.bounds.origin == initial)
    let host = NSHostingView(rootView: AnyView(ImagePreview(target: target, actions: ImageActions())))
    sheet.contentView = host
    host.layoutSubtreeIfNeeded()
    func keys(in view: NSView) -> PreviewKeys.Region? {
        if let region = view as? PreviewKeys.Region { return region }
        for child in view.subviews {
            if let result = keys(in: child) { return result }
        }
        return nil
    }
    let region = try #require(keys(in: host))
    #expect(try !region.handle(previewArrow(in: window, forward: true)))
    #expect(try !region.handle(previewArrow(in: sheet, forward: true, modified: true)))
    #expect(target.url == files[3])
    NSApp.sendEvent(try previewArrow(in: sheet, forward: true))
    #expect(target.url == files[4])
    for _ in 0...files.count { NSApp.sendEvent(try previewArrow(in: sheet, forward: true, repeatKey: true)) }
    #expect(target.url == files.last)
    NSApp.sendEvent(try previewArrow(in: sheet, forward: false))
    #expect(target.url == files[34])
    host.rootView = AnyView(EmptyView())
    let end = ContinuousClock.now + .seconds(2)
    while region.monitor != nil && ContinuousClock.now < end {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(15))
    }
    #expect(region.monitor == nil)
    scroll.layoutSubtreeIfNeeded()
    let final = try #require(grid.collectionViewLayout?.layoutAttributesForItem(at: path(34))?.frame)
    if horizontal {
        #expect(grid.frame.width >= final.maxX)
        #expect(scroll.contentView.bounds.maxX >= final.maxX)
    }
    #expect(grid.visibleRect.intersects(final))
    #expect(grid.selectedFiles == [files[1], files[3]])
    #expect(window.firstResponder === grid)
    grid.cancelOperation(nil)
    #expect(grid.selectedFiles.isEmpty)
    #expect(!sheet.isVisible && !window.isVisible)
}
