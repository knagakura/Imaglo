import Foundation
import GalleryCore
import Testing

@Test func folderDepthGroupsOrStopsAtTheRequestedBoundaryForEveryFormat() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let library = Library(generatedRoot: root.appendingPathComponent("Generated"),
                          downloadsRoot: root.appendingPathComponent("Downloads"))
    var parent = library.downloadsRoot
    for index in 0...11 {
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        for ext in ["jpg", "gif", "mov"] {
            try Data().write(to: parent.appendingPathComponent("\(index).\(ext)"))
        }
        parent.appendPathComponent("child", isDirectory: true)
    }
    for media in [FolderMedia.images, .gifs, .videos] {
        for depth: Int? in [0, 1, 2, 10, nil] {
            let source = MediaSource.folder(library.downloadsRoot)
            let result = try await library.snapshot(from: source, media: media, byFolder: true,
                                                    maxFolderDepth: depth, includeDeeperFolders: false)
            let last = depth ?? 11
            #expect(result.rows.folders.count == last + 1)
            #expect(result.files.count == (last + 1) * (media == .images ? 3 : 1))
            #expect(Set(result.files.map { $0.deletingPathExtension().lastPathComponent }) == Set((0...last).map(String.init)))
            let folded = try await library.snapshot(from: source, media: media, byFolder: true, maxFolderDepth: depth)
            #expect(folded.rows.folders.count == last + 1)
            #expect(folded.files.count == 12 * (media == .images ? 3 : 1))
            #expect(folded.rows.folders.flatMap(\.images).count == folded.files.count)
            #expect(Set(folded.rows.folders.flatMap(\.images)) == Set(folded.files))
            for row in folded.rows.folders {
                guard case .folder(let directory, let format, let grouped) = row.id else {
                    Issue.record("Expected a folder row")
                    continue
                }
                let level = directory.pathComponents.count - library.downloadsRoot.pathComponents.count
                #expect(format == media && level <= last)
                #expect(grouped == (depth == level))
                let deepest = grouped ? 11 : level
                #expect(Set(row.images.map { $0.deletingPathExtension().lastPathComponent }) ==
                        Set((level...deepest).map(String.init)))
            }
        }
    }
    let chat = library.generatedRoot.appendingPathComponent("chat", isDirectory: true)
    try fm.createDirectory(at: chat, withIntermediateDirectories: true)
    try Data().write(to: chat.appendingPathComponent("chat.mov"))
    let direct = try await library.snapshot(from: .combined, media: .videos, byFolder: true,
                                            maxFolderDepth: 0, includeDeeperFolders: false)
    #expect(direct.files.map(\.lastPathComponent) == ["0.mov"])
    let grouped = try await library.snapshot(from: .combined, media: .videos, byFolder: true, maxFolderDepth: 0)
    #expect(grouped.rows.folders.count == 2 && grouped.files.count == 13)
    let chatRow = try #require(grouped.rows.folders.first {
        $0.id == .folder(library.generatedRoot.standardizedFileURL, media: .videos, includesDescendants: true)
    })
    #expect(chatRow.images.map(\.lastPathComponent) == ["chat.mov"])
    let normal = try await library.snapshot(from: .combined, media: .videos, maxFolderDepth: 0)
    #expect(Set(normal.files.map(\.lastPathComponent)) == ["chat.mov", "0.mov"])
}

@Test func downloadsFolderRowsGroupMixedMediaByActualParentOnlyWhenRequested() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
    let library = Library(generatedRoot: root.appendingPathComponent("Generated"), downloadsRoot: downloads)
    let names = ["Downloads/top.png", "Downloads/top.mov", "Downloads/A/Photos/one.JPG",
                 "Downloads/B/Photos/one.jpg", "Downloads/A/Photos/two.GIF", "Downloads/A/Photos/three.mp4",
                 "Downloads/.hidden/hide.png", "Downloads/ignore.app/icon.png", "Downloads/notes.txt",
                 "Downloads/B/.other.gif", "Generated/chat/extra.gif", "Generated/chat/movie.mov"]
    for (index, name) in names.enumerated() {
        let url = root.appendingPathComponent(name)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: Double(1700000000 + index))],
                             ofItemAtPath: url.path)
    }
    try fm.createSymbolicLink(at: downloads.appendingPathComponent("loop"), withDestinationURL: downloads)
    try fm.createSymbolicLink(at: downloads.appendingPathComponent("outside"), withDestinationURL: library.generatedRoot)
    try fm.createSymbolicLink(at: downloads.appendingPathComponent("copy.gif"),
                              withDestinationURL: library.generatedRoot.appendingPathComponent("chat/extra.gif"))

    let mixed = try await library.snapshot(from: .folder(downloads), media: .images, byFolder: true)
    #expect(mixed.files.map(\.lastPathComponent) == ["three.mp4", "two.GIF", "one.jpg", "one.JPG", "top.mov", "top.png"])
    #expect(mixed.rows.folders.map { $0.images.map(\.lastPathComponent) } ==
            [["three.mp4", "two.GIF", "one.JPG"], ["one.jpg"], ["top.mov", "top.png"]])
    #expect(Set(mixed.rows.folders.map(\.id)).count == 3)
    #expect(mixed.rows.days.isEmpty && mixed.rows.chats.isEmpty)
    #expect(mixed.modified.count == 6)
    let grouped = try await library.snapshot(from: .folder(downloads), media: .images, byFolder: true,
                                             maxFolderDepth: 1)
    #expect(grouped.files == mixed.files && grouped.modified == mixed.modified)
    #expect(grouped.rows.folders.map(\.images) == mixed.rows.folders.map(\.images))
    #expect(grouped.rows.folders.map(\.id) == [
        .folder(downloads.appendingPathComponent("A", isDirectory: true), media: .images, includesDescendants: true),
        .folder(downloads.appendingPathComponent("B", isDirectory: true), media: .images, includesDescendants: true),
        .folder(downloads, media: .images)
    ])
    let flat = try await library.snapshot(in: downloads)
    #expect(flat.rows.folders.isEmpty && flat.files.map(\.lastPathComponent) == ["top.png"])
    let gifs = try await library.snapshot(from: .folder(downloads), media: .gifs, byFolder: true)
    #expect(gifs.files.map(\.lastPathComponent) == ["two.GIF"])
    #expect(gifs.rows.folders.count == 1 && gifs.rows.folders.first?.id != mixed.rows.folders.first?.id)
    let videos = try await library.snapshot(from: .combined, media: .videos, byFolder: true)
    #expect(videos.rows.folders.map { $0.images.map(\.lastPathComponent) } == [["movie.mov"], ["three.mp4"], ["top.mov"]])
    let album = downloads.appendingPathComponent("A", isDirectory: true)
    let ordinary = try await library.snapshot(in: album)
    #expect(ordinary.files.isEmpty && ordinary.rows.isEmpty)
    let nested = try await library.snapshot(from: .folder(album), media: .images, byFolder: true)
    #expect(nested.files == mixed.rows.folders.first?.images)
    #expect(nested.rows.folders.map(\.id) == [.folder(album.appendingPathComponent("Photos", isDirectory: true), media: .images)])
    let folded = try await library.snapshot(from: .folder(album), media: .images, byFolder: true, maxFolderDepth: 0)
    #expect(folded.rows.folders.map(\.id) == [.folder(album, media: .images, includesDescendants: true)])
    #expect(folded.files == nested.files)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await library.snapshot(from: .folder(album), media: .images, byFolder: true)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}

@Test(arguments: [
    ("Asia/Tokyo", "2025-12-30T15:00:00Z", "2025-12-31T15:00:00Z"),
    ("America/New_York", "2025-03-09T05:00:00Z", "2025-03-10T04:00:00Z"),
    ("America/New_York", "2025-11-02T04:00:00Z", "2025-11-03T05:00:00Z")
])
func downloadRowsRespectLocalMidnightAndKeepNewFilesFirst(zone: String, start: String, next: String) async throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: zone))
    let midnight = try Date(start, strategy: .iso8601)
    let tomorrow = try Date(next, strategy: .iso8601)
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root.appendingPathComponent("nested"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let library = Library(downloadsRoot: root, calendar: calendar)
    func add(_ name: String, _ date: Date) throws {
        let url = root.appendingPathComponent(name)
        try Data().write(to: url)
        try fm.setAttributes([.creationDate: date], ofItemAtPath: url.path)
    }
    try add("previous.jpg", midnight.addingTimeInterval(-1))
    try add("start.png", midnight)
    try add("end.gif", tomorrow.addingTimeInterval(-1))
    try add("nested/not-a-chat.png", tomorrow)
    try add(".hidden.png", tomorrow)
    try add("movie.mp4", tomorrow)
    let before = try await library.snapshot(in: root)
    #expect(before.rows.days.flatMap(\.images) == before.files)
    #expect(before.rows.days.map { $0.images.map(\.lastPathComponent) } == [["end.gif", "start.png"], ["previous.jpg"]])
    #expect(before.rows.days.first?.id == .day(midnight))
    #expect(before.rows.chats.isEmpty)
    try add("next.jpg", tomorrow)
    let after = try await library.snapshot(in: root)
    #expect(after.rows.days.first?.id == .day(tomorrow))
    #expect(after.rows.days.dropFirst().map(\.id) == before.rows.days.map(\.id))
    #expect(after.rows.days.first?.images.map(\.lastPathComponent) == ["next.jpg"])
    let regular = try await Library(calendar: calendar).snapshot(in: root)
    #expect(regular.rows.days.map(\.id) == after.rows.days.map(\.id))
    #expect(regular.rows.days.map(\.images) == after.rows.days.map(\.images))
    #expect(regular.rows.chats.isEmpty)
    for media in [FolderMedia.videos, .gifs] {
        let filtered = try await library.snapshot(in: root, media: media)
        #expect(filtered.rows.isEmpty)
        #expect(filtered.files.count == 1)
    }
}

@Test func onlyTheConfiguredRootsGetSpecialHandling() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
    let generated = root.appendingPathComponent("generated", isDirectory: true)
    let library = Library(generatedRoot: generated, downloadsRoot: downloads)
    #expect(!library.isDownloads(nil))
    #expect(library.isDownloads(downloads))
    #expect(library.supportsChats(in: generated))
    #expect(!library.isDownloads(downloads.appendingPathComponent("Downloads")))
    #expect(!library.supportsChats(in: generated.appendingPathComponent("chat")))
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await library.snapshot(in: downloads)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}
