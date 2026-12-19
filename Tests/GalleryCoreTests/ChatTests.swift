import Foundation
import GalleryCore
import Testing

@Test func groupsOnlyDirectChildren() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    for name in ["10", "2", ".hidden", "empty", "empty/nested"] {
        try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    for name in ["root.png", "10/a.png", "2/10.png", "2/2.jpg", ".hidden/b.png", "empty/nested/c.png"] {
        try Data().write(to: root.appendingPathComponent(name))
    }
    try fm.createSymbolicLink(at: root.appendingPathComponent("alias"),
                              withDestinationURL: root.appendingPathComponent("2"))
    let library = Library(generatedRoot: root)
    #expect(library.supportsChats(in: root))
    #expect(!library.supportsChats(in: root.appendingPathComponent("2")))
    let direct = try await library.images(in: root)
    let rows = try await library.chats(in: root, direct: direct)
    #expect(rows.map { $0.id.lastPathComponent } == [root.lastPathComponent, "2", "10"])
    #expect(rows.map { $0.images.map(\.lastPathComponent) } == [["root.png"], ["2.jpg", "10.png"], ["a.png"]])
    let children = try await library.chats(in: root, direct: [])
    #expect(children.count == 2)
}

@Test func ordinaryFoldersNeverStartChatScan() async throws {
    let library = Library()
    #expect(!library.supportsChats(in: .downloadsDirectory))
    let other = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("generated_images")
    #expect(!library.supportsChats(in: other))
    let rows = try await library.chats(in: other, direct: [other.appendingPathComponent("a.png")])
    #expect(rows.isEmpty)
}

@Test func cancelledChatScanStopsBeforeReading() async {
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await Library().chats(in: URL(fileURLWithPath: "/tmp/imaglo-missing"), direct: [])
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func generatedSnapshotMergesChatsByCreationTime() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    for dir in ["a", "z"] {
        try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    for (index, name) in ["z/old.png", "direct.jpg", "a/middle.png", "z/new.png"].enumerated() {
        let url = root.appendingPathComponent(name)
        try Data().write(to: url)
        let day = index == 0 ? 0 : 86400
        try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: Double(1700000000 + day + index))],
                             ofItemAtPath: url.path)
    }
    let result = try await Library(generatedRoot: root, calendar: calendar).snapshot(in: root)
    #expect(result.files.map(\.lastPathComponent) == ["new.png", "middle.png", "direct.jpg", "old.png"])
    #expect(result.rows.chats.map { $0.images.map(\.lastPathComponent) } == [["new.png","old.png"],["middle.png"],["direct.jpg"]])
    #expect(result.rows.days.map { $0.images.map(\.lastPathComponent) } == [["new.png","middle.png","direct.jpg"],["old.png"]])
    #expect(result.rows.days.flatMap(\.images) == result.files)
    let normal = try await Library().snapshot(in: root)
    #expect(normal.rows.chats.isEmpty)
    #expect(normal.rows.days.flatMap(\.images) == normal.files)
    #expect(normal.files.map(\.lastPathComponent) == ["direct.jpg"])
}
