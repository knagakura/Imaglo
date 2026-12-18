import Foundation
import GalleryCore
import Testing

@Test func mediaViewsRespectFolderBoundariesAndRefreshInCreationOrder() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root.appendingPathComponent("chat/deeper"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: root.appendingPathComponent("folder.mov"), withIntermediateDirectories: true)
    let names = ["A.gif", "B.JPG", "C.GIF", "D.mov", "E.MP4", "F.m4v", "audio.m4a",
                 "notes.txt", ".hidden.gif", ".hidden.mov", "chat/G.gif", "chat/H.mov", "chat/deeper/I.mov"]
    for (index, name) in names.enumerated() {
        let file = root.appendingPathComponent(name)
        try Data().write(to: file)
        try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: Double(1700000000 + index))],
                             ofItemAtPath: file.path)
    }
    let normal = Library()
    let generated = Library(generatedRoot: root)
    let images = try await normal.snapshot(in: root)
    #expect(images.files.map(\.lastPathComponent) == ["C.GIF", "B.JPG", "A.gif"])
    let gifs = try await normal.snapshot(in: root, media: .gifs)
    #expect(gifs.files.map(\.lastPathComponent) == ["C.GIF", "A.gif"])
    let videos = try await normal.snapshot(in: root, media: .videos)
    #expect(videos.files.map(\.lastPathComponent) == ["F.m4v", "E.MP4", "D.mov"])
    let chatMovies = try await generated.snapshot(in: root, media: .videos)
    #expect(chatMovies.files.map(\.lastPathComponent) == ["H.mov", "F.m4v", "E.MP4", "D.mov"])
    #expect(chatMovies.rows.isEmpty)
    let chatGIFs = try await generated.snapshot(in: root, media: .gifs)
    #expect(chatGIFs.files.map(\.lastPathComponent) == ["G.gif", "C.GIF", "A.gif"])
    try Data().write(to: root.appendingPathComponent("added.mp4"))
    let updated = try await normal.snapshot(in: root, media: .videos)
    #expect(updated.files.map(\.lastPathComponent) == ["added.mp4", "F.m4v", "E.MP4", "D.mov"])
}

@Test func combinedMediaMergesBothRootsByDateWithoutSearchingUnrelatedFolders() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let downloads = root.appendingPathComponent("downloads", isDirectory: true)
    let generated = root.appendingPathComponent("generated", isDirectory: true)
    let library = Library(generatedRoot: generated, downloadsRoot: downloads)
    try fm.createDirectory(at: downloads.appendingPathComponent("nested"), withIntermediateDirectories: true)
    func add(_ path: String, _ time: Int) throws {
        let url = root.appendingPathComponent(path)
        try Data().write(to: url)
        try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: Double(1700000000 + time))],
                             ofItemAtPath: url.path)
    }
    try add("downloads/old.mov", 1)
    try add("downloads/nested/extra.mp4", 2)
    let single = try await library.snapshot(from: .combined, media: .videos)
    #expect(single.files.map(\.lastPathComponent) == ["old.mov"])
    await #expect(throws: CocoaError.self) {
        try await library.snapshot(from: .folder(generated), media: .videos)
    }
    try fm.createDirectory(at: generated.appendingPathComponent("chat"), withIntermediateDirectories: true)
    try add("generated/chat/movie.mp4", 3)
    try add("generated/clip.gif", 4)
    try add("downloads/other.GIF", 5)
    try add("downloads/recent.m4v", 6)
    let videos = try await library.snapshot(from: .combined, media: .videos)
    #expect(videos.files.map(\.lastPathComponent) == ["recent.m4v", "movie.mp4", "old.mov"])
    #expect(videos.rows.isEmpty)
    let gifs = try await library.snapshot(from: .combined, media: .gifs)
    #expect(gifs.files.map(\.lastPathComponent) == ["other.GIF", "clip.gif"])
    let overlap = Library(generatedRoot: generated, downloadsRoot: generated.appendingPathComponent("chat"))
    let unique = try await overlap.snapshot(from: .combined, media: .videos)
    #expect(unique.files.map(\.lastPathComponent) == ["movie.mp4"])
}
