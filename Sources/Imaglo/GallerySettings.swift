import SwiftUI

@MainActor
enum FolderPicker {
    static func choose(initial: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = initial
        panel.prompt = "選択"
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct GallerySettings: View {
    @AppStorage("startupFolder") private var path = ""

    var body: some View {
        Form {
            Section("起動時に開くフォルダ") {
                if path.isEmpty {
                    Text("指定なし").foregroundStyle(.secondary)
                } else {
                    Label(path, systemImage: "folder")
                        .lineLimit(2).truncationMode(.middle).help(path)
                }
                HStack {
                    Button("指定を解除") { path = "" }.disabled(path.isEmpty)
                    Spacer()
                    Button("フォルダを選択…") {
                        let initial = path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
                        if let selected = FolderPicker.choose(initial: initial) { path = selected.path }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 182)
    }
}
