import AppKit
import GalleryCore

final class TileButton: NSButton {
    var request: ImageRequest?
    private var pressed: ImageRequest?
    var isCurrent: Bool { request != nil && (pressed == nil || request == pressed) }

    override func mouseDown(with event: NSEvent) {
        guard let request, event.clickCount == 1 else { return }
        pressed = request
        defer { pressed = nil }
        super.mouseDown(with: event)
    }

    func configure(_ symbol: String, _ title: String, tint: NSColor = .white) {
        guard title != toolTip else { return }
        let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        image = icon?.withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        contentTintColor = tint
        toolTip = title
        setAccessibilityLabel(title)
    }
}

final class TileSurface: NSView {
    let copyButton = TileButton()
    let favoriteButton = TileButton()
    let trashButton = TileButton()
    var badges: [CALayer] = []
    private var buttons: [TileButton] { [copyButton, favoriteButton, trashButton] }

    func installButtons(target: Tile, action: Selector) {
        for button in buttons {
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.setButtonType(.momentaryChange)
            button.target = target
            button.action = action
            button.wantsLayer = true
            button.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
            button.layer?.zPosition = 1
            button.isHidden = true
            addSubview(button)
        }
        trashButton.configure("trash", "ゴミ箱に入れる")
        updateFavorite(false)
    }

    func bind(_ request: ImageRequest?, video: Bool, size: TileSize) {
        for button in buttons {
            button.request = size == .tiny && button !== copyButton ? nil : request
            button.isHidden = button.request == nil
        }
        copyButton.configure("doc.on.doc", video ? "ファイルをコピー" : "画像をコピー")
        needsLayout = true
    }

    func updateFavorite(_ favorite: Bool) {
        favoriteButton.configure(favorite ? "star.fill" : "star",
                                 favorite ? "お気に入りから削除" : "お気に入りに追加",
                                 tint: favorite ? .systemYellow : .white)
    }

    override func layout() {
        super.layout()
        let visible = buttons.filter { !$0.isHidden }
        guard !visible.isEmpty else { return }
        let margin: CGFloat = bounds.width < 110 || bounds.height < 54 ? 4 : 6
        let available = (bounds.width - margin) / CGFloat(visible.count) - margin
        let side = max(0, min(margin == 4 ? 22 : 26, floor(available),
                              bounds.height - 2 * margin))
        for (index, button) in visible.reversed().enumerated() {
            button.frame = CGRect(x: bounds.maxX - CGFloat(index + 1) * (side + margin),
                                  y: bounds.maxY - margin - side, width: side, height: side)
            button.layer?.cornerRadius = side / 2
        }

        // Leave a clear gap between playback indicators and the buttons,
        // even for a landscape video at the smallest gallery size.
        let spaceBelow = floor(copyButton.frame.minY - 2 * margin)
        for (index, badge) in badges.enumerated() {
            let x = margin + CGFloat(index) * 24
            let room = x + 20 + margin <= copyButton.frame.minX ? bounds.height - 2 * margin : spaceBelow
            let diameter = max(0, min(20, room))
            badge.isHidden = diameter < 14
            badge.frame = CGRect(x: x, y: margin, width: diameter, height: diameter)
            badge.cornerRadius = diameter / 2
        }
    }
}
