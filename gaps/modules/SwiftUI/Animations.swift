// Springs, curves and animations. iOS 16 cannot run an animation that an app has written itself (CustomAnimation), so it is tried out
// once and replaced by the closest one that iOS 16 has.
import SwiftUI
import UIKit

public protocol AnimationStateKey {
    associatedtype Value
    static var defaultValue: Value { get }
}

public struct AnimationState<Value: VectorArithmetic>: @unchecked Sendable {
    fileprivate var values: [ObjectIdentifier: Any] = [:]
    public init() {}
    public subscript<K: AnimationStateKey>(key: K.Type) -> K.Value {
        get { values[ObjectIdentifier(key)] as? K.Value ?? K.defaultValue }
        set { values[ObjectIdentifier(key)] = newValue }
    }
}

public struct AnimationContext<Value: VectorArithmetic>: @unchecked Sendable {
    public var state = AnimationState<Value>()
    public var isLogicallyComplete = false
    public var environment: EnvironmentValues { EnvironmentValues() }
    init() {}
    public func withState<T: VectorArithmetic>(_ state: AnimationState<T>) -> AnimationContext<T> {
        var new = AnimationContext<T>()
        new.state = state
        new.isLogicallyComplete = isLogicallyComplete
        return new
    }
}

@preconcurrency public protocol CustomAnimation: Hashable, Sendable {
    nonisolated func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V?
    nonisolated func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V?
    nonisolated func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool
}
extension CustomAnimation {
    public func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? { nil }
    public func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool { false }
}

/// The cubic curve that starts and ends as fast as the one given.
func curve(from start: Double, to end: Double, duration: Double) -> Animation {
    .timingCurve(1 / 3, min(max(start / 3, 0), 2), 2 / 3, min(max(1 - end / 3, -1), 1), duration: max(duration, 0.001))
}

extension Animation {
    public init<A: CustomAnimation>(_ base: A) {
        let step = 1.0 / 60
        var values: [Double] = [], context = AnimationContext<Double>()
        while values.count < 600, let value = base.animate(value: 1.0, time: Double(values.count) * step, context: &context), value.isFinite {
            values.append(value)
            if values.count > 30, values.suffix(30).allSatisfy({ abs($0 - 1) < 0.002 }) { values.removeLast(29); break }      // at rest
        }
        guard values.count > 2, values.count < 600 else { self = values.count < 3 ? .linear(duration: step) : .default; return }
        let duration = Double(values.count) * step, highest = values.max()!
        if highest > 1.01, let peak = values.firstIndex(of: highest) {
            // Passes its goal: a spring that passes it by as much, at the same time.
            let over = log(min(highest - 1, 0.99)), damping = -over / (Double.pi * Double.pi + over * over).squareRoot()
            let response = 2 * Double(peak) * step * (1 - damping * damping).squareRoot()
            self = .spring(response: max(response, 0.05), dampingFraction: damping)
        } else {
            self = curve(from: (values[1] - values[0]) * Double(values.count), to: (1 - values[values.count - 2]) * Double(values.count), duration: duration)
        }
    }

    public static func timingCurve(_ curve: UnitCurve, duration: TimeInterval) -> Animation {
        Encore_SwiftUI.curve(from: curve.value(at: 0.001) / 0.001, to: (1 - curve.value(at: 0.999)) / 0.001, duration: duration)
    }

    public func hash(into hasher: inout Hasher) { hasher.combine(0) }
}

extension UnitCurve {
    public func velocity(at progress: Double) -> Double {
        let low = max(progress - 0.001, 0), high = min(progress + 0.001, 1)
        return high > low ? (value(at: high) - value(at: low)) / (high - low) : 0
    }
}

extension Spring {
    private var omega: Double { 2 * Double.pi / response }
    public init(mass: Double = 1.0, stiffness: Double, damping: Double, allowOverDamping: Bool = false) {
        let ratio = damping / (2 * (stiffness * mass).squareRoot())
        self.init(response: 2 * Double.pi * (mass / stiffness).squareRoot(), dampingRatio: allowOverDamping ? ratio : min(ratio, 1))
    }
    public init(settlingDuration: TimeInterval, dampingRatio: Double, epsilon: Double = 0.001) {
        // How long a spring takes grows with its response.
        let one = Spring(response: 1, dampingRatio: dampingRatio).settlingDuration(target: 1.0, initialVelocity: 0.0, epsilon: epsilon)
        self.init(response: one.isFinite && one > 0 ? settlingDuration / one : settlingDuration, dampingRatio: dampingRatio)
    }
    public var mass: Double { 1 }
    public var stiffness: Double { omega * omega }
    public var damping: Double { 2 * dampingRatio * omega }
    public var settlingDuration: TimeInterval { settlingDuration(target: 1.0, initialVelocity: 0.0, epsilon: 0.001) }

    public func force<V: VectorArithmetic>(target: V, position: V, velocity: V) -> V {
        (target - position).scaled(by: stiffness) - velocity.scaled(by: damping)
    }
    public func value<V: Animatable>(fromValue: V, toValue: V, initialVelocity: V, time: TimeInterval) -> V {
        var result = toValue
        let start = fromValue.animatableData
        result.animatableData = start + value(target: toValue.animatableData - start, initialVelocity: initialVelocity.animatableData, time: time)
        return result
    }
    public func velocity<V: Animatable>(fromValue: V, toValue: V, initialVelocity: V, time: TimeInterval) -> V {
        var result = toValue
        result.animatableData = velocity(target: toValue.animatableData - fromValue.animatableData, initialVelocity: initialVelocity.animatableData, time: time)
        return result
    }
    public func force<V: Animatable>(fromValue: V, toValue: V, position: V, velocity: V) -> V {
        var result = toValue
        result.animatableData = force(target: toValue.animatableData - fromValue.animatableData, position: position.animatableData, velocity: velocity.animatableData)
        return result
    }
    public func settlingDuration<V: Animatable>(fromValue: V, toValue: V, initialVelocity: V, epsilon: Double) -> TimeInterval {
        settlingDuration(target: toValue.animatableData - fromValue.animatableData, initialVelocity: initialVelocity.animatableData, epsilon: epsilon)
    }
}

// MARK: - UIKit views in a SwiftUI animation

extension Animation {
    /// UIKit's animator for it, and how long it waits before it starts.
    @MainActor fileprivate var animator: (UIViewPropertyAnimator, delay: Double) {
        var delay = 0.0, speed = 1.0, found: UIViewPropertyAnimator?
        func read(_ value: Any, _ depth: Int) {
            let fields = Mirror(reflecting: value)
            func number(_ name: String) -> Double? { fields.descendant(name) as? Double }
            if let more = number("delay") { delay += more / speed }
            if let factor = number("speed"), factor > 0 { speed *= factor }
            if let response = number("response"), let damping = number("dampingFraction") {
                let omega = 2 * Double.pi * speed / max(response, 0.01)
                found = UIViewPropertyAnimator(duration: 0, timingParameters: UISpringTimingParameters(mass: 1, stiffness: omega * omega, damping: 2 * damping * omega, initialVelocity: .zero))
            } else if let mass = number("mass"), let stiffness = number("stiffness"), let damping = number("damping") {
                found = UIViewPropertyAnimator(duration: 0, timingParameters: UISpringTimingParameters(mass: mass, stiffness: stiffness * speed * speed, damping: damping * speed, initialVelocity: .zero))
            } else if let duration = number("duration") {
                found = UIViewPropertyAnimator(duration: duration / speed, curve: .easeInOut)
            } else if depth < 12 {
                for child in fields.children where found == nil { read(child.value, depth + 1) }
            }
        }
        read(self, 0)
        return (found ?? UIViewPropertyAnimator(duration: 0.35 / speed, curve: .easeInOut), delay)
    }
}

extension UIView {
    @MainActor @preconcurrency public static func animate(_ animation: Animation, changes: () -> Void, completion: (() -> Void)? = nil) {
        withoutActuallyEscaping(changes) { changes in
            let (animator, delay) = animation.animator
            animator.addAnimations(changes)
            if let completion { animator.addCompletion { _ in completion() } }
            // The changes are made at once: startAnimation(afterDelay:) would keep them for later.
            animator.startAnimation()
            if delay > 0 { animator.pauseAnimation(); DispatchQueue.main.asyncAfter(deadline: .now() + delay) { animator.startAnimation() } }
        }
    }
    @MainActor @preconcurrency public static func animate(with animation: Animation = Animation.default, changes: () -> Void, completion: (() -> Void)? = nil) {
        animate(animation, changes: changes, completion: completion)
    }
}

@MainActor private func change(_ transaction: Transaction, _ changes: () -> Void, _ completion: (() -> Void)?) {
    if let animation = transaction.animation, !transaction.disablesAnimations {
        UIView.animate(animation, changes: changes, completion: completion)
    } else {
        changes()
        if let completion { DispatchQueue.main.async(execute: completion) }
    }
}
extension UIViewRepresentableContext {
    @MainActor @preconcurrency public func animate(changes: () -> Void, completion: (() -> Void)? = nil) { change(transaction, changes, completion) }
}
extension UIViewControllerRepresentableContext {
    @MainActor @preconcurrency public func animate(changes: () -> Void, completion: (() -> Void)? = nil) { change(transaction, changes, completion) }
}

// MARK: - Keyframes: what EncoreApps16's lack

extension KeyframeTrack where Root == Value {
    public init(content: () -> Content) { self.init(\Root.self, content: content) }
}
extension KeyframeTimeline {
    public func value(progress: Double) -> Value { value(time: progress * duration) }
}
extension KeyframesBuilder {
    public static func buildEither<First: KeyframeTrackContent, Second: KeyframeTrackContent>(first component: First) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second>
        where Value == First.Value, First.Value == Second.Value { KeyframeTrackContentBuilder<Value>.buildEither(first: component) }
    public static func buildEither<First: KeyframeTrackContent, Second: KeyframeTrackContent>(second component: Second) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second>
        where Value == First.Value, First.Value == Second.Value { KeyframeTrackContentBuilder<Value>.buildEither(second: component) }
}

/// Also runs without a trigger, over and over, which EncoreApps16's does not.
public struct KeyframeAnimator<Value, KeyframePath: Keyframes, Content: View>: View where Value == KeyframePath.Value {
    let initial: Value
    let trigger: AnyHashable?
    let changed: ((Any) -> Bool)?
    let token: Any
    let repeating: Bool
    let content: (Value) -> Content
    let keyframes: (Value) -> KeyframePath
    @State private var start: Date?
    @State private var shown: Any?

    public init(initialValue: Value, trigger: some Equatable, content: @escaping (Value) -> Content, keyframes: @escaping (Value) -> KeyframePath) {
        func same<T: Equatable>(_ value: T) -> (Any) -> Bool { { ($0 as? T) != value } }
        (self.initial, self.trigger, self.changed, self.token, self.repeating, self.content, self.keyframes) = (initialValue, nil, same(trigger), trigger, false, content, keyframes)
    }
    public init(initialValue: Value, repeating: Bool = true, content: @escaping (Value) -> Content, keyframes: @escaping (Value) -> KeyframePath) {
        (self.initial, self.trigger, self.changed, self.token, self.repeating, self.content, self.keyframes) = (initialValue, nil, nil, 0, repeating, content, keyframes)
    }

    public var body: some View {
        let timeline = KeyframeTimeline(initialValue: initial) { keyframes(initial) }, length = timeline.duration
        TimelineView(.animation(minimumInterval: nil, paused: start == nil || length <= 0)) { context in
            content(value(timeline, length, at: context.date))
        }
        .onAppear { shown = token; if changed == nil { start = Date() } }
        .background(Color.clear.onChange(of: changed.map { $0(shown ?? token) } ?? false) { if $0 { shown = token; run(length) } })
    }
    private func run(_ length: Double) {
        let now = Date()
        start = now
        DispatchQueue.main.asyncAfter(deadline: .now() + length + 0.05) { if start == now { start = nil } }
    }
    private func value(_ timeline: KeyframeTimeline<Value>, _ length: Double, at date: Date) -> Value {
        guard let start, length > 0 else { return initial }
        let time = max(date.timeIntervalSince(start), 0)
        if changed == nil { return timeline.value(time: repeating ? time.truncatingRemainder(dividingBy: length) : min(time, length)) }
        return time < length ? timeline.value(time: time) : timeline.value(time: length)
    }
}
