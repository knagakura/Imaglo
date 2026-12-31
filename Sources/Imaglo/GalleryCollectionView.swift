import AppKit
import GalleryCore

// Release the original events to NSCollectionView for drags, modified clicks and previews.
final class VideoClick: NSGestureRecognizer {
    private var pressed: ImageRequest?
    private var start = CGPoint.zero

    override func reset() {
        pressed = nil
        super.reset()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        pressed = nil
        guard event.clickCount == 1,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let grid = view as? GalleryCollectionView,
              !grid.isTileButton(event),
              let path = grid.indexPathForItem(at: grid.convert(event.locationInWindow, from: nil)),
              let tile = grid.item(at: path) as? Tile, let request = tile.videoRequest else {
            state = .failed
            return
        }
        pressed = request
        start = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        let point = event.locationInWindow
        if max(abs(point.x - start.x), abs(point.y - start.y)) >= 4 {
            pressed = nil
            state = .failed
        }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        guard let pressed, let grid = view as? GalleryCollectionView else { return }
        self.pressed = nil
        state = .ended
        grid.clickVideo(pressed, at: grid.convert(event.locationInWindow, from: nil))
    }
}

final class GalleryCollectionView: NSCollectionView {
    private var drag: (number: Int, indices: IndexSet)?
    private let insertionLine = CALayer()
    private var lastPress: (path: IndexPath, selection: Set<IndexPath>)?
    // The endpoint changes on every Shift-click. The anchor follows its file across reorders.
    private var rangeAnchor: URL?

    func isTileButton(_ event: NSEvent) -> Bool {
        hitTest(superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) is TileButton
    }

    func actions(for tile: Tile) -> ImageActions? {
        guard let path = indexPath(for: tile), currentTile(at: path) === tile else { return nil }
        return (dataSource as? CollectionGrid.Source)?.model.actions
    }

    override func layout() {
        super.layout()
        (dataSource as? CollectionGrid.Source)?.finishThumbnailTransfer()
    }

    func beginReorder(number: Int, indices: IndexSet) {
        endReorder()
        guard (dataSource as? CollectionGrid.Source)?.model.canReorder != false else { return }
        drag = (number, indices)
    }

    func endReorder(number: Int? = nil) {
        if let number, number != drag?.number { return }
        drag = nil
        lastPress = nil
        insertionLine.removeFromSuperlayer()
    }

    private func target(at point: CGPoint) -> (index: Int, line: CGRect)? {
        guard visibleRect.contains(point) else { return nil }
        // Prefer the cell under the pointer, including the nearest edge in a gutter.
        var nearest: (distance: CGFloat, index: Int, line: CGRect)?
        for item in visibleItems() {
            guard let index = indexPath(for: item)?.item else { continue }
            let frame = item.view.frame
            let dx = max(0, frame.minX - point.x, point.x - frame.maxX)
            let dy = max(0, frame.minY - point.y, point.y - frame.maxY)
            let distance = dx * dx + dy * dy
            if let nearest, nearest.distance <= distance { continue }
            let after = point.x >= frame.midX
            let x = after ? frame.maxX - 3 : frame.minX
            nearest = (distance, index + (after ? 1 : 0),
                       CGRect(x: x, y: frame.minY, width: 3, height: frame.height))
        }
        guard let nearest else { return nil }
        return (nearest.index, nearest.line)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard drag?.number == sender.draggingSequenceNumber else { return [] }
        if let event = NSApp.currentEvent, event.type == .leftMouseDragged,
           event.window === window { autoscroll(with: event) }
        guard let target = target(at: convert(sender.draggingLocation, from: nil)) else {
            insertionLine.removeFromSuperlayer()
            return []
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        insertionLine.backgroundColor = NSColor.controlAccentColor.cgColor
        insertionLine.frame = target.line
        insertionLine.zPosition = 1
        if insertionLine.superlayer == nil { layer?.addSublayer(insertionLine) }
        CATransaction.commit()
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender, sender.draggingSequenceNumber != drag?.number { return }
        insertionLine.removeFromSuperlayer()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        drag?.number == sender.draggingSequenceNumber
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        finishReorder(number: sender.draggingSequenceNumber, at: convert(sender.draggingLocation, from: nil))
    }

    func finishReorder(number: Int, at point: CGPoint) -> Bool {
        guard let drag, drag.number == number else { return false }
        defer { endReorder() }
        guard let target = target(at: point), let source = dataSource as? CollectionGrid.Source,
              source.model.canReorder else { return false }
        let files = source.model.files
        let result = ManualOrder.move(files, selected: drag.indices, before: target.index)
        if result != files { source.model.commit(result) }
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        lastPress = nil
        if drag != nil {
            endReorder()
        } else if !selectionIndexPaths.isEmpty {
            rangeAnchor = nil
            deselectAll(sender)
        } else {
            (dataSource as? CollectionGrid.Source)?.model.actions.exitShuffle?()
        }
    }

    private func currentTile(at path: IndexPath) -> Tile? {
        guard drag == nil, let source = dataSource as? CollectionGrid.Source,
              source.model.files.indices.contains(path.item),
              let tile = item(at: path) as? Tile, let url = tile.url,
              url == source.model.files[path.item] else { return nil }
        return tile
    }

    fileprivate func clickVideo(_ pressed: ImageRequest, at point: CGPoint) {
        guard let path = indexPathForItem(at: point),
              let tile = currentTile(at: path), tile.videoRequest == pressed else { return }
        window?.makeFirstResponder(self)
        lastPress = (path, selectionIndexPaths)
        rangeAnchor = pressed.url
        selectionIndexPaths = [path]
        tile.toggleVideo()
    }

    @discardableResult
    func preview(at path: IndexPath) -> Bool {
        guard let source = dataSource as? CollectionGrid.Source,
              let tile = currentTile(at: path), let url = tile.url else { return false }
        source.model.preview(PreviewTarget(url: url, movie: tile.detachMovie(), grid: self, index: path.item))
        return true
    }

    private func selectRange(to path: IndexPath, adding: Bool) {
        guard let files = displayedFiles, currentTile(at: path) != nil else { return }
        let selected = selectionIndexPaths
        let anchor = selected.first { files.indices.contains($0.item) && files[$0.item] == rangeAnchor }
            ?? (selected.count == 1 ? selected.first : nil) ?? path
        guard files.indices.contains(anchor.item) else { return }
        let range = min(anchor.item, path.item)...max(anchor.item, path.item)
        var next = adding ? selected : Set<IndexPath>()
        next.reserveCapacity(range.count)
        for index in range { next.insert(IndexPath(item: index, section: path.section)) }
        window?.makeFirstResponder(self)
        rangeAnchor = files[anchor.item]
        lastPress = (path, selected)
        selectionIndexPaths = next
    }

    override func mouseDown(with event: NSEvent) {
        let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.contains(.shift), flags.isDisjoint(with: [.control, .option]), let path {
            if !isTileButton(event) { selectRange(to: path, adding: flags.contains(.command)) }
            return
        }
        if event.clickCount == 2, flags.isEmpty,
           let path, currentTile(at: path) != nil {
            // The first click may already have collapsed a multiple selection.
            if let lastPress, lastPress.path == path, lastPress.selection.contains(path),
               lastPress.selection.count > 1, selectionIndexPaths == [path] {
                selectionIndexPaths = lastPress.selection
            }
            if preview(at: path) { return }
        }
        rangeAnchor = path.flatMap { currentTile(at: $0)?.url }
        lastPress = path.map { ($0, selectionIndexPaths) }
        super.mouseDown(with: event)
    }

    private var primarySelection: IndexPath? {
        if let path = lastPress?.path, selectionIndexPaths.contains(path) { return path }
        return selectionIndexPaths.min()
    }

    var displayedFiles: [URL]? { (dataSource as? CollectionGrid.Source)?.model.files }

    var selectedFiles: [URL] {
        guard let files = displayedFiles else { return [] }
        return selectionIndexPaths.sorted().compactMap { files.indices.contains($0.item) ? files[$0.item] : nil }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let source = dataSource as? CollectionGrid.Source,
              let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)),
              let tile = item(at: path) as? Tile, source.model.files.indices.contains(path.item),
              tile.url == source.model.files[path.item] else { return nil }
        window?.makeFirstResponder(self)
        if !selectionIndexPaths.contains(path) {
            rangeAnchor = tile.url
            selectionIndexPaths = [path]
        }
        let menu = NSMenu()
        for command in source.model.actions.commands(for: selectedFiles) {
            let item = menu.addItem(withTitle: command.title, action: #selector(runCommand(_:)), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
            item.representedObject = command
        }
        return menu
    }

    @objc private func runCommand(_ item: NSMenuItem) {
        (item.representedObject as? ImageCommand)?.perform()
    }

    @objc func copy(_ sender: Any?) {
        (dataSource as? CollectionGrid.Source)?.model.actions.transfer?.copy(selectedFiles)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            cancelOperation(self)
        } else if event.charactersIgnoringModifiers == "f",
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  let source = dataSource as? CollectionGrid.Source, !selectionIndexPaths.isEmpty {
            if !event.isARepeat { source.model.actions.mark(.favorite, selectedFiles) }
        } else if event.charactersIgnoringModifiers == " ",
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  let path = primarySelection, preview(at: path) {
            return
        } else {
            super.keyDown(with: event)
        }
    }
}
