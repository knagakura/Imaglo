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

    // Measure the rows SwiftUI actually placed. A tall photo further down
    // must not change which rows are considered visible at the top.
    struct Visibility: View {
        let index: Int

        var body: some View {
            GeometryReader { geometry in
                let viewport = geometry.bounds(of: .scrollView(axis: .vertical)) ?? .zero
                let visible = viewport.intersects(CGRect(origin: .zero, size: geometry.size))
                Color.clear.preference(key: Window.self, value: visible
                    ? Window(visible: index..<(index + 1), width: geometry.size.width) : Window())
            }
        }
    }

    private struct Window: Equatable, PreferenceKey {
        var visible = 0..<0
        var width: CGFloat = 0

        static let defaultValue = Window()

        static func reduce(value: inout Window, nextValue: () -> Window) {
            let next = nextValue()
            guard !next.visible.isEmpty else { return }
            if value.visible.isEmpty { value = next; return }
            let start = min(value.visible.lowerBound, next.visible.lowerBound)
            let end = max(value.visible.upperBound, next.visible.upperBound)
            value.visible = start..<end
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
        let rows: [GalleryRowID]
        let columns: Int
        let sort: GallerySort
        let revision: Int
        let matches: Set<URL>?
    }

    func body(content: Content) -> some View {
        let columns = Int(ceil(window.width / CGFloat(size.rawValue))) + 1
        let upcoming = window.ahead(count: rows.count, backwards: backwards).map { rows[$0] }
        let plan = Plan(snapshotID: snapshotID, rows: upcoming.map(\.id),
                        columns: columns, sort: book.sort, revision: marks.revision, matches: matches)
        content.onPreferenceChange(Window.self) { next in
            if next.visible.lowerBound != window.visible.lowerBound {
                backwards = next.visible.lowerBound < window.visible.lowerBound
            }
            window = next
        }
        .task(id: plan, priority: .utility) {
            guard !Task.isCancelled else { return }
            guard let id = plan.snapshotID, !plan.rows.isEmpty else { prefetch.cancel(); return }
            var targets = [URL]()
            for row in upcoming {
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
