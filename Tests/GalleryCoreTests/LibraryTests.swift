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

@Test func snapshotsUseNaturalPathsOnlyForEqualCreationDates() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let time = Date(timeIntervalSince1970: 1_700_000_000)
    for name in ["10.jpg", "2.jpg", "1.jpg", "11.JPG", "notes.txt"] {
        let url = root.appendingPathComponent(name)
        try Data().write(to: url)
        let date = name == "1.jpg" ? time.addingTimeInterval(-1) : time
        try fm.setAttributes([.creationDate: date, .modificationDate: time], ofItemAtPath: url.path)
    }
    let result = try await Library().snapshot(in: root)
    #expect(result.files.map(\.lastPathComponent) == ["2.jpg", "10.jpg", "11.JPG", "1.jpg"])
    #expect(result.modified.count == 4)
    #expect(result.files.allSatisfy { result.modified[$0] == time })
}
