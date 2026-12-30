import AppKit

/// Reserve quick swipes for scrolling. Failing the gesture gives the original
/// mouse events back to NSCollectionView for selection and native file drags.
class ChatRowPan: NSGestureRecognizer {
    private var pressTime: TimeInterval = 0
    private var lastPoint = CGPoint.zero
    private var horizontal = false
    private var pull: ((PullToRefresh.Phase, CGFloat) -> Void)?

    override func reset() {
        pull?(.cancelled, 0)
        pull = nil
        super.reset()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard event.clickCount == 1,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let grid = view as? GalleryCollectionView, !grid.isTileButton(event) else {
            state = .failed
            return
        }
        lastPoint = event.locationInWindow
        pressTime = event.timestamp
        if let path = grid.indexPathForItem(at: grid.convert(lastPoint, from: nil)),
           grid.selectionIndexPaths.contains(path) {
            state = .failed
        }
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        guard state == .possible || state == .began || state == .changed else { return }
        let point = event.locationInWindow
        let dx = point.x - lastPoint.x
        let dy = point.y - lastPoint.y
        if state == .possible {
            guard event.timestamp - pressTime < 0.18 else {
                state = .failed
                return
            }
            guard max(abs(dx), abs(dy)) >= 5 else { return }
            horizontal = abs(dx) >= abs(dy)
        }

        // A swipe remains a swipe even at the end of a row or on a short row.
        state = state == .possible ? .began : .changed
        lastPoint = point
        guard state == .began || state == .changed else { return }
        if !horizontal {
            if state == .began {
                pull = ((view as? NSCollectionView)?.dataSource as? CollectionGrid.Source)?.model.chatPull
            }
            // Window coordinates increase upward, unlike a pull toward the bottom.
            pull?(state == .began ? .began : .changed, -dy)
        }
        let row = view?.enclosingScrollView
        let target = horizontal ? row : row?.superview?.enclosingScrollView
        guard let target, let document = target.documentView else { return }
        let clip = target.contentView
        var bounds = clip.bounds
        if horizontal {
            // The collection's frame can still be the viewport width during layout.
            let grid = document as? NSCollectionView
            let width = grid?.collectionViewLayout?.collectionViewContentSize.width ?? document.frame.width
            let limit = max(0, width - bounds.width)
            bounds.origin.x = min(limit, max(0, bounds.minX - dx))
        } else {
            bounds.origin.y += document.isFlipped ? dy : -dy
            bounds = clip.constrainBoundsRect(bounds)
        }
        guard bounds.origin != clip.bounds.origin else { return }
        clip.scroll(to: bounds.origin)
        target.reflectScrolledClipView(clip)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if state == .possible { state = .failed }
        else if state == .began || state == .changed {
            let finish = pull
            pull = nil
            state = .ended
            finish?(.ended, 0)
        }
    }
}
