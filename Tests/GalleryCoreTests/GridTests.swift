import Foundation
import Testing
import GalleryCore

@Test func widthsSurviveResize() {
    let sizes = TileSize.allCases
    #expect(sizes.count == 5)
    let original = sizes.map { $0.side(available: 800) }
    #expect(original == original.sorted())
    #expect(Set(original).count == 5)
    for size in sizes {
        #expect(size.side(available: 75) == 75)
        #expect(size.side(available: 0) == 1)
    }
    #expect(sizes.map { $0.side(available: 800) } == original)
}

@Test func rejectsLateAndCancelledResults() {
    let first = ImageRequest(URL(fileURLWithPath: "/tmp/a.png"))
    let second = ImageRequest(URL(fileURLWithPath: "/tmp/b.png"))
    let again = ImageRequest(first.url)
    #expect(!second.accepts(first, cancelled: false))
    #expect(!again.accepts(first, cancelled: false))
    #expect(!again.accepts(again, cancelled: true))
    #expect(again.accepts(again, cancelled: false))
}
