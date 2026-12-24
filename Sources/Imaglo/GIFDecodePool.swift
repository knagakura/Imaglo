import Foundation

// Measure the time actually spent holding decode slots, not the number of GIFs.
// Use different thresholds for slowing down and recovering to avoid speed oscillation.
struct GIFLoad {
    static let slots = 4
    private var start: ContinuousClock.Instant?
    private var work: Duration = .zero
    private var samples = 0
    private var late = 0
    private var quietWindows = 0
    private(set) var stretch = 1.0

    mutating func interval(requested: ContinuousClock.Instant, admitted: ContinuousClock.Instant,
                           finished: ContinuousClock.Instant, native: Duration, minimum: Duration) -> Duration {
        if let start, finished - start > .seconds(2) { self = Self() }
        let window = start ?? requested
        start = window
        work += finished - admitted
        samples += 1
        if finished - requested >= max(native * stretch, minimum) { late += 1 }
        let elapsed = finished - window
        if elapsed >= .milliseconds(500) {
            let utilization = work / (elapsed * Self.slots)
            if samples >= 4 && (utilization >= 0.8 || late * 4 >= samples) {
                stretch = min(4, stretch * 1.5)
                quietWindows = 0
            } else if utilization < 0.45 && late * 10 < samples {
                quietWindows += 1
                if quietWindows >= 2 { stretch = max(1, stretch / 1.5) }
            } else {
                quietWindows = 0
            }
            start = finished
            samples = 0
            late = 0
            work = .zero
        }
        return max(native * stretch, minimum)
    }
}

// Only admission runs on the main actor. Each ImageIO source decodes independently.
@MainActor
final class GIFDecodePool {
    static let shared: GIFDecodePool = {
        let pool = GIFDecodePool()
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak pool] in
            MainActor.assumeIsolated {
                if let pool, let event = pool.monitor?.data { pool.pressure = event }
            }
        }
        pool.monitor = source
        source.activate()
        return pool
    }()

    private struct Waiter {
        let id: Int
        let preview: Bool
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var monitor: DispatchSourceMemoryPressure?
    var pressure: DispatchSource.MemoryPressureEvent = .normal
    var load = GIFLoad()
    private var active = 0
    private var waiting: [Waiter] = []
    private var nextID = 0
    var waitingCount: Int { waiting.count }

    func acquire(preview: Bool) async -> Bool {
        guard !Task.isCancelled else { return false }
        if active < GIFLoad.slots {
            active += 1
            return true
        }
        nextID += 1
        let id = nextID
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiting.append(Waiter(id: id, preview: preview, continuation: continuation))
            }
        } onCancel: {
            Task { @MainActor in
                guard let index = self.waiting.firstIndex(where: { $0.id == id }) else { return }
                self.waiting.remove(at: index).continuation.resume(returning: false)
            }
        }
    }

    func release() {
        if waiting.isEmpty {
            active -= 1
        } else {
            // Transfer the slot directly, preserving FIFO order within each class.
            let index = waiting.firstIndex(where: \.preview) ?? 0
            waiting.remove(at: index).continuation.resume(returning: true)
        }
    }
}
