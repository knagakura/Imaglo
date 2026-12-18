import SwiftUI

// A new location starts empty. A refresh keeps the last successful view mounted.
struct GalleryLoad {
    struct Snapshot {
        let id: UUID
        let modified: [URL: Date]

        func needsUpdate(_ url: URL, since previous: Snapshot?) -> Bool {
            guard let previous, id != previous.id else { return false }
            // Cross-folder albums don't scan file metadata. Recheck their visible tiles.
            guard let date = modified[url] else { return true }
            return previous.modified[url] != date
        }
    }

    private(set) var request = UUID()
    private(set) var displayed: Snapshot?
    private(set) var failure: String?

    var loading: Bool { request != displayed?.id && failure == nil }
    var initial: Bool { displayed == nil }

    mutating func refresh() {
        guard !loading else { return }
        failure = nil
        request = UUID()
    }

    mutating func finish(_ id: UUID, modified: [URL: Date] = [:], error: String? = nil) {
        guard request == id, loading else { return }
        failure = error
        if error == nil { displayed = Snapshot(id: id, modified: modified) }
    }
}

@MainActor @Observable
final class PullToRefresh {
    enum Phase { case began, changed, ended, cancelled, wheel }
    private static let threshold: CGFloat = 72
    private var distance: CGFloat = 0
    private(set) var armed = false
    private var signalled = false
    private var tracking = false
    private var wheelEnd: Task<Void, Never>?
    var progress: CGFloat { min(distance / Self.threshold, 1) }
    var offset: CGFloat {
        // Match the diminishing travel of the native elastic scroll at the edge.
        let remaining = 1 - progress
        return -34 * remaining * remaining + max(0, distance - Self.threshold) * 0.25
    }

    func cancel() {
        wheelEnd?.cancel()
        wheelEnd = nil
        tracking = false
        signalled = false
        if armed { armed = false }
        if distance != 0 { distance = 0 }
    }

    func receive(_ phase: Phase, dx: CGFloat = 0, dy: CGFloat = 0, atTop: Bool,
                 feedback: () -> Void = {},
                 refresh: @escaping () -> Void) {
        if phase == .cancelled { cancel(); return }
        if phase == .began || (phase == .wheel && wheelEnd == nil) {
            cancel()
            tracking = atTop
        }
        if phase == .wheel {
            // A physical wheel has no end phase. Treat one burst as one gesture,
            // including bursts that started away from the top.
            wheelEnd?.cancel()
            wheelEnd = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                self?.finish(refresh)
            }
        }
        let sideways = abs(dx) > abs(dy) && abs(dx) >= (distance < 10 ? 2 : 12)
        if tracking && (!atTop || sideways) {
            tracking = false
            if armed { armed = false }
            if distance != 0 { distance = 0 }
        }
        if tracking {
            distance = min(Self.threshold + 20, max(0, distance + dy))
            if distance == 0 && dy < 0 { tracking = false }
            // Keep the release armed through small reversals as the fingers lift.
            if !armed && distance >= Self.threshold {
                armed = true
                if !signalled && phase != .wheel && phase != .ended {
                    signalled = true
                    feedback()
                }
            } else if armed && distance <= Self.threshold - 12 {
                armed = false
            }
        }
        if phase == .ended { finish(refresh) }
    }

    private func finish(_ refresh: () -> Void) {
        let ready = tracking && armed
        cancel()
        if ready { refresh() }
    }
}

struct PullIndicator: View {
    let pull: PullToRefresh
    let load: GalleryLoad
    let retry: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = load.loading || pull.progress > 0
        let progress = load.loading ? 1 : pull.progress
        ZStack {
            if active {
                ZStack {
                    if load.loading {
                        ProgressView().controlSize(.small).accessibilityLabel("再読み込み中")
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .rotationEffect(.degrees(reduceMotion ? 0 : Double(progress - 1) * 250))
                            .foregroundStyle(pull.armed ? Color.accentColor : Color.secondary)
                            .scaleEffect(reduceMotion || !pull.armed ? 1 : 1.12)
                            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: pull.armed)
                    }
                }
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: Circle())
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                .opacity(min(1, progress * 2))
                .offset(y: reduceMotion || load.loading ? 0 : pull.offset)
                .allowsHitTesting(false)
                .transition(.asymmetric(insertion: .identity, removal: reduceMotion
                    ? .opacity : .opacity.combined(with: .offset(y: -20))))
            } else if let failure = load.failure {
                Button("更新できませんでした。再試行", systemImage: "arrow.clockwise", action: retry)
                    .buttonStyle(.plain).font(.callout)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .help(failure)
            }
        }
        .frame(minWidth: 44, minHeight: 44, maxHeight: 44)
        .padding(.horizontal, 8)
        .clipped()
        .allowsHitTesting(!active && load.failure != nil)
        .animation(.smooth(duration: 0.16), value: load.loading)
        .animation(active ? nil : .smooth(duration: 0.22), value: active)
    }
}

/// Observe the same wheel stream above AppKit grids and SwiftUI chat rows,
/// without consuming events or changing native momentum scrolling.
struct PullRegion: NSViewRepresentable {
    let pull: PullToRefresh
    let atTop: () -> Bool
    let refresh: () -> Void

    final class Region: NSView {
        var model: PullRegion?
        var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func observe(_ event: NSEvent) {
            guard let model else { return }
            guard let window, event.window === window, window.attachedSheet == nil,
                  visibleRect.contains(convert(event.locationInWindow, from: nil)) else {
                model.pull.cancel()
                return
            }
            guard event.momentumPhase.isEmpty, !event.phase.contains(.mayBegin) else { return }
            let phase: PullToRefresh.Phase
            if event.phase.contains(.cancelled) { phase = .cancelled }
            else if event.phase.contains(.ended) { phase = .ended }
            else if event.phase.contains(.began) { phase = .began }
            else if event.phase.isEmpty { phase = .wheel }
            else { phase = .changed }
            let x = event.scrollingDeltaX
            let y = event.scrollingDeltaY
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 24
            let delta = scale == 1 ? y : min(scale, max(-scale, y * scale))
            model.pull.receive(phase, dx: x * scale, dy: delta, atTop: model.atTop(), feedback: {
                if event.hasPreciseScrollingDeltas {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }, refresh: model.refresh)
        }
    }

    func makeNSView(context: Context) -> Region {
        let view = Region()
        view.model = self
        view.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak view] event in
            view?.observe(event)
            return event
        }
        return view
    }

    func updateNSView(_ view: Region, context: Context) { view.model = self }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Region, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    static func dismantleNSView(_ view: Region, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
        view.monitor = nil
        view.model?.pull.cancel()
        view.model = nil
    }
}
