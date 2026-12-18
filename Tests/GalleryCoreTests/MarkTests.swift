import Foundation
import GalleryCore
import Testing

@Test func marksPersistAcrossMovesAndRestoringVisibility() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = ["one", "two"].map { root.appendingPathComponent($0 + ".png") }
    for file in files { try Data([1, 2, 3]).write(to: file) }
    let store = MarkStore(directory: root)
    _ = try await store.toggle(.favorite, for: files)
    _ = try await store.toggle(.uploaded, for: [files[0]])
    _ = try await store.toggle(.hidden, for: [files[0]])
    let moved = root.appendingPathComponent("moved.png")
    try FileManager.default.moveItem(at: files[0], to: moved)
    let reopened = MarkStore(directory: root)
    let saved = try await reopened.load()
    #expect(saved.flags[moved] == [.favorite, .hidden, .uploaded])
    #expect(saved.flags[files[0]] == nil)
    let restored = try await reopened.toggle(.hidden, for: [moved])
    #expect(restored.flags[moved] == [.favorite, .uploaded])
    let removed = try await reopened.toggle(.favorite, for: [moved, files[1]])
    #expect(removed.flags == [moved: .uploaded])
    #expect(try Data(contentsOf: moved) == Data([1, 2, 3]))
}

@Test func unreadableMarksAreNotOverwritten() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("Marks.plist")
    let corrupt = Data([1, 2, 3])
    try corrupt.write(to: file)
    let store = MarkStore(directory: root)
    await #expect(throws: DecodingError.self) {
        try await store.toggle(.favorite, for: [root.appendingPathComponent("sample.png")])
    }
    #expect(try Data(contentsOf: file) == corrupt)
}

@Test func unavailableFilesKeepTheirMarksWithoutLeavingBrokenTiles() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("sample.png")
    let store = MarkStore(directory: root)
    _ = try await store.toggle(.favorite, for: [url])
    let missing = try await store.load()
    #expect(missing.newest.isEmpty)
    #expect(missing.flags[url] == .favorite)
    try Data([1, 2, 3]).write(to: url)
    let available = try await store.load()
    #expect(available.newest == [url])
    #expect(available.flags[url] == .favorite)
}
