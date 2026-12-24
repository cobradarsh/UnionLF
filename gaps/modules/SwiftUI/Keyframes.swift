// Keyframes and phases (iOS 17). EncoreApps16's keyframes do not have the shape of Apple's, so an app's own kinds of them move nothing, its
// animators go back to the beginning when they are done, and those that run without a trigger stand still.
import SwiftUI

// MARK: - The keyframes of a track

public struct _ResolvedKeyframeTrackContent<Value: Animatable> {
    typealias Data = Value.AnimatableData
    enum Kind { case linear(UnitCurve), cubic(start: Data?, end: Data?), spring(Spring, start: Data?), move }
    /// From where the one before it ends.
    struct Part { let end: Value, duration: Double, kind: Kind }
    var parts: [Part] = []
}

public protocol KeyframeTrackContent<Value> {
    associatedtype Value: Animatable = Self.Body.Value
    associatedtype Body: KeyframeTrackContent
    @KeyframeTrackContentBuilder<Self.Value> var body: Self.Body { get }
    func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Self.Value>)
}
extension KeyframeTrackContent where Self.Value == Self.Body.Value {
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Self.Value>) { body._resolve(into: &resolved) }
}

public struct LinearKeyframe<Value: Animatable>: KeyframeTrackContent {
    let part: _ResolvedKeyframeTrackContent<Value>.Part
    public init(_ to: Value, duration: TimeInterval, timingCurve: UnitCurve = .linear) { part = .init(end: to, duration: max(duration, 0), kind: .linear(timingCurve)) }
    public var body: LinearKeyframe<Value> { return self }
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) { resolved.parts.append(part) }
}
public struct CubicKeyframe<Value: Animatable>: KeyframeTrackContent {
    let part: _ResolvedKeyframeTrackContent<Value>.Part
    public init(_ to: Value, duration: TimeInterval, startVelocity: Value? = nil, endVelocity: Value? = nil) {
        part = .init(end: to, duration: max(duration, 0), kind: .cubic(start: startVelocity?.animatableData, end: endVelocity?.animatableData))
    }
    public var body: CubicKeyframe<Value> { return self }
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) { resolved.parts.append(part) }
}
public struct SpringKeyframe<Value: Animatable>: KeyframeTrackContent {
    let to: Value, duration: TimeInterval?, spring: Spring, start: Value?
    public init(_ to: Value, duration: TimeInterval? = nil, spring: Spring = Spring(), startVelocity: Value? = nil) {
        (self.to, self.duration, self.spring, self.start) = (to, duration, spring, startVelocity)
    }
    public var body: SpringKeyframe<Value> { return self }
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) {
        let rest = spring.settlingDuration(target: 1.0, initialVelocity: 0.0, epsilon: 0.001)
        resolved.parts.append(.init(end: to, duration: max(duration ?? (rest.isFinite ? rest : spring.duration), 0), kind: .spring(spring, start: start?.animatableData)))
    }
}
public struct MoveKeyframe<Value: Animatable>: KeyframeTrackContent {
    let to: Value
    public init(_ to: Value) { self.to = to }
    public var body: MoveKeyframe<Value> { return self }
    public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) { resolved.parts.append(.init(end: to, duration: 0, kind: .move)) }
}

/// Keyframes that come from several others.
struct EncoreKeyframeList<Value: Animatable>: KeyframeTrackContent {
    let resolve: (inout _ResolvedKeyframeTrackContent<Value>) -> Void
    var body: EncoreKeyframeList<Value> { return self }
    func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<Value>) { resolve(&resolved) }
}

@resultBuilder public struct KeyframeTrackContentBuilder<Value: Animatable> {
    public static func buildExpression<K>(_ expression: K) -> K where Value == K.Value, K: KeyframeTrackContent { expression }
    public static func buildArray(_ components: [some KeyframeTrackContent<Value>]) -> some KeyframeTrackContent<Value> {
        EncoreKeyframeList<Value> { resolved in for component in components { component._resolve(into: &resolved) } }
    }
    public static func buildEither<First, Second>(first component: First) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second>
        where Value == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value { .init(content: .first(component)) }
    public static func buildEither<First, Second>(second component: Second) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second>
        where Value == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value { .init(content: .second(component)) }
    public static func buildPartialBlock<K>(first: K) -> K where Value == K.Value, K: KeyframeTrackContent { first }
    public static func buildPartialBlock(accumulated: some KeyframeTrackContent<Value>, next: some KeyframeTrackContent<Value>) -> some KeyframeTrackContent<Value> {
        EncoreKeyframeList<Value> { resolved in
            accumulated._resolve(into: &resolved)
            next._resolve(into: &resolved)
        }
    }
    public static func buildBlock() -> some KeyframeTrackContent<Value> { EncoreKeyframeList<Value> { _ in } }

    public struct Conditional<ConditionalValue, First, Second>: KeyframeTrackContent
        where ConditionalValue == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value {
        public typealias Value = ConditionalValue
        enum Content { case first(First), second(Second) }
        let content: Content
        public var body: Conditional<ConditionalValue, First, Second> { return self }
        public func _resolve(into resolved: inout _ResolvedKeyframeTrackContent<ConditionalValue>) {
            switch content {
            case .first(let first): first._resolve(into: &resolved)
            case .second(let second): second._resolve(into: &resolved)
            }
        }
    }
}

/// Where a track is at any time, and how fast it moves there (in a second).
struct EncorePath<Data: VectorArithmetic> {
    private struct Part {
        let begins: Double, duration: Double, start: Data, change: Data, first: Data, last: Data, curve: UnitCurve?, spring: Spring?

        func at(_ time: Double) -> (place: Data, speed: Data) {
            guard duration > 0 else { return (start + change, .zero) }
            if let spring {
                return (start + spring.value(target: change, initialVelocity: first, time: time), spring.velocity(target: change, initialVelocity: first, time: time))
            }
            let p = min(time / duration, 1)
            if let curve { return (start + change.scaled(by: curve.value(at: p)), change.scaled(by: curve.velocity(at: p) / duration)) }
            // Hermite's curve
            let place = change.scaled(by: p * p * (3 - 2 * p)) + first.scaled(by: duration * p * (1 - p) * (1 - p)) - last.scaled(by: duration * p * p * (1 - p))
            let speed = change.scaled(by: 6 * p * (1 - p) / duration) + first.scaled(by: (1 - p) * (1 - 3 * p)) - last.scaled(by: p * (2 - 3 * p))
            return (start + place, speed)
        }
    }
    private var parts: [Part] = []
    private let start: Data, end: Data
    let duration: Double

    init<Value: Animatable>(_ content: _ResolvedKeyframeTrackContent<Value>, from start: Data, speed: Data?) where Value.AnimatableData == Data {
        var place = start, speed = speed ?? .zero, begins = 0.0
        /// The speed where two cubic keyframes meet: as over both together, if neither says it.
        func meeting(_ at: Int, _ from: Data) -> Data? {
            guard content.parts.indices.contains(at + 1), case .cubic(_, let end) = content.parts[at].kind, case .cubic(let start, _) = content.parts[at + 1].kind else { return nil }
            let time = content.parts[at].duration + content.parts[at + 1].duration
            return end ?? start ?? (time > 0 ? (content.parts[at + 1].end.animatableData - from).scaled(by: 1 / time) : .zero)
        }
        for (number, part) in content.parts.enumerated() {
            let change = part.end.animatableData - place
            var curve: UnitCurve?, spring: Spring?, first = speed, last = Data.zero
            switch part.kind {
            case .linear(let given): curve = given
            case .cubic(let start, let end): (first, last) = (start ?? speed, end ?? meeting(number, place) ?? .zero)
            case .spring(let given, let start): (spring, first) = (given, start ?? speed)
            case .move: break
            }
            let new = Part(begins: begins, duration: part.duration, start: place, change: change, first: first, last: last, curve: curve, spring: spring)
            parts.append(new)
            // A spring that has less time than it needs goes on from where it is.
            (place, speed) = new.at(part.duration)
            begins += part.duration
        }
        (self.start, self.end, self.duration) = (start, content.parts.last?.end.animatableData ?? start, begins)
    }

    func at(_ time: Double) -> (place: Data, speed: Data) {
        guard time < duration, let part = parts.last(where: { $0.begins <= time }) else { return (time < duration ? start : end, .zero) }
        return part.at(time - part.begins)
    }
}

// MARK: - Tracks

public struct _ResolvedKeyframes<Value> {
    struct Track { let duration: Double, place: (inout Value, Double) -> Void, speed: (inout Value, Double) -> Void }
    var tracks: [Track] = []
}

public protocol Keyframes<Value> {
    associatedtype Value = Self.Body.Value
    associatedtype Body: Keyframes
    @KeyframesBuilder<Self.Value> var body: Self.Body { get }
    func _resolve(into resolved: inout _ResolvedKeyframes<Self.Value>, initialValue: Self.Value, initialVelocity: Self.Value?)
}
extension Keyframes where Self.Value == Self.Body.Value {
    public func _resolve(into resolved: inout _ResolvedKeyframes<Self.Value>, initialValue: Self.Value, initialVelocity: Self.Value?) {
        body._resolve(into: &resolved, initialValue: initialValue, initialVelocity: initialVelocity)
    }
}
extension Never: Keyframes {
    public typealias Value = Never
    public var body: Never { return fatalError() }
    public func _resolve(into resolved: inout _ResolvedKeyframes<Never>, initialValue: Never, initialVelocity: Never?) {}
}

/// Apple calls the second one Value too; what a track gives as keyframes is a whole Root.
public struct KeyframeTrack<Root, TrackValue, Content>: Keyframes where TrackValue == Content.Value, Content: KeyframeTrackContent {
    public typealias Value = Root
    let path: WritableKeyPath<Root, TrackValue>, content: Content
    public init(@KeyframeTrackContentBuilder<Root> content: () -> Content) where Root == TrackValue { (self.path, self.content) = (\Root.self, content()) }
    public init(_ keyPath: WritableKeyPath<Root, TrackValue>, @KeyframeTrackContentBuilder<TrackValue> content: () -> Content) {
        (self.path, self.content) = (keyPath, content())
    }
    init(_ whole: Content) where Root == TrackValue { (self.path, self.content) = (\Root.self, whole) }
    public var body: Never { return fatalError() }

    public func _resolve(into resolved: inout _ResolvedKeyframes<Root>, initialValue: Root, initialVelocity: Root?) {
        var parts = _ResolvedKeyframeTrackContent<TrackValue>()
        content._resolve(into: &parts)
        let path = path, line = EncorePath(parts, from: initialValue[keyPath: path].animatableData, speed: initialVelocity.map { $0[keyPath: path].animatableData })
        // Set as a whole: a property that calculates something may not take an animatable part of it.
        func set(_ root: inout Root, _ data: TrackValue.AnimatableData) {
            var value = root[keyPath: path]
            value.animatableData = data
            root[keyPath: path] = value
        }
        resolved.tracks.append(.init(duration: line.duration, place: { set(&$0, line.at($1).place) }, speed: { set(&$0, line.at($1).speed) }))
    }
}

/// Tracks that come from several others.
struct EncoreTrackList<Value>: Keyframes {
    let resolve: (inout _ResolvedKeyframes<Value>, Value, Value?) -> Void
    var body: Never { return fatalError() }
    func _resolve(into resolved: inout _ResolvedKeyframes<Value>, initialValue: Value, initialVelocity: Value?) { resolve(&resolved, initialValue, initialVelocity) }
}

@resultBuilder public struct KeyframesBuilder<Value> {
    public static func buildExpression<K>(_ expression: K) -> K where Value == K.Value, K: KeyframeTrackContent { expression }
    public static func buildArray(_ components: [some KeyframeTrackContent<Value>]) -> some KeyframeTrackContent<Value> {
        EncoreKeyframeList<Value> { resolved in for component in components { component._resolve(into: &resolved) } }
    }
    public static func buildEither<First, Second>(first component: First) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second>
        where Value == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value { .init(content: .first(component)) }
    public static func buildEither<First, Second>(second component: Second) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second>
        where Value == First.Value, First: KeyframeTrackContent, Second: KeyframeTrackContent, First.Value == Second.Value { .init(content: .second(component)) }
    public static func buildPartialBlock<K>(first: K) -> K where Value == K.Value, K: KeyframeTrackContent { first }
    public static func buildPartialBlock(accumulated: some KeyframeTrackContent<Value>, next: some KeyframeTrackContent<Value>) -> some KeyframeTrackContent<Value> {
        EncoreKeyframeList<Value> { resolved in
            accumulated._resolve(into: &resolved)
            next._resolve(into: &resolved)
        }
    }
    public static func buildBlock() -> some KeyframeTrackContent<Value> where Value: Animatable { EncoreKeyframeList<Value> { _ in } }
    public static func buildFinalResult<Content>(_ component: Content) -> KeyframeTrack<Value, Value, Content> where Value == Content.Value, Content: KeyframeTrackContent {
        KeyframeTrack(component)
    }

    public static func buildExpression<Content>(_ expression: Content) -> Content where Value == Content.Value, Content: Keyframes { expression }
    public static func buildPartialBlock<Content>(first: Content) -> Content where Value == Content.Value, Content: Keyframes { first }
    public static func buildPartialBlock(accumulated: some Keyframes<Value>, next: some Keyframes<Value>) -> some Keyframes<Value> {
        EncoreTrackList<Value> { resolved, value, velocity in
            accumulated._resolve(into: &resolved, initialValue: value, initialVelocity: velocity)
            next._resolve(into: &resolved, initialValue: value, initialVelocity: velocity)
        }
    }
    public static func buildBlock() -> some Keyframes<Value> { EncoreTrackList<Value> { _, _, _ in } }
    public static func buildFinalResult<Content>(_ component: Content) -> Content where Value == Content.Value, Content: Keyframes { component }
}

public struct KeyframeTimeline<Value> {
    private let start: Value, resolved: _ResolvedKeyframes<Value>
    public let duration: TimeInterval

    public init(initialValue: Value, @KeyframesBuilder<Value> content: () -> some Keyframes<Value>) { self.init(from: initialValue, speed: nil, content()) }
    init(from start: Value, speed: Value?, _ keyframes: some Keyframes<Value>) {
        var resolved = _ResolvedKeyframes<Value>()
        keyframes._resolve(into: &resolved, initialValue: start, initialVelocity: speed)
        (self.start, self.resolved, self.duration) = (start, resolved, resolved.tracks.map(\.duration).max() ?? 0)
    }
    public func value(time: Double) -> Value {
        var value = start
        for track in resolved.tracks { track.place(&value, max(time, 0)) }
        return value
    }
    public func value(progress: Double) -> Value { value(time: progress * duration) }
    func speed(time: Double) -> Value {
        var value = start
        for track in resolved.tracks { track.speed(&value, max(time, 0)) }
        return value
    }
}

// MARK: - Animators

/// Something that starts an animation when it changes.
struct EncoreTrigger: Equatable {
    private let value: Any, same: (Any) -> Bool
    init<T: Equatable>(_ value: T) { (self.value, self.same) = (value, { $0 as? T == value }) }
    static func == (a: EncoreTrigger, b: EncoreTrigger) -> Bool { a.same(b.value) }
}

private final class Player<Value> {
    private var timeline: KeyframeTimeline<Value>?, begun = Date.distantPast, rest: Value?

    func value(at date: Date, or initial: Value) -> Value { timeline?.value(time: date.timeIntervalSince(begun)) ?? rest ?? initial }
    /// From where it is, as fast as it moves. Returns how long it will take.
    func begin(at now: Date, from initial: Value, _ keyframes: (Value) -> some Keyframes<Value>) -> Double {
        let from = value(at: now, or: initial), new = KeyframeTimeline(from: from, speed: timeline?.speed(time: now.timeIntervalSince(begun)), keyframes(from))
        (timeline, begun) = (new, now)
        return new.duration
    }
    /// It stays at the end.
    func end() { (rest, timeline) = (timeline.map { $0.value(time: $0.duration) } ?? rest, nil) }
}

public struct KeyframeAnimator<Value, KeyframePath, Content>: View where Value == KeyframePath.Value, KeyframePath: Keyframes, Content: View {
    private let initial: Value, trigger: EncoreTrigger?, repeating: Bool, content: (Value) -> Content, keyframes: (Value) -> KeyframePath
    @State private var player = Player<Value>()
    @State private var begun: Date?
    @State private var length = 0.0

    public init(initialValue: Value, trigger: some Equatable, @ViewBuilder content: @escaping (Value) -> Content, @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath) {
        (self.initial, self.trigger, self.repeating, self.content, self.keyframes) = (initialValue, EncoreTrigger(trigger), false, content, keyframes)
    }
    public init(initialValue: Value, repeating: Bool = true, @ViewBuilder content: @escaping (Value) -> Content, @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath) {
        (self.initial, self.trigger, self.repeating, self.content, self.keyframes) = (initialValue, nil, repeating, content, keyframes)
    }

    public var body: some View {
        if let trigger {
            TimelineView(.animation(minimumInterval: nil, paused: begun == nil)) { context in content(player.value(at: context.date, or: initial)) }
                .onChange(of: trigger) { _ in
                    let now = Date()
                    length = player.begin(at: now, from: initial, keyframes)
                    begun = now
                }
                .task(id: begun) {
                    guard begun != nil else { return }
                    try? await Task.sleep(nanoseconds: UInt64(length * 1e9))
                    guard !Task.isCancelled else { return }
                    player.end()
                    begun = nil
                }
        } else {
            let timeline = KeyframeTimeline(from: initial, speed: nil, keyframes(initial))
            let moves = repeating && timeline.duration > 0
            TimelineView(.animation(minimumInterval: nil, paused: !moves)) { context in
                content(timeline.value(time: moves ? max(context.date.timeIntervalSince(begun ?? context.date), 0).truncatingRemainder(dividingBy: timeline.duration) : 0))
            }
            .onAppear { begun = Date() }
            .onChange(of: repeating) { _ in begun = Date() }
        }
    }
}

/// Shows one phase after the other, each when the animation to the one before it is over.
public struct PhaseAnimator<Phase, Content>: View where Phase: Equatable, Content: View {
    private let phases: [Phase], trigger: EncoreTrigger?, content: (Phase) -> Content, animation: (Phase) -> Animation?
    @State private var place = 0
    @State private var runs = 0
    @State private var played = 0

    public init(_ phases: some Sequence<Phase>, trigger: some Equatable, @ViewBuilder content: @escaping (Phase) -> Content,
                animation: @escaping (Phase) -> Animation? = { _ in .default }) {
        (self.phases, self.trigger, self.content, self.animation) = (Array(phases), EncoreTrigger(trigger), content, animation)
    }
    public init(_ phases: some Sequence<Phase>, @ViewBuilder content: @escaping (Phase) -> Content, animation: @escaping (Phase) -> Animation? = { _ in .default }) {
        (self.phases, self.trigger, self.content, self.animation) = (Array(phases), nil, content, animation)
    }

    public var body: some View {
        if !phases.isEmpty {
            content(phases[min(place, phases.count - 1)]).onChange(of: trigger) { _ in runs += 1 }.task(id: runs) { await play() }
        }
    }

    /// With a trigger once through and back to the first, else round and round.
    @MainActor private func play() async {
        guard phases.count > 1 else { return }
        var left = Int.max, next = (place + 1) % phases.count
        if trigger != nil {
            guard runs != played else { return }        // only shown again
            (played, left, next) = (runs, phases.count, 1)
        }
        while left > 0 {
            let animation = self.animation(phases[next])
            withAnimation(animation) { place = next }
            let length = animation.map { Motion($0).length() } ?? 0
            try? await Task.sleep(nanoseconds: UInt64(min(max(length, 1 / 60), 1e6) * 1e9))
            if Task.isCancelled { return }
            left -= 1
            next = (next + 1) % phases.count
        }
    }
}

extension View {
    // Said to be nonisolated, or the compiler leaves @Sendable out of the name.
    nonisolated public func keyframeAnimator<Value>(initialValue: Value, trigger: some Equatable,
                                                    @ViewBuilder content: @escaping @Sendable (PlaceholderContentView<Self>, Value) -> some View,
                                                    @KeyframesBuilder<Value> keyframes: @escaping (Value) -> some Keyframes<Value>) -> some View {
        let whole = PlaceholderContentView<Self>(self)
        return KeyframeAnimator(initialValue: initialValue, trigger: trigger, content: { content(whole, $0) }, keyframes: keyframes)
    }
    nonisolated public func keyframeAnimator<Value>(initialValue: Value, repeating: Bool = true,
                                                    @ViewBuilder content: @escaping @Sendable (PlaceholderContentView<Self>, Value) -> some View,
                                                    @KeyframesBuilder<Value> keyframes: @escaping (Value) -> some Keyframes<Value>) -> some View {
        let whole = PlaceholderContentView<Self>(self)
        return KeyframeAnimator(initialValue: initialValue, repeating: repeating, content: { content(whole, $0) }, keyframes: keyframes)
    }
    public func phaseAnimator<Phase>(_ phases: some Sequence<Phase>, trigger: some Equatable,
                                                 @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> some View,
                                                 animation: @escaping (Phase) -> Animation? = { _ in .default }) -> some View where Phase: Equatable {
        let whole = PlaceholderContentView<Self>(self)
        return PhaseAnimator(phases, trigger: trigger, content: { content(whole, $0) }, animation: animation)
    }
    public func phaseAnimator<Phase>(_ phases: some Sequence<Phase>, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> some View,
                                                 animation: @escaping (Phase) -> Animation? = { _ in .default }) -> some View where Phase: Equatable {
        let whole = PlaceholderContentView<Self>(self)
        return PhaseAnimator(phases, content: { content(whole, $0) }, animation: animation)
    }
}
