// Scrolling: ScrollPosition, onScrollTargetVisibilityChange, scrollTransition.
//
// Every file in this folder is compiled into one module that carries the name SwiftUI in its symbols, so that apps find these types and
// functions under Apple's names (tools/build_gaps.sh). A type that is nested in one of iOS 16's own types starts with "Encore" here;
// tools/names.py takes that away.
import SwiftUI
import UIKit

// EncoreApps16 has a ScrollPosition that knows edges only. This one replaces it, and scrollPosition(_:anchor:) with it.
public struct ScrollPosition: @unchecked Sendable {
    var view: (any Hashable & Sendable)?
    var anchor: UnitPoint?
    var side: Edge?
    var x: CGFloat?
    var y: CGFloat?
    var user = false
    var request = 0             // goes up with each scrollTo, so that the same place can be asked for again

    init(view: (any Hashable & Sendable)? = nil, anchor: UnitPoint? = nil, side: Edge? = nil, x: CGFloat? = nil, y: CGFloat? = nil) {
        (self.view, self.anchor, self.side, self.x, self.y) = (view, anchor, side, x, y)
    }
    fileprivate mutating func go(_ next: ScrollPosition) {
        let count = request
        self = next
        request = count &+ 1
    }
    fileprivate var isSet: Bool { view != nil || side != nil || x != nil || y != nil }
}

extension ScrollPosition {
    public init(id: some Hashable & Sendable, anchor: UnitPoint? = nil) { self.init(view: id, anchor: anchor) }
    public init(idType: (some Hashable & Sendable).Type = Never.self) { self.init(view: nil) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, edge: Edge) { self.init(side: edge) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, point: CGPoint) { self.init(x: point.x, y: point.y) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, x: CGFloat, y: CGFloat) { self.init(view: nil, x: x, y: y) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, x: CGFloat) { self.init(view: nil, x: x) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, y: CGFloat) { self.init(view: nil, y: y) }
}

extension ScrollPosition {
    public mutating func scrollTo(id: some Hashable & Sendable, anchor: UnitPoint? = nil) { go(ScrollPosition(view: id, anchor: anchor)) }
    public mutating func scrollTo(edge: Edge) { go(ScrollPosition(side: edge)) }
    public mutating func scrollTo(point: CGPoint) { go(ScrollPosition(x: point.x, y: point.y)) }
    public mutating func scrollTo(x: CGFloat, y: CGFloat) { go(ScrollPosition(x: x, y: y)) }
    public mutating func scrollTo(x: CGFloat) { go(ScrollPosition(x: x)) }
    public mutating func scrollTo(y: CGFloat) { go(ScrollPosition(y: y)) }
}

extension ScrollPosition {
    public var isPositionedByUser: Bool {
        get { user }
        set { user = newValue }
    }
    public var edge: Edge? { side }
    public var point: CGPoint? { x == nil && y == nil ? nil : CGPoint(x: x ?? 0, y: y ?? 0) }
    public var viewID: (any Hashable & Sendable)? { view }
    public func viewID<T: Hashable & Sendable>(type: T.Type) -> T? { view as? T }
}

extension ScrollPosition: Equatable {
    public static func == (lhs: ScrollPosition, rhs: ScrollPosition) -> Bool {
        lhs.request == rhs.request && lhs.user == rhs.user && lhs.side == rhs.side && lhs.x == rhs.x && lhs.y == rhs.y && lhs.anchor == rhs.anchor
            && lhs.view.map { AnyHashable($0) } == rhs.view.map { AnyHashable($0) }
    }
}

/// Sits behind the scroll view that the modifier describes, finds the UIScrollView of it, and moves that.
private final class EncoreScrollFinder: UIView {
    var move: (() -> Void)?
    var touched: (() -> Void)?
    private var watch: NSKeyValueObservation?
    private weak var known: UIScrollView?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { later() } else { watch = nil; known = nil }
    }
    func later() { DispatchQueue.main.async { [weak self] in self?.move?() } }

    func scrollView() -> UIScrollView? {
        if let known, known.window != nil, known.window === window { return known }
        known = nil
        let region = convert(bounds, to: nil)
        var node = superview
        while let view = node {
            if let own = view as? UIScrollView { known = own; break }
            var best: UIScrollView?, area: CGFloat = 0, queue = view.subviews
            while let next = queue.popLast() {
                guard next !== self, !next.isHidden else { continue }
                if let scroll = next as? UIScrollView, !(next is UITextView) {
                    let shared = region.intersection(scroll.convert(scroll.bounds, to: nil))
                    if !shared.isNull, shared.width * shared.height > area { (best, area) = (scroll, shared.width * shared.height) }
                } else { queue.append(contentsOf: next.subviews) }
            }
            if let best { known = best; break }
            node = view.superview
        }
        watch = known?.observe(\.contentOffset) { [weak self] scroll, _ in
            if scroll.isDragging { DispatchQueue.main.async { self?.touched?() } }
        }
        return known
    }
}

private struct EncoreScrollDriver: UIViewRepresentable {
    @Binding var position: ScrollPosition
    let anchor: UnitPoint?
    let reader: ScrollViewProxy

    final class Coordinator { var done: ScrollPosition? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> EncoreScrollFinder {
        let view = EncoreScrollFinder()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: EncoreScrollFinder, context: Context) {
        let next = position, state = context.coordinator, animation = context.transaction.animation, reader = reader, anchor = anchor
        view.touched = { if !position.user { var now = position; now.go(ScrollPosition()); now.user = true; now.request = position.request; position = now } }
        guard !next.user, next.isSet, next != state.done else { view.move = nil; return }
        view.move = { [weak view] in
            guard let view, view.window != nil, let scroll = view.scrollView() else { return }
            let first = state.done == nil
            state.done = next
            view.move = nil
            if let id = next.view {
                func jump(_ id: some Hashable) { reader.scrollTo(id, anchor: next.anchor ?? anchor) }
                if let animation, !first { withAnimation(animation) { jump(id) } } else { jump(id) }
                return
            }
            scroll.setContentOffset(next.offset(in: scroll), animated: animation != nil && !first)
        }
        view.later()
    }
}

extension ScrollPosition {
    fileprivate func offset(in scroll: UIScrollView) -> CGPoint {
        let inset = scroll.adjustedContentInset, rtl = scroll.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let low = CGPoint(x: -inset.left, y: -inset.top)
        let high = CGPoint(x: max(low.x, scroll.contentSize.width - scroll.bounds.width + inset.right),
                           y: max(low.y, scroll.contentSize.height - scroll.bounds.height + inset.bottom))
        var place = scroll.contentOffset
        switch side {
        case .top: place.y = low.y
        case .bottom: place.y = high.y
        case .leading: place.x = rtl ? high.x : low.x
        case .trailing: place.x = rtl ? low.x : high.x
        case nil:
            // As on iOS 18, a point counts from the start of the content, so 0 is the very top.
            if let x { place.x = min(max(x + low.x, low.x), high.x) }
            if let y { place.y = min(max(y + low.y, low.y), high.y) }
        }
        return place
    }
}

/// Lets the rows of the scroll view before it be seen outside of its bounds.
private struct EncoreScrollClip: UIViewRepresentable {
    let disabled: Bool
    func makeUIView(context: Context) -> EncoreScrollFinder {
        let view = EncoreScrollFinder()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: EncoreScrollFinder, context: Context) {
        let clips = !disabled
        view.move = { [weak view] in view?.scrollView()?.clipsToBounds = clips }
        view.later()
    }
}

extension View {
    public func scrollClipDisabled(_ disabled: Bool = true) -> some View { background(EncoreScrollClip(disabled: disabled).allowsHitTesting(false)) }

    nonisolated public func scrollPosition(_ position: Binding<ScrollPosition>, anchor: UnitPoint? = nil) -> some View {
        ScrollViewReader { reader in
            self.background(EncoreScrollDriver(position: position, anchor: anchor, reader: reader).allowsHitTesting(false))
        }
    }

    /// iOS 16 does not say which rows of a scroll view are visible, so the action never runs.
    nonisolated public func onScrollTargetVisibilityChange<ID: Hashable>(idType: ID.Type, threshold: Double = 0.5,
                                                                         _ action: @escaping ([ID]) -> Void) -> some View { self }
}

extension ScrollPhase {
    public var isScrolling: Bool {
        if case .idle = self { return false }
        return true
    }
}

// MARK: - scrollTransition

public struct ScrollTransitionConfiguration: Sendable {
    let animation: Animation?
    let isIdentity: Bool
    init(_ animation: Animation? = nil, isIdentity: Bool = false) { (self.animation, self.isIdentity) = (animation, isIdentity) }

    public static func animated(_ animation: Animation = .default) -> ScrollTransitionConfiguration { ScrollTransitionConfiguration(animation) }
    public static var animated: ScrollTransitionConfiguration { ScrollTransitionConfiguration(.default) }
    public static func interactive(timingCurve: UnitCurve = .easeInOut) -> ScrollTransitionConfiguration { ScrollTransitionConfiguration() }
    public static var interactive: ScrollTransitionConfiguration { ScrollTransitionConfiguration() }
    public static var identity: ScrollTransitionConfiguration { ScrollTransitionConfiguration(isIdentity: true) }
    public func animation(_ animation: Animation) -> ScrollTransitionConfiguration { ScrollTransitionConfiguration(animation, isIdentity: isIdentity) }
    public func threshold(_ threshold: Threshold) -> ScrollTransitionConfiguration { self }
}

extension ScrollTransitionConfiguration {
    public struct Threshold: Sendable {
        let amount: Double
        public static var visible: Threshold { Threshold(amount: 1) }
        public static var hidden: Threshold { Threshold(amount: 0) }
        public static var centered: Threshold { Threshold(amount: 0.5) }
        public static func visible(_ amount: Double) -> Threshold { Threshold(amount: amount) }
        public func interpolated(towards other: Threshold, amount: Double) -> Threshold {
            Threshold(amount: self.amount + (other.amount - self.amount) * amount)
        }
        public func inset(by distance: Double) -> Threshold { self }
    }
}

@frozen public enum ScrollTransitionPhase: Hashable, Sendable {
    case topLeading, identity, bottomTrailing
    public var isIdentity: Bool { self == .identity }
    public var value: Double {
        switch self {
        case .topLeading: return -1
        case .identity: return 0
        case .bottomTrailing: return 1
        }
    }
}

extension View {
    /// Rows look the way they do in the middle of the screen: on iOS 16 they do not change at its edges.
    nonisolated public func scrollTransition<E: VisualEffect>(
        _ configuration: ScrollTransitionConfiguration = .interactive, axis: Axis? = nil,
        transition: @escaping @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> E) -> some View {
        modifier(EncoreEffects(steps: transition(EmptyVisualEffect(), .identity)._encoreSteps))
    }

    nonisolated public func scrollTransition<E: VisualEffect>(
        topLeading: ScrollTransitionConfiguration, bottomTrailing: ScrollTransitionConfiguration, axis: Axis? = nil,
        transition: @escaping @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> E) -> some View {
        modifier(EncoreEffects(steps: transition(EmptyVisualEffect(), .identity)._encoreSteps))
    }
}
