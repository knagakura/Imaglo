import SwiftUI

@MainActor @Observable
final class RecentFolders {
    static let shared = RecentFolders(defaults: .standard)
    private static let key = "recentFolders"
    private static let limit = 10
    private let defaults: UserDefaults
    private(set) var folders: [URL] {
        didSet { defaults.set(folders.map(\.path), forKey: Self.key) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        // Don't probe removable or network volumes just to draw the start screen.
        var entries: [URL] = []
        for path in defaults.stringArray(forKey: Self.key) ?? [] where path.hasPrefix("/") {
            let url = URL(fileURLWithPath: path, isDirectory: true).standardized
            if !entries.contains(url) { entries.append(url) }
            if entries.count == Self.limit { break }
        }
        folders = entries
    }

    func record(_ folder: URL) {
        guard folder.isFileURL else { return }
        let url = URL(fileURLWithPath: folder.path, isDirectory: true).standardized
        guard folders.first != url else { return }
        folders = [url] + folders.filter { $0 != url }.prefix(Self.limit - 1)
    }

    func remove(_ folder: URL) {
        folders.removeAll { $0 == folder }
    }

    func clear() {
        folders = []
    }
}

struct FolderStart: View {
    let recent: RecentFolders
    let generatedRoot: URL
    let failure: String?
    let retry: () -> Void
    let choose: () -> Void
    let open: (URL) -> Void
    @State private var targeted = false
    @State private var dropped: URL?

    private func name(_ url: URL) -> String {
        url.path == generatedRoot.path ? "生成画像" : url.lastPathComponent
    }

    private func parent(_ url: URL) -> String {
        (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    var menu: some View {
        Menu("最近開いたフォルダ", systemImage: "clock.arrow.circlepath") {
            ForEach(recent.folders, id: \.self) { url in
                Button { open(url) } label: {
                    Text(verbatim: "\(name(url))  (\(parent(url)))")
                }
            }
            Divider()
            Button("履歴を消去", action: recent.clear)
        }
        .help("最近開いたフォルダ")
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2)
                    .padding(8).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL else { return false }
            dropped = url
            return true
        } isTargeted: { targeted = $0 }
        .task(id: dropped) { [dropped] in
            guard let dropped else { return }
            let folder = await Self.droppedFolder(dropped)
            guard !Task.isCancelled, dropped == self.dropped else { return }
            self.dropped = nil
            if let folder { open(folder) }
        }
    }

    nonisolated static func droppedFolder(_ url: URL) async -> URL? {
        guard url.isFileURL, !Task.isCancelled,
              let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
              info.isDirectory == true, info.isPackage != true else { return nil }
        return URL(fileURLWithPath: url.path, isDirectory: true).standardized
    }

    private var content: some View {
        VStack(spacing: 20) {
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack {
                if failure != nil { Button("再試行", action: retry) }
                Button("フォルダを開く…", systemImage: "folder", action: choose)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            if !recent.folders.isEmpty {
                VStack(spacing: 0) {
                    HStack {
                        Text("最近開いたフォルダ").font(.headline).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("履歴を消去", action: recent.clear)
                            .buttonStyle(.link).controlSize(.small)
                    }
                    .padding(.horizontal, 8).padding(.bottom, 8)
                    ForEach(recent.folders, id: \.self) { url in
                        RecentFolderRow(name: name(url), parent: parent(url), open: { open(url) },
                                        remove: { recent.remove(url) })
                            .help(url.path)
                    }
                }
            }
        }
        .padding(16)
    }
}

private struct RecentFolderRow: View {
    let name: String
    let parent: String
    let open: () -> Void
    let remove: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill").font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: name).fontWeight(.medium)
                        Text(verbatim: parent).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            Button(action: remove) {
                Image(systemName: "xmark").font(.caption).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .help("履歴から外す").accessibilityLabel("\(name)を履歴から外す")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .background(hovered ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .onHover { hovered = $0 }
    }
}
