import AppKit
import GalleryCore
import Observation

enum GallerySort: String, CaseIterable {
    case manual = "手動順"
    case newest = "新着順"
    case name = "名前順"
}

@MainActor @Observable
final class ImageOrder {
    let scope: String
    private(set) var newest: [URL]
    fileprivate(set) var manual: [URL]
    fileprivate var persisted: [URL]
    fileprivate var writer: Task<Void, Never>?

    fileprivate init(scope: String, files: [URL], restored: [URL]) {
        self.scope = scope
        newest = files
        manual = restored
        persisted = restored
    }

    fileprivate func refresh(_ files: [URL]) {
        guard newest != files else { return }
        newest = files
        manual = ManualOrder.merge(files, saved: manual.map(\.path))
    }
}

@MainActor @Observable
final class OrderBook {
    private let store: OrderStore
    @ObservationIgnored private var lists: [String: ImageOrder] = [:]
    private var failedList: ImageOrder?
    var failure: String?
    var sort: GallerySort = .manual

    init(store: OrderStore = Bundle.main.bundleIdentifier == "local.imaglo.viewer.preview"
         ? OrderStore(directory: URL.applicationSupportDirectory.appending(path: "Imaglo Preview/Orders"))
         : OrderStore.shared) {
        self.store = store
    }

    func load(_ files: [URL], scope: String) async -> ImageOrder {
        if let list = lists[scope] {
            list.refresh(files)
            return list
        }
        let restored = await store.restore(files, scope: scope)
        let list = ImageOrder(scope: scope, files: files, restored: restored)
        if !Task.isCancelled { lists[scope] = list }
        return list
    }

    // Looking ahead must not create or replace an editable list while a drop is being saved.
    func orderedForPrefetch(_ files: [URL], scope: String, sort: GallerySort) async -> [URL] {
        switch sort {
        case .newest: return files
        case .name: return await GalleryQuery.byName(files)
        case .manual:
            if let list = lists[scope], list.newest == files { return list.manual }
            return await store.restore(files, scope: scope)
        }
    }

    func move(_ visible: [URL], in list: ImageOrder, undo: UndoManager?) {
        // Hidden images keep their slots even when all the visible images move.
        let next = ManualOrder.replacingVisible(in: list.manual, with: visible)
        apply(next, sort: .manual, to: list, undo: undo)
    }

    private func apply(_ order: [URL], sort nextSort: GallerySort, to list: ImageOrder, undo: UndoManager?) {
        guard list.manual != order || sort != nextSort else { return }
        let previous = list.manual
        let previousSort = sort
        undo?.registerUndo(withTarget: self) { [weak undo] book in
            let restored = ManualOrder.merge(list.newest, saved: previous.map(\.path))
            book.apply(restored, sort: previousSort, to: list, undo: undo)
        }
        undo?.setActionName("並べ替え")
        list.manual = order
        sort = nextSort
        save(list)
    }

    func retry() {
        guard let list = failedList else { return }
        failure = nil
        save(list)
    }

    private func save(_ list: ImageOrder) {
        guard list.writer == nil else { return }
        list.writer = Task {
            defer { list.writer = nil }
            // An undo or a second drop may arrive while the previous write is in flight.
            while list.manual != list.persisted {
                let next = list.manual
                do {
                    try await store.save(next, scope: list.scope)
                    list.persisted = next
                } catch {
                    if next != list.manual { continue }
                    failedList = list
                    failure = error.localizedDescription
                    return
                }
            }
            if failedList === list {
                failedList = nil
                failure = nil
            }
        }
    }

    func waitForSave(_ list: ImageOrder) async {
        await list.writer?.value
    }
}
