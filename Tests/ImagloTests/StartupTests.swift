import GalleryCore
import SwiftUI
import Testing
@testable import Imaglo

@Test @MainActor func startupRequiresExplicitFolder() throws {
    let suite = "ImagloTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(Gallery.initialFolder(from: defaults) == nil)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Example", isDirectory: true)
    defaults.set(dir.path, forKey: "startupFolder")
    #expect(Gallery.initialFolder(from: defaults) == dir)
    defaults.set("", forKey: "startupFolder")
    #expect(Gallery.initialFolder(from: defaults) == nil)
    defaults.set("relative", forKey: "startupFolder")
    #expect(Gallery.initialFolder(from: defaults) == nil)
}

@Test @MainActor func recentFoldersPersistInOpenOrderWithoutChangingStartup() throws {
    let suite = "ImagloTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let folders = (0..<12).map { root.appendingPathComponent("\($0)/Pictures", isDirectory: true) }
    defaults.set(["", "relative", folders[0].path, folders[0].path + "/"], forKey: "recentFolders")
    let recent = RecentFolders(defaults: defaults)
    #expect(recent.folders == [folders[0]])
    for folder in folders { recent.record(folder) }
    #expect(recent.folders == Array(folders.reversed().prefix(10)))
    #expect(Gallery.initialFolder(from: defaults) == nil)
    defaults.set(root.path, forKey: "startupFolder")
    recent.record(URL(fileURLWithPath: folders[4].path, isDirectory: false))
    let restored = RecentFolders(defaults: defaults)
    #expect(restored.folders == [folders[4]] + folders.reversed().prefix(10).filter { $0 != folders[4] })
    restored.remove(folders[4])
    #expect(RecentFolders(defaults: defaults).folders == restored.folders)
    #expect(restored.folders.count == 9 && !restored.folders.contains(folders[4]))
    restored.clear()
    #expect(RecentFolders(defaults: defaults).folders.isEmpty)
    #expect(Gallery.initialFolder(from: defaults) == root)
}

@MainActor
@Test func unavailableFolderOnlyMovesToTheFrontAfterItOpens() async throws {
    _ = NSApplication.shared
    let suite = "ImagloTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let folder = root.appendingPathComponent("Pictures", isDirectory: true)
    let offline = root.appendingPathComponent("Offline", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let original = folder.appendingPathComponent("original.txt")
    try Data([1, 2, 3]).write(to: original)
    let recent = RecentFolders(defaults: defaults)
    recent.record(offline)
    recent.record(folder)
    let library = Library(generatedRoot: root.appendingPathComponent("Generated"),
                          downloadsRoot: root.appendingPathComponent("Downloads"))
    let gallery = Gallery(folder: offline, library: library, catalog: GalleryCatalog(store: MarkStore(directory: root)),
                          book: OrderBook(store: OrderStore(directory: root)), recent: recent)
    let frame = NSRect(x: 0, y: 0, width: 280, height: 330)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    defer { window.contentView = nil }
    let host = NSHostingView(rootView: gallery.defaultAppStorage(defaults).id(0))
    window.contentView = host
    func showsFailure(_ view: NSView) -> Bool {
        if let text = view as? NSTextField, text.stringValue.contains("Offline") { return true }
        if let text = view as? NSTextView, text.string.contains("Offline") { return true }
        return view.subviews.contains { showsFailure($0) }
    }
    let deadline = ContinuousClock.now + .seconds(2)
    while !showsFailure(host) && ContinuousClock.now < deadline {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(showsFailure(host))
    #expect(recent.folders == [folder, offline])
    try FileManager.default.createDirectory(at: offline, withIntermediateDirectories: true)
    host.rootView = gallery.defaultAppStorage(defaults).id(1)
    let opened = ContinuousClock.now + .seconds(3)
    while recent.folders.first != offline && ContinuousClock.now < opened {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(recent.folders == [offline, folder])
    recent.remove(folder)
    #expect(recent.folders == [offline])
    #expect(try Data(contentsOf: original) == Data([1, 2, 3]))
    #expect(!window.isVisible)
}

@Test func folderStartAcceptsDirectoriesButNotFilesOrApplications() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let package = root.appendingPathComponent("Example.app", isDirectory: true)
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("example.png")
    try Data().write(to: file)
    #expect(await FolderStart.droppedFolder(URL(fileURLWithPath: root.path, isDirectory: false)) == root)
    #expect(await FolderStart.droppedFolder(file) == nil)
    #expect(await FolderStart.droppedFolder(package) == nil)
    #expect(await FolderStart.droppedFolder(root.appendingPathComponent("missing")) == nil)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return await FolderStart.droppedFolder(root)
    }
    #expect(await cancelled.value == nil)
}

@Test @MainActor func folderStartFitsShortWindows() async throws {
    _ = NSApplication.shared
    let suite = "ImagloTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let recent = RecentFolders(defaults: defaults)
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    for index in 1...10 {
        recent.record(root.appendingPathComponent("Example-\(index)/A very long name for a folder of pictures and movies", isDirectory: true))
    }
    let frame = NSRect(x: 0, y: 0, width: 280, height: 170)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    defer { window.contentView = nil }
    let host = NSHostingView(rootView: FolderStart(recent: recent, generatedRoot: root, failure: nil,
                                                   retry: {}, choose: {}, open: { _ in }))
    window.contentView = host
    try await Task.sleep(for: .milliseconds(100))
    host.layoutSubtreeIfNeeded()
    func findScroll(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = findScroll(child) { return scroll }
        }
        return nil
    }
    let scroll = try #require(findScroll(host))
    let document = try #require(scroll.documentView)
    #expect(document.bounds.width <= frame.width)
    #expect(document.bounds.height > frame.height)
    #expect(!window.isVisible)
}
