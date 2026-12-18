import Foundation
import GalleryCore
import Testing

@Test(arguments: [5, 6])
func allImageMoves(size: Int) {
    var count = 0
    func visit(_ items: [Int], _ rest: [Int]) {
        for value in rest { visit(items + [value], rest.filter { $0 != value }) }
        guard rest.isEmpty else { return }
        for mask in 1..<(1 << size) {
            let chosen = IndexSet(items.indices.filter { mask & (1 << $0) != 0 })
            for boundary in 0...size {
                let left = items.indices.filter { $0 < boundary && !chosen.contains($0) }
                let right = items.indices.filter { $0 >= boundary && !chosen.contains($0) }
                let expected = (left + Array(chosen) + right).map { items[$0] }
                let result = ManualOrder.move(items, selected: chosen, before: boundary)
                #expect(result == expected)
                count += 1
            }
        }
    }
    visit([], Array(0..<size))
    #expect(count == (size == 5 ? 22_320 : 317_520))
}

@Test func restoreKeepsNewArrivalsFirstAndDropsRemovedFiles() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = ["a", "b", "c", "d", "e", "f"].map { root.appendingPathComponent($0 + ".png") }
    let store = OrderStore(directory: root)
    let original = [files[3], files[0], files[2], files[1]]
    try await store.save(original, scope: "folder")
    try await store.save(Array(original.reversed()), scope: "chat")
    let refreshed = [files[5], files[4], files[3], files[2], files[0]]
    let restored = await store.restore(refreshed, scope: "folder")
    #expect(restored == [files[5], files[4], files[3], files[0], files[2]])
    let next = ManualOrder.move(restored, selected: [0, 3], before: 5)
    try await store.save(next, scope: "folder")
    let reopened = OrderStore(directory: root)
    #expect(await reopened.restore(refreshed, scope: "folder") == [files[4], files[3], files[2], files[5], files[0]])
    #expect(await reopened.restore(refreshed, scope: "chat") == [files[5], files[4], files[2], files[0], files[3]])
}

@Test func orderSurvivesRefreshAndIsScoped() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = ["d","c","b","a"].map { root.appendingPathComponent($0) }
    try await OrderStore(directory: root).save([files[3],files[1],files[2]], scope: "folder")
    let store = OrderStore(directory: root)
    let restored = await store.restore(files, scope: "folder")
    #expect(restored == [files[0],files[3],files[1],files[2]])
    let other = await store.restore(files, scope: "chat")
    #expect(other == files)
}
