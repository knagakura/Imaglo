import SwiftUI

@MainActor @Observable
final class PullToRefresh {
    enum Phase { case began, changed, ended, cancelled, wheel }
    private static let threshold: CGFloat = 72
    private var distance: CGFloat = 0
    private var tracking = false
    private var wheelEnd: Task<Void, Never>?
    var progress: CGFloat { min(distance / Self.threshold, 1) }

    func cancel() {
        wheelEnd?.cancel()
        wheelEnd = nil
        tracking = false
        if distance != 0 { distance = 0 }
    }

    func receive(_ phase: Phase, dx: CGFloat = 0, dy: CGFloat = 0, atTop: Bool,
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
        if tracking && (!atTop || (abs(dx) > abs(dy) && abs(dx) >= 2)) {
            tracking = false
            if distance != 0 { distance = 0 }
        }
        if tracking {
            distance = min(Self.threshold + 20, max(0, distance + dy))
            if distance == 0 && dy < 0 { tracking = false }
        }
        if phase == .ended { finish(refresh) }
    }

    private func finish(_ refresh: () -> Void) {
        let ready = tracking && distance >= Self.threshold
        cancel()
        if ready { refresh() }
    }
}

struct PullIndicator: View {
    let pull: PullToRefresh

    var body: some View {
        if pull.progress > 0 {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 15, weight: .semibold))
                .rotationEffect(.degrees(Double(pull.progress - 1) * 270))
                .foregroundStyle(pull.progress == 1 ? Color.accentColor : Color.secondary)
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: Circle())
                .opacity(pull.progress)
                .padding(.top, 6)
                .allowsHitTesting(false)
        }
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
            model.pull.receive(phase, dx: x * scale, dy: delta, atTop: model.atTop(), refresh: model.refresh)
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
