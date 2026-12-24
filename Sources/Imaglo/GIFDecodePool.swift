import Foundation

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
    private var active = 0
    private var waiting: [Waiter] = []
    private var nextID = 0
    var waitingCount: Int { waiting.count }

    func acquire(preview: Bool) async -> Bool {
        guard !Task.isCancelled else { return false }
        if active < 4 {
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
