import AVKit
import SwiftUI

@MainActor @Observable
final class MoviePlayback {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var observation: NSKeyValueObservation?
    private var request = UUID()
    private(set) var failed = false

    nonisolated static func poster(_ url: URL, maxPixels: Int) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
        return try? await generator.image(at: .zero).image
    }

    func start(_ url: URL) async {
        stop()
        let pending = request
        failed = false
        let asset = AVURLAsset(url: url)
        // A looper needs a playable item with a finite, nonzero duration.
        do {
            let (playable, duration) = try await asset.load(.isPlayable, .duration)
            guard playable, duration.isNumeric, duration > .zero,
                  try await !asset.loadTracks(withMediaType: .video).isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
        } catch {
            if pending == request && !Task.isCancelled { failed = true }
            return
        }
        guard pending == request, !Task.isCancelled else { return }
        let loop = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
        looper = loop
        observation = loop.observe(\.status, options: [.initial, .new]) { [weak self] loop, _ in
            guard loop.status == .failed else { return }
            Task { @MainActor in
                guard let self, self.looper === loop else { return }
                self.stop()
                self.failed = true
            }
        }
        player.play()
    }

    func stop() {
        request = UUID()
        observation?.invalidate()
        observation = nil
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
    }
}

// Refer to AVPlayerView directly so the release executable links AVKit.
// The SwiftUI VideoPlayer overlay alone can abort during view creation.
private struct MoviePlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AVPlayerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}

struct MoviePreview: View {
    let url: URL
    @State private var playback = MoviePlayback()

    var body: some View {
        ZStack {
            if playback.failed {
                ContentUnavailableView("動画を再生できませんでした", systemImage: "film")
            } else {
                MoviePlayerView(player: playback.player)
                    .accessibilityLabel(url.lastPathComponent)
            }
        }
        .task(id: url) { await playback.start(url) }
        .onDisappear { playback.stop() }
    }
}
