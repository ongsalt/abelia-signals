// effect flushing is kinda like `queueMicrotask`

import Synchronization

public final class EffectScheduler {
    public var onFlushNeeded: ((@escaping () -> Void) -> Void)?
    var hasPendingFlush: Bool = false
    // guard synchronous misuse
    var isRequestingFlush: Bool = false
    var pending: [Effect] = []
    var pendingWork: [() -> Void] = []

    /// `onFlushNeeded` receives `flush`: schedule it to run later (a task, the next frame, ...).
    /// Never call it synchronously
    public init(onFlushNeeded: ((@escaping () -> Void) -> Void)? = nil) {
        self.onFlushNeeded = onFlushNeeded
    }

    @usableFromInline
    func add(_ effect: Effect) {
        pending.append(effect)
        requestFlushIfNeeded()
    }

    @usableFromInline
    func schedule(_ work: @escaping () -> Void) {
        pendingWork.append(work)
        requestFlushIfNeeded()
    }

    func requestFlushIfNeeded() {
        if !hasPendingFlush {
            hasPendingFlush = true
            isRequestingFlush = true
            defer { isRequestingFlush = false }
            onFlushNeeded?(flush)
        }
    }

    public func flush() {
        precondition(
            !isRequestingFlush,
            "EffectScheduler: flush() called synchronously from onFlushNeeded; schedule it for later (see init)"
        )
        while !pendingWork.isEmpty || !pending.isEmpty {
            if !pendingWork.isEmpty {
                var work: [() -> Void] = []
                swap(&work, &pendingWork)
                for fn in work { fn() }
            }
            if !pending.isEmpty {
                var queue: [Effect] = []
                swap(&queue, &pending)
                for i in queue.indices {
                    // the queue holding the last reference means nobody owns the effect any more
                    if isKnownUniquelyReferenced(&queue[i]) { continue }
                    queue[i].runEffect()
                }
            }
        }
        hasPendingFlush = false
    }
}

extension Effect {
    @discardableResult
    @inlinable
    public convenience init(
        scheduler: EffectScheduler,
        allowRecurse: Bool = false,
        label: String? = nil,
        effect: @escaping () -> Void
    ) {
        self.init(
            flush: .scheduler(scheduler), allowRecurse: allowRecurse, label: label, effect: effect)
    }
}

public enum Flush {
    // pretty much fallback now
    // case isolated(any Actor)
    case scheduler(EffectScheduler)
    case immediate
}

extension Flush {
    @inlinable
    func schedule(_ effect: Effect) {
        switch self {
        case .immediate:
            // in place through the pointer: no copy of the queue
            ImmediateBatch.current!.pointee.append(effect)
        // case .isolated(let actor):
        //     fatalError("unimplemented")
            // scheduleFlush(effect, on: actor)
            break
        case .scheduler(let scheduler):
            scheduler.add(effect)
        }
    }
}

// main actor only, so no mutex
@MainActor
let mainEffectScheduler: EffectScheduler = EffectScheduler { flush in
    nonisolated(unsafe) let flush = flush
    Task { @MainActor in
        flush()
    }
}

// MARK: isolation - flush task map

// TODO: no mutex somehow
// [Actor: Set<Effect>]
let pendingTasks: Mutex<TaskMap> = Mutex(TaskMap())

// we need to wrap this in a struct for `Sendable`?
// TODO: investigate whether this is intended or compiler error
struct TaskMap: @unchecked Sendable {
    var map: [ObjectIdentifier: [ObjectIdentifier: Effect]] = [:]
}

func scheduleFlush(_ effect: Effect, on isolation: any Actor) {
    let id = ObjectIdentifier(isolation)
    let effectId = ObjectIdentifier(effect)

    let shouldAddTask = pendingTasks.withLock { taskMap in
        if taskMap.map.keys.contains(id) {
            taskMap.map[id]![effectId] = effect
            return false
        } else {
            taskMap.map[id] = [effectId: effect]
            return true
        }
    }

    if shouldAddTask {
        Task {
            // must yield or we deadlock
            await runOnActor(isolation) {
                // flush everything
                let tasks: [ObjectIdentifier: Effect]? = pendingTasks.withLock { taskMap in
                    if let tasks = taskMap.map[id] {
                        taskMap.map[id] = nil
                        return tasks
                    }
                    return nil
                }

                guard let tasks else { return }
                for effect in tasks.values {
                    effect.runEffect()
                }
            }
        }
    }

}

@usableFromInline
@inline(__always)
func runOnActor<A: Actor>(_ actor: isolated A, operation: () -> Void) {
    operation()
}


/// Effects created synchronously inside `body` (on this thread) use `scheduler`.
public func withEffectScheduler<R, E>(
    _ scheduler: EffectScheduler,
    body: () throws(E) -> R
) throws(E) -> R {
    let prev = EffectScheduler.current
    EffectScheduler.current = scheduler
    defer { EffectScheduler.current = prev }
    return try body()
}
