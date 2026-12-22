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
    var row: (id: GalleryRowID, folder: URL)?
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
        let visible = section.visibleFiles(order.map(sorted) ?? files, marks: actions.marks, matching: matches)
        Group {
            if let row {
                VStack(alignment: .leading) {
                    GalleryRowHeader(id: row.id, folder: row.folder, count: visible.count)
                        .padding(.horizontal, 12)
                    content(visible)
                }
            } else {
                content(visible)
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

    @ViewBuilder private func content(_ visible: [URL]) -> some View {
        if let order {
            if visible.isEmpty {
                ContentUnavailableView(section.emptyMessage(filtered: matches != nil),
                                       systemImage: section.symbol)
            } else {
                CollectionGrid(files: visible, size: size, square: square,
                               horizontal: row != nil, position: position, preview: preview,
                               actions: actions, canReorder: !filtering && matches == nil,
                               chatPull: chatPull, allowsPlayback: allowsPlayback, snapshot: snapshot) { next in
                    book.move(next, in: order, undo: undoManager)
                }
            }
        } else {
            ProgressView()
                .frame(height: row != nil ? CGFloat(size.rawValue) + 16 : nil)
        }
    }
}
