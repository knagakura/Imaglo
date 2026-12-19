import AppKit
import GalleryCore
import Testing
@testable import Imaglo

@Test @MainActor func dayRowsSaveOrdersIndependentlyOfOtherDaysAndTheFolder() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = OrderStore(directory: root)
    let book = OrderBook(store: store)
    let files = (0...2).map { root.appendingPathComponent("\($0).png") }
    let day = Date(timeIntervalSince1970: 1735689600)
    let library = Library(downloadsRoot: root)
    let scope = GalleryRowID.day(day).orderScope(in: root, library: library)
    #expect(scope == "downloads:day:1735689600")
    let list = await book.load(files, scope: scope)
    book.move(files.reversed(), in: list, undo: nil)
    await book.waitForSave(list)
    let newFile = root.appendingPathComponent("new.png")
    let restored = await store.restore([newFile] + files, scope: scope)
    #expect(restored == [newFile] + files.reversed())
    let nextDay = GalleryRowID.day(day.addingTimeInterval(86400)).orderScope(in: root, library: library)
    #expect(await store.restore(files, scope: nextDay) == files)
    #expect(await store.restore(files, scope: GallerySection.folder.orderScope(folder: root)) == files)
    #expect(GalleryRowID.chat(root).orderScope(in: root, library: library) == "chat:" + root.path)
    let folders = [root, root.appendingPathComponent("A"), root.appendingPathComponent("B"), library.generatedRoot]
    let scopes = folders.map { GalleryRowID.day(day).orderScope(in: $0, library: library) }
    #expect(Set(scopes).count == folders.count)
    try await store.save(files.reversed(), scope: scopes[1])
    #expect(await store.restore(files, scope: scopes[2]) == files)
}

@Test @MainActor func undoRedoReconcilesNewAndMissingImages() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = OrderStore(directory: root)
    let book = OrderBook(store: store)
    let undo = UndoManager()
    undo.groupsByEvent = false
    let f = (0...5).map { root.appendingPathComponent("\($0).png") }
    let order = await book.load(Array(f.prefix(5)), scope: "folder")
    book.sort = .newest
    undo.beginUndoGrouping()
    book.move([f[0], f[2], f[4], f[1], f[3]], in: order, undo: undo)
    undo.endUndoGrouping()
    #expect(book.sort == .manual)
    let refreshed = [f[5]] + f.prefix(5)
    let reloaded = await book.load(Array(refreshed), scope: "folder")
    #expect(reloaded === order)
    undo.undo()
    #expect(order.manual == Array(refreshed))
    #expect(book.sort == .newest)
    let remaining = refreshed.filter { $0 != f[3] }
    _ = await book.load(remaining, scope: "folder")
    undo.redo()
    #expect(order.manual == [f[5], f[0], f[2], f[4], f[1]])
    await book.waitForSave(order)
    #expect(await store.restore(remaining, scope: "folder") == order.manual)
    #expect(await store.restore(remaining, scope: "chat") == remaining)
}

@Test @MainActor func rapidMovesKeepUnlistedSlotsAndRetryFailedWrites() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data().write(to: root)
    let store = OrderStore(directory: root)
    let book = OrderBook(store: store)
    let f = (0..<4).map { root.appendingPathComponent("\($0).png") }
    let list = await book.load(f, scope: "list")
    book.move([f[2], f[0], f[3]], in: list, undo: nil)
    book.move([f[3], f[0], f[2]], in: list, undo: nil)
    await book.waitForSave(list)
    #expect(book.failure != nil)
    #expect(list.manual == [f[3], f[1], f[0], f[2]])
    try FileManager.default.removeItem(at: root)
    book.retry()
    await book.waitForSave(list)
    #expect(book.failure == nil)
    #expect(await store.restore(f, scope: "list") == list.manual)
}
