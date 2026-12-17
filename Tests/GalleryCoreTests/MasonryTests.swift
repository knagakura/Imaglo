import CoreGraphics
import GalleryCore
import Testing

@Test func masonryFillsShortColumn() {
    let grid = Masonry(width: 208, side: 100, ratios: [2, 0.5, 1, 1])
    #expect(grid.frames[0].height == 200)
    #expect(grid.frames[2].origin == CGPoint(x: 108, y: 58))
    #expect(grid.height == 266)
    #expect(grid.visible(in: CGRect(x: 0, y: 170, width: 208, height: 10)) == [0, 3])
}

@Test func visibleFramesMatchFullScan() {
    for width: CGFloat in [65, 380, 900] {
        let grid = Masonry(width: width, side: 128, ratios: (1...300).map { CGFloat($0 % 9 + 1) / 4 })
        for y in stride(from: CGFloat.zero, to: grid.height, by: 300) {
            let rect = CGRect(x: 0, y: y, width: width, height: 450)
            let expected = grid.frames.indices.filter { grid.frames[$0].intersects(rect) }
            #expect(grid.visible(in: rect) == expected)
        }
    }
}
