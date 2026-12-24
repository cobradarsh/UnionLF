// Scrolling: ScrollPosition, and what finds the UIScrollView that a modifier is about.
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
    var kind: ((AnyHashable) -> (any Hashable & Sendable)?)?        // tells the IDs of the rows it is about from others

    init(view: (any Hashable & Sendable)? = nil, anchor: UnitPoint? = nil, side: Edge? = nil, x: CGFloat? = nil, y: CGFloat? = nil) {
        (self.view, self.anchor, self.side, self.x, self.y) = (view, anchor, side, x, y)
    }
    private static func only<ID: Hashable & Sendable>(_ type: ID.Type) -> (AnyHashable) -> (any Hashable & Sendable)? { { $0.base as? ID } }
    fileprivate func about<ID: Hashable & Sendable>(_ type: ID.Type) -> ScrollPosition {
        var new = self
        new.kind = Self.only(type)
        return new
    }
    fileprivate mutating func go(_ next: ScrollPosition) {
        let (count, old) = (request, kind)
        self = next
        (request, kind) = (count &+ 1, next.kind ?? old)
    }
    fileprivate var isSet: Bool { view != nil || side != nil || x != nil || y != nil }
}

extension ScrollPosition {
    public init(id: some Hashable & Sendable, anchor: UnitPoint? = nil) { self = ScrollPosition(view: id, anchor: anchor).about(type(of: id)) }
    public init(idType: (some Hashable & Sendable).Type = Never.self) { self = ScrollPosition(view: nil).about(idType) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, edge: Edge) { self = ScrollPosition(side: edge).about(idType) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, point: CGPoint) { self = ScrollPosition(x: point.x, y: point.y).about(idType) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, x: CGFloat, y: CGFloat) { self = ScrollPosition(view: nil, x: x, y: y).about(idType) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, x: CGFloat) { self = ScrollPosition(view: nil, x: x).about(idType) }
    public init(idType: (some Hashable & Sendable).Type = Never.self, y: CGFloat) { self = ScrollPosition(view: nil, y: y).about(idType) }
}

extension ScrollPosition {
    public mutating func scrollTo(id: some Hashable & Sendable, anchor: UnitPoint? = nil) { go(ScrollPosition(view: id, anchor: anchor).about(type(of: id))) }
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

@_silgen_name("encore_set_stop") private func setStop(_ scroll: UIScrollView, _ stop: (@convention(block) (UIScrollView, CGPoint, UnsafeMutablePointer<CGPoint>) -> Void)?)

/// Sits behind the scroll view that the modifier describes, finds the UIScrollView of it, and moves that.
final class EncoreScrollFinder: UIView {
    var move: (() -> Void)?
    var touched: (() -> Void)?          // the user moves it
    var moved: (() -> Void)?            // it is at another place, or its content has another size
    /// Names the place where it stops after the user has let it go. It gets the place where the finger came, the one where it would stop by
    /// itself, and the speed in points per millisecond.
    var stop: ((_ scroll: UIScrollView, _ from: CGPoint, _ to: CGPoint, _ speed: CGPoint) -> CGPoint)? {
        didSet {
            guard let known, stop != nil || oldValue != nil else { return }
            guard stop != nil else { return setStop(known, nil) }
            setStop(known) { [weak self] scroll, speed, place in
                guard let self, let stop = self.stop else { return }
                place.pointee = stop(scroll, self.start, place.pointee, speed)
            }
        }
    }
    private var start = CGPoint.zero
    private var watch: [NSKeyValueObservation] = []
    private weak var known: UIScrollView?
    private(set) var finds = 0          // goes up when it has found one, also the same once more

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { later() } else { leave() }
    }
    private func leave() {
        known?.panGestureRecognizer.removeTarget(self, action: #selector(pan))
        stop = nil
        (watch, known) = ([], nil)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if known == nil { later() }
    }
    func later() { DispatchQueue.main.async { [weak self] in self?.move?() } }

    func scrollView() -> UIScrollView? {
        if let known, known.window != nil, known.window === window { return known }
        leave()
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
        guard let found = known else { return nil }
        finds += 1
        watch = [found.observe(\.contentOffset) { [weak self] scroll, _ in
            if scroll.isDragging { DispatchQueue.main.async { self?.touched?() } }
            self?.moved?()
        }, found.observe(\.contentSize) { [weak self] _, _ in self?.moved?() }]
        found.panGestureRecognizer.addTarget(self, action: #selector(pan))
        return found
    }
    @objc private func pan(_ pan: UIPanGestureRecognizer) {
        guard let scroll = pan.view as? UIScrollView, scroll === known else { return }
        if pan.state == .began { start = scroll.contentOffset }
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
        view.touched = { if !position.user { var now = position; now.go(ScrollPosition(view: nil)); (now.user, now.request, now.anchor) = (true, position.request, position.anchor); position = now } }
        guard !next.user, next.isSet, next != state.done else {
            view.move = { [weak view] in _ = view?.scrollView() }           // nowhere to go, but it has to notice when the user moves it
            view.later()
            return
        }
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
        modifier(EncoreScrollPlace(position: position, anchor: anchor))
    }
}
private struct EncoreScrollPlace: ViewModifier {
    @Binding var position: ScrollPosition
    let anchor: UnitPoint?
    @State private var targets = EncoreTargets()

    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content.modifier(EncoreAroundRows(targets: targets, moved: {
                // Once the user has moved it, the position says which row is there.
                guard position.user, let kind = position.kind,
                      let id = targets.nearest(position.anchor ?? anchor).lazy.compactMap({ kind($0) }).first else { return }
                if let old = position.view, AnyHashable(old) == AnyHashable(id) { return }
                position.view = id
            }))
            .background(EncoreScrollDriver(position: $position, anchor: anchor, reader: reader).allowsHitTesting(false))
        }
    }
}

extension ScrollPhase {
    public var isScrolling: Bool {
        if case .idle = self { return false }
        return true
    }
}
