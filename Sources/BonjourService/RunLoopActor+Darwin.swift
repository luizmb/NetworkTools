// SPDX-License-Identifier: Apache-2.0

#if canImport(Network)
import Foundation

// Planned to move to Hourglass with test counterparts: https://github.com/luizmb/Hourglass/issues/25

/// A serial executor that runs jobs on a run loop that is running. Swift Concurrency splits Combine's
/// `Scheduler` in two: *when* is a `Clock` (Hourglass), *where* is an executor. This is a *where*,
/// for APIs that report only on the run loop they are scheduled on, such as `NetService`.
public final class RunLoopExecutor: SerialExecutor, @unchecked Sendable {
    // @unchecked: `CFRunLoop` isn't annotated `Sendable`, but the only calls made on it from other
    // threads, `CFRunLoopPerformBlock` and `CFRunLoopWakeUp`, are documented as thread-safe.
    let runLoop: CFRunLoop

    /// Creates an executor on a run loop. The caller keeps the run loop running.
    /// - Parameter runLoop: The run loop jobs run on.
    public init(_ runLoop: CFRunLoop) {
        self.runLoop = runLoop
    }

    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let executor = asUnownedSerialExecutor()
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
            job.runSynchronously(on: executor)
        }
        CFRunLoopWakeUp(runLoop)
    }
}

/// An actor isolated to a running run loop: code isolated to it runs on that run loop's thread, so
/// `RunLoop.current` there is the one that runs. Part of ``BonjourWorld``, chosen once at the
/// application's boundary.
///
/// - ``main``: the main run loop. Apps run it; a command-line tool's async `main` does not.
/// - ``thread(name:)``: a dedicated thread running its run loop for the rest of the process, for
///   command-line tools and servers.
public actor RunLoopActor {
    private let executor: RunLoopExecutor

    /// Creates an actor isolated to `executor`'s run loop.
    /// - Parameter executor: The run-loop executor.
    public init(executor: RunLoopExecutor) {
        self.executor = executor
    }

    /// Isolated to the main run loop.
    public static let main = RunLoopActor(executor: RunLoopExecutor(CFRunLoopGetMain()))

    /// Starts a thread that runs its run loop until the process ends, and returns an actor isolated
    /// to it. This is an effect: call it once, where the application builds its world (as with a
    /// SwiftNIO event loop group).
    /// - Parameter name: The thread's name, for debuggers and crash logs.
    /// - Returns: The actor.
    public static func thread(name: String = "BonjourService.RunLoop") -> RunLoopActor {
        let handoff = RunLoopHandoff()
        let thread = Thread {
            handoff.runLoop = CFRunLoopGetCurrent()
            // A timer that never fires keeps the run loop from returning while it has no work.
            let keepAlive = CFRunLoopTimerCreateWithHandler(nil, .greatestFiniteMagnitude, 0, 0, 0) { _ in }
            CFRunLoopAddTimer(CFRunLoopGetCurrent(), keepAlive, .defaultMode)
            handoff.ready.signal()
            CFRunLoopRun()
        }
        thread.name = name
        thread.start()
        handoff.ready.wait()
        return RunLoopActor(executor: RunLoopExecutor(handoff.runLoop ?? CFRunLoopGetMain()))
    }
}

extension RunLoopActor {
    /// The run loop jobs run on, for scheduling Foundation objects on it.
    nonisolated var cfRunLoop: CFRunLoop { executor.runLoop }
}

public extension RunLoopActor {
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        executor.asUnownedSerialExecutor()
    }
}

/// Hands the new thread's run loop to the thread that started it.
private final class RunLoopHandoff: @unchecked Sendable {
    // @unchecked: `runLoop` is written once on the new thread before `ready.signal()` and read only
    // after `ready.wait()`; the semaphore orders the two.
    var runLoop: CFRunLoop?
    let ready = DispatchSemaphore(value: 0)
}
#endif
