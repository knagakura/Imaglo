import Foundation
import GalleryCore
import Testing

@Test func allFiveImageMoves() {
    var count = 0
    func visit(_ items: [Int], _ rest: [Int]) {
        for value in rest { visit(items + [value], rest.filter { $0 != value }) }
        guard rest.isEmpty else { return }
        for mask in 1..<32 {
            let chosen = IndexSet(items.indices.filter { mask & (1 << $0) != 0 })
            for boundary in 0...5 {
                let left = items.indices.filter { $0 < boundary && !chosen.contains($0) }
                let right = items.indices.filter { $0 >= boundary && !chosen.contains($0) }
                let expected = (left + Array(chosen) + right).map { items[$0] }
                let result = ManualOrder.move(items, selected: chosen, before: boundary)
                #expect(result == expected)
                count += 1
            }
        }
    }
    visit([], Array(0..<5))
    #expect(count == 22320)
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
