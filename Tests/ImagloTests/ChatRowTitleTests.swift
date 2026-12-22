import SwiftUI
import GalleryCore
import Testing
@testable import Imaglo

@MainActor
@Test(arguments: [true, false])
func controlsLeaveRoomForNavigationAtMinimumWindowWidth(showingRows: Bool) {
    _ = NSApplication.shared
    for size in TileSize.allCases {
        let compact = NSHostingView(rootView: ViewControls(size: .constant(size), square: .constant(false),
                                                           showingRows: showingRows, compact: true))
        let width = compact.fittingSize.width
        #expect(width > 0 && width <= 160)
    }
}

@MainActor
@Test(arguments: [FolderView.day, .chat])
func rowCountFollowsTheFilteredGrid(mode: FolderView) async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = (0..<14).map { root.appendingPathComponent("\($0).gif") }
    let hidden = try await MarkStore(directory: root).toggle(.hidden, for: [files[0]])
    let book = OrderBook(store: OrderStore(directory: root))
    let position = ScrollOffset()
    let id: GalleryRowID = mode == .day ? .day(Date()) : .chat(root.appendingPathComponent(UUID().uuidString))
    func row(_ marks: MarkSnapshot, _ matches: Set<URL>? = nil) -> some View {
        ScrollView {
            OrderedGrid(book: book, section: .folder, actions: ImageActions(marks: marks),
                        matches: matches, filtering: matches != nil, scope: "test", files: files,
                        size: .medium, square: false, row: (id, root), position: position,
                        preview: { _ in }, allowsPlayback: false, snapshot: nil)
        }
    }
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 280, height: 360),
                          styleMask: .borderless, backing: .buffered, defer: false)
    let host = NSHostingView(rootView: row(.empty))
    host.frame = window.frame
    window.contentView = host
    defer { window.contentView = nil }
    func renderedCount(_ count: Int) async throws -> Data {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            if position.displayedFiles?.count == count { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(position.displayedFiles?.count == count)
        let grid = try #require(position.grid?.enclosingScrollView)
        let frame = host.convert(grid.bounds, from: grid)
        // Only compare the trailing count, not the thumbnails or the link.
        let rect = CGRect(x: host.bounds.maxX - 44, y: 0, width: 44, height: frame.minY)
        try #require((16...32).contains(rect.height))
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: rect))
        host.cacheDisplay(in: rect, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    let original = try await renderedCount(14)
    host.rootView = row(hidden)
    let afterHiding = try await renderedCount(13)
    #expect(original != afterHiding)
    host.rootView = row(hidden, Set(files.prefix(3)))
    let afterSearch = try await renderedCount(2)
    #expect(afterSearch != afterHiding)
    host.rootView = row(.empty)
    let restored = try await renderedCount(14)
    #expect(original == restored)
    #expect(!window.isVisible)
}

@MainActor
@Test func chatLinksAcceptOnlyThreadIDs() {
    let id = "abcdef00-0000-4000-8000-000000000001"
    #expect(ChatRowTitle(title: id.uppercased()).chatURL?.absoluteString == "codex://threads/" + id)
    for title in ["直下の画像", "new", "photos", id + "?path=other", id + "/more", ""] {
        #expect(ChatRowTitle(title: title).chatURL == nil)
    }
}

// Trigger the native link action inside this view only, without foregrounding a window.
private struct ActivateLink: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onAppear { configuration.trigger() }
    }
}

@MainActor
@Test func chatHeadersOpenOnlyTheirOwnThreads() async throws {
    _ = NSApplication.shared
    let ids = ["00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-000000000002"]
    var opened = [URL]()
    let view = VStack {
        ForEach(ids + ["直下の画像", "other"], id: \.self) { ChatRowTitle(title: $0) }
    }
    .buttonStyle(ActivateLink())
    .environment(\.openURL, OpenURLAction { url in
        opened.append(url)
        return .handled
    })
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
                          styleMask: .borderless, backing: .buffered, defer: false)
    let host = NSHostingView(rootView: view)
    window.contentView = host
    defer { window.contentView = nil }
    let deadline = ContinuousClock.now + .seconds(2)
    while opened.count < ids.count && ContinuousClock.now < deadline {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!window.isVisible)
    #expect(opened.map(\.absoluteString).sorted() == ids.map { "codex://threads/" + $0 })
}

@MainActor
@Test(arguments: [240, 480])
func chatTitleShowsBothEndsAndMiddleOfUUID(width: Int) throws {
    // 240 pt leaves room for margins and a scrollbar in the narrowest window.
    let title = "00000000-0000-4000-8000-000000000000"
    func render(_ text: String) throws -> Data {
        let root = URL.temporaryDirectory
        let view = GalleryRowHeader(id: .chat(root.appendingPathComponent(text)), folder: root, count: 12)
            .frame(width: CGFloat(width))
            .foregroundStyle(.black).background(.white)
        let renderer = ImageRenderer(content: view)
        let image = try #require(renderer.cgImage)
        #expect(image.width == width)
        let bitmap = NSBitmapImageRep(cgImage: image)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    let original = try render(title)
    for digit in [0, 17, 35] {
        var changed = Array(title)
        changed[digit] = "f"
        let variant = try render(String(changed))
        #expect(variant != original, "UUID digit \(digit) was not visible at \(width) pt")
    }
}
