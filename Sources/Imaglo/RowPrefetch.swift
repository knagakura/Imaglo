import GalleryCore
import SwiftUI

/// A horizontal collection only knows about its own row. Warm the leading
/// thumbnails of nearby rows before the vertical LazyVStack creates their views.
struct RowPrefetch: ViewModifier {
    let rows: [GalleryRow]
    let folder: URL
    let library: Library
    let book: OrderBook
    let size: TileSize
    let marks: MarkSnapshot
    let matches: Set<URL>?
    let snapshotID: UUID?
    @State private var prefetch = ThumbnailPrefetch()
    @State private var window = Window()
    @State private var backwards = false

    struct Window: Equatable {
        var visible = 0..<0
        var columns = 0

        init() {}

        init(viewport: CGRect, height: CGFloat, rows: Int, side: Int) {
            guard height > 0, rows > 0, !viewport.isEmpty else { return }
            // Each gallery row has a fixed height and a 16pt gap, except the last.
            let stride = (height + 16) / CGFloat(rows)
            let first = min(rows, max(0, Int(floor(viewport.minY / stride))))
            let end = min(rows, max(first, Int(ceil(viewport.maxY / stride))))
            visible = first..<end
            columns = Int(ceil(viewport.width / CGFloat(side))) + 1
        }

        func ahead(count: Int, backwards: Bool) -> [Int] {
            guard !visible.isEmpty, visible.upperBound <= count else { return [] }
            let length = min(visible.count, 8)
            if backwards && visible.lowerBound > 0 {
                return Array((max(0, visible.lowerBound - length)..<visible.lowerBound).reversed())
            }
            return Array(visible.upperBound..<min(count, visible.upperBound + length))
        }
    }

    private struct Plan: Equatable {
        let snapshotID: UUID?
        let rows: [Int]
        let columns: Int
        let sort: GallerySort
        let revision: Int
        let matches: Set<URL>?
    }

    func body(content: Content) -> some View {
        let count = rows.count
        let plan = Plan(snapshotID: snapshotID, rows: window.ahead(count: count, backwards: backwards),
                        columns: window.columns, sort: book.sort, revision: marks.revision, matches: matches)
        content.onGeometryChange(for: Window.self) { geometry in
            Window(viewport: geometry.bounds(of: .scrollView(axis: .vertical)) ?? .zero,
                   height: geometry.size.height, rows: count, side: size.rawValue)
        } action: { next in
            if next.visible.lowerBound != window.visible.lowerBound {
                backwards = next.visible.lowerBound < window.visible.lowerBound
            }
            window = next
        }
        .task(id: plan, priority: .utility) {
            guard !Task.isCancelled else { return }
            guard let id = plan.snapshotID, !plan.rows.isEmpty else { prefetch.cancel(); return }
            var targets = [URL]()
            for index in plan.rows {
                let row = rows[index]
                let scope = row.id.orderScope(in: folder, library: library)
                let ordered = await book.orderedForPrefetch(row.images, scope: scope, sort: plan.sort)
                guard !Task.isCancelled else { return }
                let leading = ordered.lazy.filter {
                    marks.flags[$0]?.contains(.hidden) != true && matches?.contains($0) != false
                }.prefix(plan.columns)
                targets.append(contentsOf: leading.prefix(ThumbnailPrefetch.limit - targets.count))
                if targets.count == ThumbnailPrefetch.limit { break }
            }
            prefetch.update(targets[...], snapshotID: id)
        }
        .onDisappear { prefetch.cancel() }
    }
}
