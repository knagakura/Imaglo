import AVKit
import SwiftUI

@MainActor @Observable
final class MoviePlayback {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var observation: NSKeyValueObservation?
    private var request = UUID()
    @ObservationIgnored var onFailure: (() -> Void)?
    private(set) var failed = false {
        didSet { if failed { onFailure?() } }
    }

    nonisolated static func poster(_ url: URL, maxPixels: Int) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
        return try? await generator.image(at: .zero).image
    }

    func start(_ url: URL, autoplay: Bool = true) async {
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
        if autoplay { player.play() }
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

/// One per activated tile. A sheet may suspend the grid without undoing a user's pause.
@MainActor
final class InlineMovie {
    private let playback = MoviePlayback()
    let layer: AVPlayerLayer
    private var loading: Task<Void, Never>?
    private(set) var playing = true
    var suspended = false {
        didSet { updatePlayback() }
    }

    init(url: URL, above poster: CALayer, square: Bool, onFailure: @escaping () -> Void) {
        playback.player.isMuted = true
        layer = AVPlayerLayer(player: playback.player)
        // Core Animation can round an autoresized poster to a whole point.
        layer.frame = poster.superlayer?.bounds ?? poster.frame
        layer.autoresizingMask = poster.autoresizingMask
        layer.videoGravity = square ? .resizeAspectFill : .resizeAspect
        poster.superlayer?.insertSublayer(layer, above: poster)
        playback.onFailure = onFailure
        loading = Task { [weak self, playback] in
            guard !Task.isCancelled else { return }
            await playback.start(url, autoplay: false)
            guard !Task.isCancelled else { return }
            self?.updatePlayback()
        }
    }

    func toggle() {
        playing.toggle()
        updatePlayback()
    }

    private func updatePlayback() {
        guard playback.player.currentItem != nil else { return }
        if playing && !suspended { playback.player.play() }
        else { playback.player.pause() }
    }

    func detach() -> MoviePlayback {
        loading?.cancel()
        playback.onFailure = nil
        playback.player.pause()
        layer.player = nil
        layer.removeFromSuperlayer()
        return playback
    }

    deinit { loading?.cancel() }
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
    @State private var playback: MoviePlayback

    init(target: PreviewTarget) {
        url = target.url
        _playback = State(initialValue: target.movie ?? MoviePlayback())
    }

    var body: some View {
        ZStack {
            if playback.failed {
                ContentUnavailableView("動画を再生できませんでした", systemImage: "film")
            } else {
                MoviePlayerView(player: playback.player)
                    .accessibilityLabel(url.lastPathComponent)
            }
        }
        .task(id: url) {
            playback.player.isMuted = false
            if playback.player.currentItem != nil {
                playback.player.play()
            } else {
                await playback.start(url)
            }
        }
        .onDisappear { playback.stop() }
    }
}
