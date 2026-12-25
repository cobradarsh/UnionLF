// What Swift's concurrency library got after iOS 16. TaskExecutors are there, but iOS 16 has no way to prefer one: the work runs where
// it would run without.
import Builtin
import _Concurrency

@_silgen_name("encore_start_on_main_actor") private func start(_ task: Builtin.NativeObject)

// Priority in the low bits; then: copy the task's values (10), inherit its context (11). Not: put it in the queue (12).
private func flags(_ priority: TaskPriority?) -> Int { Int(priority?.rawValue ?? 0) | 1 << 10 | 1 << 11 }

extension Task where Failure == any Error {
    @MainActor @discardableResult
    public static func startOnMainActor(priority: TaskPriority? = nil, @_inheritActorContext @_implicitSelfCapture _ work: __owned @Sendable @escaping @MainActor () async throws -> Success) -> Task<Success, any Error> {
        let (task, _) = Builtin.createAsyncTask(flags(priority), work)
        start(task)
        return unsafeBitCast(task, to: Task<Success, any Error>.self)
    }
}
extension Task where Failure == Never {
    @MainActor @discardableResult
    public static func startOnMainActor(priority: TaskPriority? = nil, @_inheritActorContext @_implicitSelfCapture _ work: __owned @Sendable @escaping @MainActor () async -> Success) -> Task<Success, Never> {
        let (task, _) = Builtin.createAsyncTask(flags(priority), work)
        start(task)
        return unsafeBitCast(task, to: Task<Success, Never>.self)
    }
}

public protocol TaskExecutor: Executor {
    @_nonoverride func enqueue(_ job: UnownedJob)
    @_nonoverride func enqueue(_ job: consuming Job)
    @_nonoverride func enqueue(_ job: consuming ExecutorJob)
    func asUnownedTaskExecutor() -> UnownedTaskExecutor
}
/// The executor and how it conforms.
@frozen public struct UnownedTaskExecutor: Sendable {
    @usableFromInline let executor: Builtin.Executor
}
extension TaskExecutor {
    public func asUnownedTaskExecutor() -> UnownedTaskExecutor {
        let any: any TaskExecutor = self
        return unsafeBitCast(any, to: UnownedTaskExecutor.self)
    }
}

@_silgen_name("swift_task_enqueueGlobal") private func enqueueGlobal(_ job: UnownedJob)
private final class DefaultExecutor: TaskExecutor {
    func enqueue(_ job: UnownedJob) { enqueueGlobal(job) }
    func enqueue(_ job: consuming Job) { enqueueGlobal(UnownedJob(job)) }
    func enqueue(_ job: consuming ExecutorJob) { enqueueGlobal(UnownedJob(job)) }
    static let shared = DefaultExecutor()
}
public var globalConcurrentExecutor: any TaskExecutor { DefaultExecutor.shared }

public func withTaskExecutorPreference<T, Failure>(_ taskExecutor: (any TaskExecutor)?, isolation: isolated (any Actor)? = #isolation,
                                                   operation: () async throws(Failure) -> T) async throws(Failure) -> T where Failure: Error {
    try await operation()
}

extension SerialExecutor {
    public func asUnownedSerialExecutor() -> UnownedSerialExecutor { UnownedSerialExecutor(ordinary: self) }
    public func isSameExclusiveExecutionContext(other: Self) -> Bool { self === other }
    // Swift 6.2 adds this requirement to SerialExecutor with a default; iOS 16.5's runtime has no such symbol.
    // nil means "cannot tell", the safe answer the real default also gives when it has no fast path.
    public func isIsolatingCurrentContext() -> Bool? { nil }
}
extension UnownedSerialExecutor {
    /// iOS 16 only knows executors that are the same object.
    public init<E: SerialExecutor>(complexEquality executor: __shared E) { self.init(ordinary: executor) }
}

private func following<Iterator: AsyncIteratorProtocol>(_ iterator: inout Iterator) async throws -> Iterator.Element? { try await iterator.next() }
private func same<Failure: Error>(_ error: any Error, as type: Failure.Type) -> Failure { error as! Failure }
extension AsyncDropFirstSequence.Iterator {
    public mutating func next(isolation actor: isolated (any Actor)?) async throws(AsyncDropFirstSequence<Base>.Failure) -> Base.Element? {
        do { return try await following(&self) } catch { throw same(error, as: AsyncDropFirstSequence<Base>.Failure.self) }
    }
}
// EncoreApps16 has these two as well, but as functions that throw any error. Those that say which one they throw put it into a place that the
// caller gives them, and that is where apps look: they took what happened to be there for the error.
extension AsyncThrowingStream.Iterator {
    public mutating func next(isolation actor: isolated (any Actor)?) async throws(Failure) -> Element? {
        do { return try await following(&self) } catch { throw same(error, as: Failure.self) }
    }
}
extension ThrowingTaskGroup.Iterator {
    public mutating func next(isolation actor: isolated (any Actor)?) async throws(Failure) -> ChildTaskResult? {
        do { return try await following(&self) } catch { throw same(error, as: Failure.self) }
    }
}
