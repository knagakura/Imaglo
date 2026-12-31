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

@Test func folderTagsUseEveryRealComponentBelowTheSourceEvenWhenRowsAreFolded() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let names = ["Travel/Kyoto/Night/a.png", "Work/Kyoto/b.gif", "Kyoto/Kyoto/c.mov",
                 "Travel/Kyoto2/d.png", "Kyoto.jpg", ".hidden/private.png"]
    for name in names {
        let file = root.appendingPathComponent(name)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
    }
    let library = Library()
    for depth: Int? in [nil, 0, 1, 2] {
        let snapshot = try await library.snapshot(from: .folder(root), media: .images, byFolder: true,
                                                  maxFolderDepth: depth)
        let rows = snapshot.rows
        #expect(rows.tagNames == ["Kyoto", "Kyoto2", "Night", "Travel", "Work"])
        let kyoto = try #require(rows.folderTags["Kyoto"])
        let expected = snapshot.files.filter { ["a.png", "b.gif", "c.mov"].contains($0.lastPathComponent) }
        #expect(kyoto.images == expected && kyoto.images.count == 3)
        #expect(rows.folderTags["Travel"]?.images.map(\.lastPathComponent).sorted() == ["a.png", "d.png"])
        #expect(rows.folderTags["Night"]?.images.map(\.lastPathComponent) == ["a.png"])
    }
    let limited = try await library.snapshot(from: .folder(root), media: .images, byFolder: true,
                                             maxFolderDepth: 2, includeDeeperFolders: false)
    #expect(limited.rows.tagNames == ["Kyoto", "Kyoto2", "Travel", "Work"])
    #expect(limited.rows.folderTags["Kyoto"]?.images.map(\.lastPathComponent).sorted() == ["b.gif", "c.mov"])
    let nested = try await library.snapshot(from: .folder(root.appendingPathComponent("Travel", isDirectory: true)),
                                            media: .images, byFolder: true)
    #expect(nested.rows.tagNames == ["Kyoto", "Kyoto2", "Night"])
    let flat = try await library.snapshot(in: root)
    #expect(flat.rows.folderTags.isEmpty && flat.rows.tagNames.isEmpty)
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
