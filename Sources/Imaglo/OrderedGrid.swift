import SwiftUI
import GalleryCore

struct OrderedGrid: View {
    let book: OrderBook
    let section: GallerySection
    let actions: ImageActions
    let matches: Set<URL>?
    let filtering: Bool
    let scope: String
    let files: [URL]
    let size: TileSize
    let square: Bool
    var horizontal = false
    let position: ScrollOffset
    let preview: (PreviewTarget) -> Void
    var chatPull: ((PullToRefresh.Phase, CGFloat) -> Void)?
    let allowsPlayback: Bool
    let snapshot: GalleryLoad.Snapshot?
    @Environment(\.undoManager) private var undoManager
    @State private var order: ImageOrder?
    @State private var named: [URL] = []

    private struct Load: Equatable {
        let urls: [URL]
        let byName: Bool
    }

    private func sorted(_ list: ImageOrder) -> [URL] {
        switch book.sort {
        case .manual: list.manual
        case .newest: list.newest
        case .name: named.isEmpty ? list.manual : named
        }
    }

    var body: some View {
        Group {
            if let order {
                let visible = section.visibleFiles(sorted(order), marks: actions.marks, matching: matches)
                if visible.isEmpty {
                    ContentUnavailableView(section.emptyMessage(filtered: matches != nil),
                                           systemImage: section.symbol)
                } else {
                    CollectionGrid(files: visible, size: size, square: square,
                                   horizontal: horizontal, position: position, preview: preview,
                                   actions: actions, canReorder: !filtering && matches == nil,
                                   chatPull: chatPull, allowsPlayback: allowsPlayback, snapshot: snapshot) { next in
                        book.move(next, in: order, undo: undoManager)
                    }
                }
            } else {
                ProgressView()
                    .frame(height: horizontal ? CGFloat(size.rawValue) + 16 : nil)
            }
        }
        .task(id: Load(urls: files, byName: book.sort == .name)) {
            let names = book.sort == .name ? await GalleryQuery.byName(files) : []
            guard !Task.isCancelled else { return }
            let loaded = await book.load(files, scope: scope)
            if !Task.isCancelled {
                named = names
                order = loaded
            }
        }
    }
}
