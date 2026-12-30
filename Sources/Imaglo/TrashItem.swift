import SwiftUI

// A path alone is not enough: another file can take its place while the
// confirmation is open. Read fresh attributes both times, off the UI actor.
struct TrashItem: Equatable, Sendable {
    let url: URL
    private let device: UInt64
    private let inode: UInt64
    private let modified: Date
    private let created: Date?

    static func inspect(_ url: URL) async throws -> Self {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return Self(url: url, device: device.uint64Value, inode: inode.uint64Value, modified: modified,
                    created: attributes[.creationDate] as? Date)
    }

    func move(recycle: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }) async throws {
        guard try await Self.inspect(url) == self else { throw ChangedFile() }
        try Task.checkCancellation()
        try recycle(url)
    }

    struct ChangedFile: LocalizedError {
        var errorDescription: String? { "ファイルが変更されました。再読み込みしてからお試しください。" }
    }

    static let didMove = Notification.Name("ImagloDidMoveToTrash")
}

struct TrashConfirmation: ViewModifier {
    @Binding var url: URL?
    var onSuccess: (URL) -> Void = { _ in }
    @State private var candidate: TrashItem?
    @State private var failure: String?
    @State private var moving = false

    func body(content: Content) -> some View {
        content
            .task(id: url) {
                guard let url else { return }
                defer { if !Task.isCancelled { self.url = nil } }
                guard !moving, candidate == nil else { return }
                do {
                    let item = try await TrashItem.inspect(url)
                    if !Task.isCancelled { candidate = item }
                } catch {
                    if !Task.isCancelled { failure = error.localizedDescription }
                }
            }
            .alert("「\(candidate?.url.lastPathComponent ?? "")」をゴミ箱に入れますか？",
                   isPresented: Binding(get: { candidate != nil }, set: { if !$0 { candidate = nil } }),
                   presenting: candidate) { item in
                Button("ゴミ箱に入れる", role: .destructive) {
                    moving = true
                    Task {
                        defer { moving = false }
                        do {
                            try await item.move()
                            NotificationCenter.default.post(name: TrashItem.didMove, object: item.url)
                            onSuccess(item.url)
                        } catch { failure = error.localizedDescription }
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: { item in
                Text(verbatim: item.url.deletingLastPathComponent().path)
            }
            .alert("ゴミ箱に入れられませんでした", isPresented: Binding(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) { Button("OK") {} } message: { Text(failure ?? "") }
    }
}
