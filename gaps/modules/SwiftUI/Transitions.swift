// Transitions that apps write themselves, and functions whose closure gets the view that they are called on. EncoreApps16 replaces the first
// by a fade and leaves the closures of the second out, so its types for both are replaced here.
import SwiftUI
import UIKit

/// Stands for the view that a function was called on, in what the function's closure returns.
public struct PlaceholderContentView<Value>: View {
    fileprivate let content: AnyView
    init(_ content: some View) { self.content = AnyView(content) }
    public var body: some View { content }
}

// MARK: - Animations for what a closure does

/// The transaction as it was before the closure's part of the view changed it.
private final class Outside { var transaction: Transaction? }

extension View {
    private func applying<V: View>(_ transform: @escaping (inout Transaction) -> Void, _ body: (PlaceholderContentView<Self>) -> V) -> some View {
        let outside = Outside()
        return body(PlaceholderContentView(self.transaction { if let own = outside.transaction { $0 = own } }))
            .transaction { outside.transaction = $0; transform(&$0) }
    }

    public func transaction<V: View>(_ transform: @escaping (inout Transaction) -> Void, @ViewBuilder body: (PlaceholderContentView<Self>) -> V) -> some View {
        applying(transform, body)
    }
    public func animation<V: View>(_ animation: Animation?, @ViewBuilder body: (PlaceholderContentView<Self>) -> V) -> some View {
        applying({ if !$0.disablesAnimations { $0.animation = animation } }, body)
    }

    /// The label is made of the texts in the closure. With the old label among them it stays as it is: iOS 16 does not tell what that is.
    public func accessibilityLabel<V: View>(@ViewBuilder content: (PlaceholderContentView<Self>) -> V) -> some View {
        var texts: [Text] = [], keeps = false
        func read(_ value: Any, _ depth: Int) {
            if let text = value as? Text { texts.append(text) } else if value is PlaceholderContentView<Self> { keeps = true } else if depth < 10 {
                for child in Mirror(reflecting: value).children { read(child.value, depth + 1) }
            }
        }
        read(content(PlaceholderContentView(EmptyView())), 0)
        let label = keeps ? nil : texts.dropFirst().reduce(texts.first) { $0! + Text(verbatim: " ") + $1 }
        return accessibilityLabel(label ?? Text(verbatim: ""), isEnabled: label != nil)
    }
}

// MARK: - Transitions

@frozen public enum TransitionPhase: Hashable, Sendable {
    case willAppear, identity, didDisappear
    public var isIdentity: Bool { self == .identity }
    public var value: Double {
        switch self {
        case .willAppear: return -1
        case .identity: return 0
        case .didDisappear: return 1
        }
    }
}

public struct TransitionProperties: Sendable {
    public var hasMotion: Bool
    public init(hasMotion: Bool = true) { self.hasMotion = hasMotion }
}
public struct _Transition_ContentTransition: Sendable {}

@MainActor @preconcurrency public protocol Transition {
    associatedtype Body: View
    @ViewBuilder @MainActor @preconcurrency func body(content: Self.Content, phase: TransitionPhase) -> Self.Body
    @MainActor @preconcurrency static var properties: TransitionProperties { get }
    typealias Content = PlaceholderContentView<Self>
    @MainActor @preconcurrency func _makeContentTransition(transition: inout _Transition_ContentTransition)
}

extension Transition {
    @MainActor @preconcurrency public static var properties: TransitionProperties { TransitionProperties() }
    @MainActor @preconcurrency public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
    @MainActor @preconcurrency public func apply<V: View>(content: V, phase: TransitionPhase) -> some View {
        body(content: PlaceholderContentView(content), phase: phase)
    }
    @MainActor @preconcurrency public func animation(_ animation: Animation?) -> some Transition { Animated(base: self, animation: animation) }
    @MainActor @preconcurrency public func combined<T: Transition>(with other: T) -> some Transition { Both(first: self, second: other) }
}

/// A transition that iOS 16 has too.
@MainActor private protocol Known { var known: AnyTransition { get } }

/// The view with another transition's body around it. iOS 16 only says whether it is all there; if it was before, it is going now.
private struct Phased<T: Transition>: ViewModifier {
    let transition: T, shown: Bool
    @State private var was = false

    func body(content: Content) -> some View {
        transition.body(content: PlaceholderContentView(content), phase: shown ? .identity : was ? .didDisappear : .willAppear)
            .onAppear { was = was || shown }.onChange(of: shown) { was = was || $0 }
    }
}

extension AnyTransition {
    @MainActor public init<T: Transition>(_ transition: T) {
        if let known = transition as? any Known { self = known.known }
        else if T.properties.hasMotion && UIAccessibility.isReduceMotionEnabled { self = .opacity }
        else { self = .modifier(active: Phased(transition: transition, shown: false), identity: Phased(transition: transition, shown: true)) }
    }
}

private struct Animated<T: Transition>: Transition, Known {
    let base: T, animation: Animation?
    static var properties: TransitionProperties { T.properties }
    func body(content: Content, phase: TransitionPhase) -> some View { base.apply(content: content.animation(animation, value: phase), phase: phase) }
    var known: AnyTransition { AnyTransition(base).animation(animation) }
}
private struct Both<First: Transition, Second: Transition>: Transition, Known {
    let first: First, second: Second
    static var properties: TransitionProperties { TransitionProperties(hasMotion: First.properties.hasMotion || Second.properties.hasMotion) }
    func body(content: Content, phase: TransitionPhase) -> some View { second.apply(content: first.apply(content: content, phase: phase), phase: phase) }
    var known: AnyTransition { AnyTransition(first).combined(with: AnyTransition(second)) }
}

/// Moves a view by a part of its own size.
private struct Shift: GeometryEffect {
    var x: CGFloat, y: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(x, y) }
        set { (x, y) = (newValue.first, newValue.second) }
    }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: x * size.width, y: y * size.height)) }
}
private struct Towards: ViewModifier {
    let edge: Edge, amount: CGFloat
    @Environment(\.layoutDirection) private var direction
    func body(content: Content) -> some View {
        let right: CGFloat = direction == .rightToLeft ? -amount : amount
        content.modifier(Shift(x: edge == .leading ? -right : edge == .trailing ? right : 0, y: edge == .top ? -amount : edge == .bottom ? amount : 0))
    }
}

public struct IdentityTransition: Transition, Known, Sendable {
    public init() {}
    public func body(content: Content, phase: TransitionPhase) -> Content { content }
    public static var properties: TransitionProperties { TransitionProperties(hasMotion: false) }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
    fileprivate var known: AnyTransition { .identity }
}

public struct OpacityTransition: Transition, Known, Sendable {
    public init() {}
    public func body(content: Content, phase: TransitionPhase) -> some View { content.opacity(phase.isIdentity ? 1 : 0) }
    public static var properties: TransitionProperties { TransitionProperties(hasMotion: false) }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
    fileprivate var known: AnyTransition { .opacity }
}

public struct MoveTransition: Transition, Known, Sendable {
    public var edge: Edge
    public init(edge: Edge) { self.edge = edge }
    public func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(Towards(edge: edge, amount: phase.isIdentity ? 0 : 1)) }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
    fileprivate var known: AnyTransition { .move(edge: edge) }
}

public struct SlideTransition: Transition, Known, Sendable {
    public init() {}
    public func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(Towards(edge: .trailing, amount: CGFloat(phase.value))) }
    fileprivate var known: AnyTransition { .slide }
}

public struct PushTransition: Transition, Known, Sendable {
    public var edge: Edge
    public init(edge: Edge) { self.edge = edge }
    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(Towards(edge: edge, amount: CGFloat(-phase.value))).opacity(phase.isIdentity ? 1 : 0)
    }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
    fileprivate var known: AnyTransition { .push(from: edge) }
}

public struct ScaleTransition: Transition, Known, Sendable {
    public var scale: Double
    public var anchor: UnitPoint
    public init(_ scale: Double, anchor: UnitPoint = .center) { (self.scale, self.anchor) = (scale, anchor) }
    public func body(content: Content, phase: TransitionPhase) -> some View { content.scaleEffect(phase.isIdentity ? 1 : CGFloat(scale), anchor: anchor) }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
    fileprivate var known: AnyTransition { .scale(scale: CGFloat(scale), anchor: anchor) }
}

public struct OffsetTransition: Transition, Known, Sendable {
    public var offset: CGSize
    public init(_ offset: CGSize) { self.offset = offset }
    public func body(content: Content, phase: TransitionPhase) -> some View { content.offset(phase.isIdentity ? .zero : offset) }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
    fileprivate var known: AnyTransition { .offset(offset) }
}

/// Comes into focus while it grows, and goes the same way or growing on.
public struct BlurReplaceTransition: Transition, Sendable {
    public struct Configuration: Equatable, Sendable {
        fileprivate var goesUp: Bool
        public static var downUp: Configuration { Configuration(goesUp: false) }
        public static var upUp: Configuration { Configuration(goesUp: true) }
    }
    public var configuration: Configuration
    public init(configuration: Configuration) { self.configuration = configuration }
    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.scaleEffect(phase.isIdentity ? 1 : phase == .didDisappear && configuration.goesUp ? 1.15 : 0.85)
            .blur(radius: phase.isIdentity ? 0 : 8).opacity(phase.isIdentity ? 1 : 0)
    }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
}

public struct AsymmetricTransition<Insertion: Transition, Removal: Transition>: Transition, Known {
    public var insertion: Insertion
    public var removal: Removal
    public init(insertion: Insertion, removal: Removal) { (self.insertion, self.removal) = (insertion, removal) }
    public func body(content: Content, phase: TransitionPhase) -> some View {
        removal.apply(content: insertion.apply(content: content, phase: phase == .didDisappear ? .identity : phase), phase: phase == .willAppear ? .identity : phase)
    }
    public static var properties: TransitionProperties { TransitionProperties(hasMotion: Insertion.properties.hasMotion || Removal.properties.hasMotion) }
    public func _makeContentTransition(transition: inout _Transition_ContentTransition) {}
    fileprivate var known: AnyTransition { .asymmetric(insertion: AnyTransition(insertion), removal: AnyTransition(removal)) }
}
