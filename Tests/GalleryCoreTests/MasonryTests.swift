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

@Test func incrementalMasonryMatchesFullPlacementAcrossBatchesAndResizes() {
    var width: CGFloat = 1430
    var side: CGFloat = 168
    var ratios = Array(repeating: CGFloat(1), count: 1025)
    var grid = Masonry(width: width, side: side, ratios: ratios)
    for step in 0..<120 {
        if step % 13 == 0 {
            width = [72, 651, 1200, 757.5, 1430][step / 13 % 5]
            side = CGFloat(TileSize.allCases[step / 13 % 5].rawValue)
            grid.resize(width: width, side: side)
        }
        let base = [0, 127, 128, 129, 511, 768, 1024][step % 7]
        for i in [min(base + 200, 1024), min(base + 1, 1024), base, base] {
            let ratio = CGFloat((step * 23 + i * 7) % 31) / 9
            ratios[i] = ratio
            grid.setRatio(ratio, at: i)
        }
        grid.prepare()
        var ends = Array(repeating: CGFloat.zero, count: max(1, Int((width + 8) / (side + 8))))
        let tile = max(1, (width - CGFloat(ends.count - 1) * 8) / CGFloat(ends.count))
        let expected = ratios.map { ratio -> CGRect in
            let col = ends.firstIndex(of: ends.min()!)!
            let rect = CGRect(x: CGFloat(col) * (tile + 8), y: ends[col], width: tile,
                              height: tile * (ratio > 0 ? ratio : 1))
            ends[col] = rect.maxY + 8
            return rect
        }
        #expect(grid.frames == expected)
        #expect(grid.height == expected.map(\.maxY).max())
        let rect = CGRect(x: 0, y: expected[base].minY, width: width, height: 768)
        #expect(grid.visible(in: rect) == expected.indices.filter { expected[$0].intersects(rect) })
    }
}
