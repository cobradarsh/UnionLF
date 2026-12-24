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

// MARK: - How long an animation takes

/// How an animation moves. iOS 16 does not tell, so it is read from the fields of iOS 16's own kinds of animations.
struct Motion {
    private(set) var delay = 0.0, duration = 0.35, settled = 0.35, times = 1.0
    /// For a mass of 1.
    private(set) var spring: (stiffness: Double, damping: Double)?

    init(_ animation: Animation) { read(animation, speed: 1, 0) }

    /// Until it looks finished or, with `whole`, until a spring is at rest. Endless for one that goes on for ever.
    func length(whole: Bool = false) -> Double { delay + (whole ? settled : duration) * times }

    private mutating func read(_ value: Any, speed: Double, _ depth: Int) {
        let fields = Mirror(reflecting: value)
        func number(_ name: String) -> Double? { fields.descendant(name) as? Double }
        if let response = number("response"), let ratio = number("dampingFraction") {
            springs(2 * Double.pi * speed / max(response, 0.01), ratio)
        } else if let mass = number("mass"), let stiffness = number("stiffness"), let damping = number("damping") {
            springs((stiffness / mass).squareRoot() * speed, damping / (2 * (stiffness * mass).squareRoot()))
        } else if let time = number("duration") {
            duration = time / speed
            settled = duration
        } else if depth < 12 {
            if let more = number("delay") { delay += more / speed }
            if fields.children.contains(where: { $0.label == "repeatCount" }) { times *= (fields.descendant("repeatCount") as? Int).map(Double.init) ?? .infinity }
            for child in fields.children { read(child.value, speed: speed * max(number("speed") ?? 1, 0.01), depth + 1) }
        }
    }
    private mutating func springs(_ omega: Double, _ ratio: Double) {
        spring = (omega * omega, 2 * ratio * omega)
        duration = 2 * Double.pi / omega
        // The slower of its two parts has a thousandth left.
        let slowest = omega * (ratio > 1 ? ratio - (ratio * ratio - 1).squareRoot() : max(ratio, 0.01))
        settled = max(log(1000) / slowest, duration)
    }
}

/// EncoreApps16 does not know how long a spring takes, and its completions come too early.
public struct AnimationCompletionCriteria: Hashable, Sendable {
    fileprivate let whole: Bool
    public static let logicallyComplete = AnimationCompletionCriteria(whole: false)
    public static let removed = AnimationCompletionCriteria(whole: true)
}

private func whenDone(_ animation: Animation?, _ criteria: AnimationCompletionCriteria, _ completion: @escaping () -> Void) {
    let length = animation.map { Motion($0).length(whole: criteria.whole) } ?? 0
    guard length < .infinity else { return }
    // It begins with the next picture.
    DispatchQueue.main.async {
        if length > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + length + 1 / 60, execute: completion) } else { completion() }
    }
}

public func withAnimation<Result>(_ animation: Animation? = .default, completionCriteria: AnimationCompletionCriteria = .logicallyComplete,
                                  _ body: () throws -> Result, completion: @escaping () -> Void) rethrows -> Result {
    let result = try SwiftUI.withAnimation(animation, body)
    whenDone(animation, completionCriteria, completion)
    return result
}
extension Transaction {
    public mutating func addAnimationCompletion(criteria: AnimationCompletionCriteria = .logicallyComplete, _ completion: @escaping () -> Void) {
        whenDone(animation, criteria, completion)
    }
}

// MARK: - UIKit views in a SwiftUI animation

extension Animation {
    /// UIKit's animator for it, and how long it waits before it starts.
    @MainActor fileprivate var animator: (UIViewPropertyAnimator, delay: Double) {
        let motion = Motion(self)
        guard let spring = motion.spring else { return (UIViewPropertyAnimator(duration: motion.duration, curve: .easeInOut), motion.delay) }
        let timing = UISpringTimingParameters(mass: 1, stiffness: spring.stiffness, damping: spring.damping, initialVelocity: .zero)
        return (UIViewPropertyAnimator(duration: 0, timingParameters: timing), motion.delay)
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
