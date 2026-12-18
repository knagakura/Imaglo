import Foundation
import GalleryCore
import Testing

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
    #expect(before.rows.map(\.images).flatMap { $0 } == before.files)
    #expect(before.rows.map { $0.images.map(\.lastPathComponent) } == [["end.gif", "start.png"], ["previous.jpg"]])
    #expect(before.rows.first?.id == .day(midnight))
    try add("next.jpg", tomorrow)
    let after = try await library.snapshot(in: root)
    #expect(after.rows.first?.id == .day(tomorrow))
    #expect(after.rows.dropFirst().map(\.id) == before.rows.map(\.id))
    #expect(after.rows.first?.images.map(\.lastPathComponent) == ["next.jpg"])
    for media in [FolderMedia.videos, .gifs] {
        let filtered = try await library.snapshot(in: root, media: media)
        #expect(filtered.rows.isEmpty)
        #expect(filtered.files.count == 1)
    }
}

@Test func onlyDownloadsHasDayRowsAndOnlyGeneratedImagesHasChatRows() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
    let generated = root.appendingPathComponent("generated", isDirectory: true)
    let library = Library(generatedRoot: generated, downloadsRoot: downloads)
    #expect(library.grouping(in: nil) == nil)
    #expect(library.grouping(in: downloads) == .day)
    #expect(library.grouping(in: generated) == .chat)
    #expect(library.grouping(in: downloads.appendingPathComponent("Downloads")) == nil)
    #expect(library.grouping(in: generated.appendingPathComponent("chat")) == nil)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await library.snapshot(in: downloads)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}
