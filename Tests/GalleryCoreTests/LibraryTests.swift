import Testing
import Foundation
import GalleryCore

@Test func listsOnlyVisibleImageFilesInNaturalOrder() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root.appendingPathComponent("album.jpg"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    for name in ["10.png", "2.JPG", ".private.gif", "notes.txt", "album.jpg/1.png"] {
        try Data().write(to: root.appendingPathComponent(name))
    }
    let urls = try await Library().images(in: root)
    #expect(urls.map(\.lastPathComponent) == ["2.JPG", "10.png"])
}
