import SwiftUI
import GalleryCore

struct ViewControls: View {
    @Binding var size: TileSize
    @Binding var square: Bool
    let showingRows: Bool
    let compact: Bool

    private var sizes: some View {
        Picker("サイズ", selection: $size) {
            ForEach(Array(TileSize.allCases.enumerated()), id: \.element) { index, value in
                Text("\(index + 1)").tag(value).help("\(value.rawValue) pt")
            }
        }.labelsHidden().fixedSize()
    }

    var body: some View {
        HStack(spacing: 8) {
            if showingRows {
                Toggle("正方形", systemImage: "square", isOn: $square)
                    .labelStyle(.iconOnly).toggleStyle(.button).help("正方形に切り抜く")
            } else {
                Picker("並べ方", selection: $square) {
                    Image(systemName: "rectangle.grid.2x2").tag(false).help("段組み").accessibilityLabel("段組み")
                    Image(systemName: "square.grid.2x2").tag(true).help("正方形グリッド").accessibilityLabel("正方形グリッド")
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if compact { sizes.pickerStyle(.menu) }
            else { sizes.pickerStyle(.segmented) }
        }
        .controlSize(compact ? .small : .regular)
        .fixedSize()
    }
}
