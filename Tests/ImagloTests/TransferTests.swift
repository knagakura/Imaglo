import GalleryCore
import ImageIO
import SwiftUI
import Testing
@testable import Imaglo

private struct PressCopyButton: PrimitiveButtonStyle {
    let press: Int

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: press) { _, _ in configuration.trigger() }
    }
}

@Test @MainActor func folderCopyUsesAllDisplayedFilesInOrderWithoutChangingSelection() async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let child = root.appendingPathComponent("Nested", isDirectory: true)
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = (0..<16).map { index in
        let ext = ["png", "gif", "mov"][index % 3]
        return (index.isMultiple(of: 2) ? root : child).appendingPathComponent("\(index).\(ext)")
    }
    for file in files { try Data().write(to: file) }
    let marks = try await MarkStore(directory: root).toggle(.hidden, for: [files[4]])
    let store = OrderStore(directory: root)
    try await store.save(files.reversed(), scope: "test")
    let book = OrderBook(store: store)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let transfer = ImageTransfer(board: board)
    let position = ScrollOffset()
    func row(_ matches: Set<URL>?, rowMatches: Set<URL>? = nil, press: Int) -> some View {
        OrderedGrid(book: book, section: .folder, actions: ImageActions(marks: marks, transfer: transfer),
                    matches: matches, filtering: matches != nil, scope: "test", files: files,
                    size: .small, square: true, row: (.folder(root, media: .images, includesDescendants: true), root),
                    rowMatches: rowMatches, position: position, preview: { _ in }, allowsPlayback: false, snapshot: nil)
            .buttonStyle(PressCopyButton(press: press))
    }
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 280, height: 240),
                          styleMask: .borderless, backing: .buffered, defer: false)
    let host = NSHostingView(rootView: row(nil, press: 0))
    window.contentView = host
    defer { window.contentView = nil }
    func wait(for ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        try #require(ready())
    }
    let all = files.reversed().filter { $0 != files[4] }
    try await wait { position.displayedFiles == all }
    let grid = try #require(position.grid)
    grid.selectionIndexPaths = [IndexPath(item: 1, section: 0)]
    let selection = grid.selectedFiles
    #expect(selection == [files[14]] && grid.visibleItems().count < all.count)
    for (index, expected) in [all, [files[14], files[0]], [files[0]]].enumerated() {
        let matches = index == 0 ? nil : Set(expected + [files[4]])
        host.rootView = row(matches, press: index)
        try await wait { position.displayedFiles == expected }
        let before = grid.selectedFiles
        let change = board.changeCount
        host.rootView = row(matches, press: index + 1)
        try await wait { board.changeCount != change && transfer.message != nil }
        let copied = board.pasteboardItems?.compactMap { $0.string(forType: .fileURL) }
        #expect(copied == expected.map(\.absoluteString))
        #expect(grid.selectedFiles == before)
        #expect(transfer.message == "\(expected.count)件のファイルをコピーしました")
    }
    let tagged = files.filter { $0.deletingLastPathComponent() == child }
    let visible = Array(tagged.reversed())
    host.rootView = row(nil, rowMatches: Set(tagged), press: 3)
    try await wait { position.displayedFiles == visible }
    let previous = board.changeCount
    host.rootView = row(nil, rowMatches: Set(tagged), press: 4)
    try await wait { board.changeCount != previous }
    #expect(board.pasteboardItems?.compactMap { $0.string(forType: .fileURL) } == visible.map(\.absoluteString))
    host.rootView = row(nil, press: 4)
    try await wait { position.displayedFiles == all }
    transfer.copy(files, asFiles: true)
    transfer.copy([files[0]], asFiles: true)
    try await wait { transfer.message != nil }
    #expect(board.pasteboardItems?.count == 1 && board.string(forType: .fileURL) == files[0].absoluteString)
    #expect(!window.isVisible)
}

@Test @MainActor func copyUsesOriginalPixelsAndRespectsNewerClipboardWrites() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    let image = try #require(CGContext(data: nil, width: 900, height: 1200, bitsPerComponent: 8,
        bytesPerRow: 3600, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let out = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(out, image, nil)
    try #require(CGImageDestinationFinalize(out))
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let transfer = ImageTransfer(board: board)
    func waitForFeedback() async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while transfer.message == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    transfer.copy([url])
    try await waitForFeedback()
    #expect(transfer.message == "コピーしました")
    #expect(try board.data(forType: .png) == Data(contentsOf: url))
    let tiff = try #require(board.data(forType: .tiff))
    let decoded = try #require(NSBitmapImageRep(data: tiff))
    #expect(decoded.pixelsWide == 900 && decoded.pixelsHigh == 1200)
    transfer.copy([url.appendingPathExtension("missing")])
    try await waitForFeedback()
    #expect(transfer.message == "コピーできませんでした")
    #expect(board.data(forType: .tiff) == tiff)
    transfer.copy([url])
    board.clearContents()
    board.setString("newer", forType: .string)
    try await Task.sleep(for: .milliseconds(200))
    #expect(transfer.message == nil)
    #expect(board.string(forType: .string) == "newer")
}
