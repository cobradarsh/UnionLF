// Where the rows of a scroll view are: scrollTargetLayout, and what depends on it: scrollPosition(id:), scrollTargetBehavior,
// onScrollTargetVisibilityChange and ScrollPosition.viewID.
//
// iOS 16 tells nobody where the rows of a stack are. The modifiers around a scroll view put an EncoreTargets into the environment. A stack
// that is marked with scrollTargetLayout then gets the same rows once more, each with a view behind it that says where the row is. Without
// such a modifier around it, or when its rows cannot be told apart, the stack stays as it is.
import SwiftUI
import UIKit

/// A row can have two IDs, one from ForEach and one from id(_:). The type that is asked for tells which one is meant.
typealias EncoreRow = (ids: [AnyHashable], frame: CGRect)

/// The rows of one stack.
@MainActor final class EncoreStack {
    nonisolated let space = UUID()
    fileprivate var rows: [ObjectIdentifier: EncoreRow] = [:]
    fileprivate weak var back: UIView?                  // behind the stack and as large as it
    fileprivate var targets: [EncoreTargets] = []
    nonisolated init() {}

    fileprivate func put(_ key: AnyObject, _ ids: [AnyHashable], _ frame: CGRect) {
        rows[ObjectIdentifier(key)] = (ids, frame)
        targets.forEach { $0.tell() }
    }
    fileprivate func remove(_ key: AnyObject) {
        rows[ObjectIdentifier(key)] = nil
        targets.forEach { $0.tell() }
    }
    fileprivate var scroll: UIScrollView? { back?.encoreScrollView }
}
extension UIView {
    /// The scroll view that it is in.
    fileprivate var encoreScrollView: UIScrollView? {
        var next = superview
        while let view = next {
            if let scroll = view as? UIScrollView { return scroll }
            next = view.superview
        }
        return nil
    }
}

/// What a modifier around a scroll view gets to know of its rows. One around another scroll view hears of the rows of both, so each looks
/// only at the stacks of its own.
@MainActor final class EncoreTargets {
    private struct Entry { weak var stack: EncoreStack? }
    private var stacks: [Entry] = []
    private var waiting = false
    weak var scroll: UIScrollView?
    weak var follower: EncoreScrollFinder?              // what it moves is asked for again when a row or the scroll view moves
    nonisolated init() {}

    fileprivate func add(_ stack: EncoreStack) {
        stacks.removeAll { $0.stack == nil }
        if !stacks.contains(where: { $0.stack === stack }) { stacks.append(Entry(stack: stack)) }
        tell()
    }
    /// Once for all changes of a turn of the main loop.
    func tell() {
        guard !waiting else { return }
        waiting = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.waiting = false
            self.follower?.move?()
        }
    }

    var isHorizontal: Bool {
        guard let scroll else { return false }
        return scroll.contentSize.width > scroll.bounds.width + 1 && scroll.contentSize.height <= scroll.bounds.height + 1
    }
    /// The part of the content that is on the screen and not under a bar.
    var visible: CGRect {
        guard let scroll else { return .zero }
        return scroll.bounds.inset(by: scroll.adjustedContentInset)
    }
    /// From the first to the last, where they are in the content.
    var rows: [EncoreRow] {
        guard let scroll else { return [] }
        var found: [AnyHashable: EncoreRow] = [:]
        for entry in stacks {
            guard let stack = entry.stack, let back = stack.back, stack.scroll === scroll else { continue }
            for row in stack.rows.values {
                let name = row.ids[0]
                var place = back.convert(row.frame, to: scroll)
                if let known = found[name] { place = place.union(known.frame) }
                found[name] = (ids: row.ids, frame: place)
            }
        }
        let horizontal = isHorizontal
        return found.values.sorted { one, other in
            let (a, b) = (one.frame, other.frame)
            return horizontal ? (a.minX, a.minY) < (b.minX, b.minY) : (a.minY, a.minX) < (b.minY, b.minX)
        }
    }
    /// The IDs of the row that is closest to where the scroll view would show a row with this anchor.
    func nearest(_ anchor: UnitPoint?) -> [AnyHashable] {
        let area = visible
        let horizontal = isHorizontal
        let part: CGFloat = horizontal ? anchor?.x ?? 0 : anchor?.y ?? 0
        let place: CGFloat = horizontal ? area.minX + part * area.width : area.minY + part * area.height
        func away(_ row: EncoreRow) -> CGFloat {
            let start: CGFloat = horizontal ? row.frame.minX : row.frame.minY
            let length: CGFloat = horizontal ? row.frame.width : row.frame.height
            return abs(start + part * length - place)
        }
        return rows.min { away($0) < away($1) }?.ids ?? []
    }
}

private struct EncoreTargetList: Equatable {
    var all: [EncoreTargets] = []
    static func == (one: EncoreTargetList, other: EncoreTargetList) -> Bool { one.all.elementsEqual(other.all, by: ===) }
}
private struct EncoreTargetsKey: EnvironmentKey { static var defaultValue: EncoreTargetList { EncoreTargetList() } }
extension EnvironmentValues {
    fileprivate var encoreTargets: EncoreTargetList {
        get { self[EncoreTargetsKey.self] }
        set { self[EncoreTargetsKey.self] = newValue }
    }
}

// MARK: - The stack

/// Behind a row.
private struct EncorePlace: View {
    final class Key { nonisolated init() {} }
    let ids: [AnyHashable]
    let stack: EncoreStack
    @State private var key = Key()

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: CoordinateSpace.named(stack.space))
            Color.clear.onAppear { stack.put(key, ids, frame) }.onChange(of: frame) { stack.put(key, ids, $0) }.onDisappear { stack.remove(key) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Behind a stack.
private struct EncoreStackBack: UIViewRepresentable {
    let stack: EncoreStack
    let targets: [EncoreTargets]
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        (stack.back, stack.targets) = (view, targets)
        targets.forEach { $0.add(stack) }
    }
}

/// The names of types. That of a large one takes long to make.
@MainActor private enum EncoreNames {
    static var known: [ObjectIdentifier: String] = [:]
    static func name(_ type: Any.Type) -> String {
        if let name = known[ObjectIdentifier(type)] { return name }
        let name = String(describing: type)
        known[ObjectIdentifier(type)] = name
        return name
    }
}

/// The ID that a view got from id(_:).
@MainActor private func ownID(_ view: Any) -> [AnyHashable] {
    let fields = Mirror(reflecting: view)
    let type = EncoreNames.name(Swift.type(of: view))
    if type.hasPrefix("IDView<") { return (fields.descendant("id") as? any Hashable).map { [AnyHashable($0)] } ?? [] }
    return type.hasPrefix("ModifiedContent<") ? fields.descendant("content").map(ownID) ?? [] : []
}

@MainActor private protocol EncoreRepeated { func encoreMarked(_ stack: EncoreStack) -> (any View)? }
extension ForEach: EncoreRepeated where Content: View {
    fileprivate func encoreMarked(_ stack: EncoreStack) -> (any View)? {
        let build = content
        let type = EncoreNames.name(Content.self)
        let named = type.contains("IDView<"), nested = type.contains("ForEach<")
        func row(_ element: Data.Element, _ id: AnyHashable) -> some View {
            let view = build(element)
            return view.background(EncorePlace(ids: [id] + (named ? ownID(view) : []), stack: stack))
        }
        /// One that holds rows of its own.
        func rows(_ element: Data.Element, _ id: AnyHashable) -> AnyView {
            if let inner = marked(build(element), stack) { return AnyView(inner) }
            return AnyView(row(element, id))
        }
        if let generator = Mirror(reflecting: self).descendant("idGenerator"),
           let path = Mirror(reflecting: generator).children.first?.value as? KeyPath<Data.Element, ID> {
            if nested { return ForEach<Data, ID, AnyView>(data, id: path) { rows($0, AnyHashable($0[keyPath: path])) } }
            return ForEach<Data, ID, _>(data, id: path) { row($0, AnyHashable($0[keyPath: path])) }
        }
        // Rows that are only counted.
        guard let numbers = data as? Range<Int> else { return nil }
        if nested { return ForEach<Range<Int>, Int, AnyView>(numbers, id: \.self) { rows($0 as! Data.Element, AnyHashable($0)) } }
        return ForEach<Range<Int>, Int, _>(numbers, id: \.self) { row($0 as! Data.Element, AnyHashable($0)) }
    }
}

@MainActor private func joined(_ first: some View, _ second: some View) -> any View { TupleView((first, second)) }
@MainActor private func changed(_ view: some View, with modifier: some ViewModifier) -> any View { view.modifier(modifier) }
@MainActor private func erased(_ view: any View) -> AnyView { AnyView(view) }
@MainActor private func section(_ header: some View, _ content: some View, _ footer: some View) -> any View { Section { content } header: { header } footer: { footer } }

/// The same rows, each of which says where it is; nothing if a view of this type has none that can be told apart. The answer may only depend on
/// the type: a stack that gets rows of another type is built anew.
@MainActor private func marked(_ value: Any, _ stack: EncoreStack) -> (any View)? {
    if let rows = value as? any EncoreRepeated { return rows.encoreMarked(stack) }
    let type = EncoreNames.name(Swift.type(of: value))
    guard type.contains("ForEach<") || type.contains("IDView<"), let view = value as? any View else { return nil }
    let fields = Mirror(reflecting: value)
    if type.hasPrefix("TupleView<"), let tuple = fields.descendant("value") {
        var all: any View = EmptyView(), found = false
        for part in Mirror(reflecting: tuple).children.reversed() {
            if let rows = marked(part.value, stack) { (all, found) = (joined(rows, all), true); continue }
            guard let plain = part.value as? any View else { return nil }
            all = joined(plain, all)
        }
        return found ? all : nil
    }
    if type.hasPrefix("Group<") { return fields.descendant("content").flatMap { marked($0, stack) } }
    if type.hasPrefix("Optional<") {
        guard let own = fields.children.first else { return AnyView(EmptyView()) }
        return erased(marked(own.value, stack) ?? view)
    }
    if type.hasPrefix("_ConditionalContent<") {
        guard let storage = fields.children.first, let own = Mirror(reflecting: storage.value).children.first else { return erased(view) }
        return erased(marked(own.value, stack) ?? view)
    }
    if type.hasPrefix("ModifiedContent<"), let modifier = fields.descendant("modifier") as? any ViewModifier {
        guard let content = fields.descendant("content"), let rows = marked(content, stack) else { return nil }
        return changed(rows, with: modifier)
    }
    if type.hasPrefix("Section<"), let header = fields.descendant("header") as? any View, let footer = fields.descendant("footer") as? any View {
        guard let content = fields.descendant("content"), let rows = marked(content, stack) else { return nil }
        return section(header, rows, footer)
    }
    if type.hasPrefix("IDView<") { return changed(view, with: EncorePlaced(ids: ownID(value), stack: stack)) }
    return nil
}
private struct EncorePlaced: ViewModifier {
    let ids: [AnyHashable]
    let stack: EncoreStack
    @ViewBuilder func body(content: Content) -> some View {
        if ids.isEmpty { content } else { content.background(EncorePlace(ids: ids, stack: stack)) }
    }
}

/// What a stack is made with, as iOS 16.5 keeps it: a tree of the layout ("root") and the content.
private struct EncoreParts {
    private(set) var content: Any?
    private var fields: [String: Any] = [:]
    init(_ stack: Any) {
        let whole = Mirror(reflecting: stack)
        guard let made = whole.descendant("tree") ?? whole.descendant("_tree") else { return }
        let tree = Mirror(reflecting: made)
        content = tree.descendant("content")
        if let root = tree.descendant("root") { gather(root) }
    }
    private mutating func gather(_ value: Any) {
        for child in Mirror(reflecting: value).children {
            guard let name = child.label else { continue }
            if name == "base" { gather(child.value) } else { fields[name] = child.value }
        }
    }
    func field<Value>(_ name: String) -> Value? { fields[name] as? Value }
}

@MainActor private protocol EncoreStacked { func encoreMarked(_ stack: EncoreStack) -> (any View)? }
extension LazyVStack: EncoreStacked {
    fileprivate func encoreMarked(_ stack: EncoreStack) -> (any View)? {
        let parts = EncoreParts(self)
        let spacing: CGFloat? = parts.field("spacing")
        guard let alignment: HorizontalAlignment = parts.field("alignment"), let pinned: PinnedScrollableViews = parts.field("pinnedViews"),
              let rows = parts.content.flatMap({ marked($0, stack) }) else { return nil }
        func made(_ rows: some View) -> any View { LazyVStack<_>(alignment: alignment, spacing: spacing, pinnedViews: pinned) { rows } }
        return made(rows)
    }
}
extension LazyHStack: EncoreStacked {
    fileprivate func encoreMarked(_ stack: EncoreStack) -> (any View)? {
        let parts = EncoreParts(self)
        let spacing: CGFloat? = parts.field("spacing")
        guard let alignment: VerticalAlignment = parts.field("alignment"), let pinned: PinnedScrollableViews = parts.field("pinnedViews"),
              let rows = parts.content.flatMap({ marked($0, stack) }) else { return nil }
        func made(_ rows: some View) -> any View { LazyHStack<_>(alignment: alignment, spacing: spacing, pinnedViews: pinned) { rows } }
        return made(rows)
    }
}
extension LazyVGrid: EncoreStacked {
    fileprivate func encoreMarked(_ stack: EncoreStack) -> (any View)? {
        let parts = EncoreParts(self)
        let spacing: CGFloat? = parts.field("spacing")
        guard let columns: [GridItem] = parts.field("columns"), let alignment: HorizontalAlignment = parts.field("alignment"),
              let pinned: PinnedScrollableViews = parts.field("pinnedViews"), let rows = parts.content.flatMap({ marked($0, stack) }) else { return nil }
        func made(_ rows: some View) -> any View { LazyVGrid<_>(columns: columns, alignment: alignment, spacing: spacing, pinnedViews: pinned) { rows } }
        return made(rows)
    }
}
extension LazyHGrid: EncoreStacked {
    fileprivate func encoreMarked(_ stack: EncoreStack) -> (any View)? {
        let parts = EncoreParts(self)
        let spacing: CGFloat? = parts.field("spacing")
        guard let lines: [GridItem] = parts.field("rows"), let alignment: VerticalAlignment = parts.field("alignment"),
              let pinned: PinnedScrollableViews = parts.field("pinnedViews"), let rows = parts.content.flatMap({ marked($0, stack) }) else { return nil }
        func made(_ rows: some View) -> any View { LazyHGrid<_>(rows: lines, alignment: alignment, spacing: spacing, pinnedViews: pinned) { rows } }
        return made(rows)
    }
}
extension VStack: EncoreStacked {
    fileprivate func encoreMarked(_ stack: EncoreStack) -> (any View)? {
        let parts = EncoreParts(self)
        let spacing: CGFloat? = parts.field("spacing")
        guard let alignment: HorizontalAlignment = parts.field("alignment"), let rows = parts.content.flatMap({ marked($0, stack) }) else { return nil }
        func made(_ rows: some View) -> any View { VStack<_>(alignment: alignment, spacing: spacing) { rows } }
        return made(rows)
    }
}
extension HStack: EncoreStacked {
    fileprivate func encoreMarked(_ stack: EncoreStack) -> (any View)? {
        let parts = EncoreParts(self)
        let spacing: CGFloat? = parts.field("spacing")
        guard let alignment: VerticalAlignment = parts.field("alignment"), let rows = parts.content.flatMap({ marked($0, stack) }) else { return nil }
        func made(_ rows: some View) -> any View { HStack<_>(alignment: alignment, spacing: spacing) { rows } }
        return made(rows)
    }
}

private struct EncoreTargetLayout<Whole: View>: View {
    let whole: Whole
    let isEnabled: Bool
    @Environment(\.encoreTargets) private var targets
    @State private var stack = EncoreStack()

    var body: some View {
        if isEnabled, !targets.all.isEmpty, let marked = known(whole) {
            AnyView(marked).coordinateSpace(name: stack.space).background(EncoreStackBack(stack: stack, targets: targets.all).allowsHitTesting(false))
        } else {
            whole
        }
    }
    /// The stack itself, or one that has got padding or the like.
    private func known(_ value: Any) -> (any View)? {
        if let stacked = value as? any EncoreStacked { return stacked.encoreMarked(stack) }
        let fields = Mirror(reflecting: value)
        guard let modifier = fields.descendant("modifier") as? any ViewModifier, let content = fields.descendant("content"),
              let inner = known(content) else { return nil }
        return changed(inner, with: modifier)
    }
}

extension View {
    nonisolated public func scrollTargetLayout(isEnabled: Bool = true) -> some View { EncoreTargetLayout(whole: self, isEnabled: isEnabled) }
}

// MARK: - Around the scroll view

/// Behind a scroll view: says when it moves or when its rows change.
private struct EncoreFollower: UIViewRepresentable {
    let targets: EncoreTargets
    let ready: ((EncoreScrollFinder, UIScrollView) -> Void)?
    let moved: () -> Void
    func makeUIView(context: Context) -> EncoreScrollFinder {
        let view = EncoreScrollFinder()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: EncoreScrollFinder, context: Context) {
        let targets = targets, moved = moved, ready = ready
        targets.follower = view
        view.moved = { [weak targets] in targets?.tell() }
        view.move = { [weak view] in
            guard let view, let scroll = view.scrollView() else { return }
            targets.scroll = scroll
            ready?(view, scroll)
            moved()
        }
        view.later()
    }
}
struct EncoreAroundRows: ViewModifier {
    let targets: EncoreTargets
    var ready: ((EncoreScrollFinder, UIScrollView) -> Void)?
    let moved: () -> Void
    @Environment(\.encoreTargets) private var outer

    init(targets: EncoreTargets, ready: ((EncoreScrollFinder, UIScrollView) -> Void)? = nil, moved: @escaping () -> Void) {
        (self.targets, self.ready, self.moved) = (targets, ready, moved)
    }
    func body(content: Content) -> some View {
        content.environment(\.encoreTargets, EncoreTargetList(all: outer.all + [targets]))
            .background(EncoreFollower(targets: targets, ready: ready, moved: moved).allowsHitTesting(false))
    }
}

private struct EncoreVisibleRows<ID: Hashable>: ViewModifier {
    final class Last { var ids: [ID] = []; nonisolated init() {} }
    let threshold: Double
    let action: ([ID]) -> Void
    @State private var targets = EncoreTargets()
    @State private var last = Last()

    func body(content: Content) -> some View {
        content.modifier(EncoreAroundRows(targets: targets, moved: {
            let area = targets.visible
            func isVisible(_ frame: CGRect) -> Bool {
                let seen = frame.intersection(area), size = frame.width * frame.height
                return !seen.isNull && size > 0 && seen.width * seen.height / size >= CGFloat(threshold) - 0.001
            }
            let ids = targets.rows.filter { isVisible($0.frame) }.compactMap { row in row.ids.lazy.compactMap { $0.base as? ID }.first }
            guard ids != last.ids else { return }
            last.ids = ids
            action(ids)
        }))
    }
}

/// Which row a scroll view shows, as its owner and the user want it.
@MainActor private final class EncoreShown<ID: Hashable> {
    var id: ID?                 // where the scroll view was sent or was moved to
    var byUser = false
    nonisolated init() {}
}
private struct EncorePositionByID<ID: Hashable>: ViewModifier {
    @Binding var id: ID?
    let anchor: UnitPoint?
    @State private var targets = EncoreTargets()
    @State private var shown = EncoreShown<ID>()

    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content.modifier(EncoreAroundRows(targets: targets, moved: {
                if targets.scroll?.isDragging == true { shown.byUser = true }
                guard shown.byUser, let next = targets.nearest(anchor).lazy.compactMap({ $0.base as? ID }).first, next != shown.id else { return }
                shown.id = next
                id = next
            }))
            .background(EncoreSender(id: id, anchor: anchor, reader: reader, shown: shown).allowsHitTesting(false))
        }
    }
}
private struct EncoreSender<ID: Hashable>: UIViewRepresentable {
    let id: ID?
    let anchor: UnitPoint?
    let reader: ScrollViewProxy
    let shown: EncoreShown<ID>
    func makeUIView(context: Context) -> EncoreScrollFinder {
        let view = EncoreScrollFinder()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: EncoreScrollFinder, context: Context) {
        let animation = context.transaction.animation, reader = reader, anchor = anchor, shown = shown
        guard let id else { (shown.id, view.move) = (nil, nil); return }
        guard id != shown.id else { return }
        view.move = { [weak view] in
            guard let view, view.window != nil, id != shown.id else { return }
            let first = shown.id == nil && !shown.byUser
            (shown.id, shown.byUser, view.move) = (id, false, nil)
            if let animation, !first { withAnimation(animation) { reader.scrollTo(id, anchor: anchor) } } else { reader.scrollTo(id, anchor: anchor) }
        }
        view.later()
    }
}

extension View {
    nonisolated public func scrollPosition<ID: Hashable>(id: Binding<ID?>, anchor: UnitPoint? = nil) -> some View { modifier(EncorePositionByID(id: id, anchor: anchor)) }

    nonisolated public func onScrollTargetVisibilityChange<ID: Hashable>(idType: ID.Type, threshold: Double = 0.5, _ action: @escaping ([ID]) -> Void) -> some View {
        modifier(EncoreVisibleRows(threshold: threshold, action: action))
    }
}

// MARK: - Where a scroll view stops

public struct ScrollTarget: Hashable, Sendable {
    public var rect: CGRect
    public var anchor: UnitPoint?
    init(rect: CGRect, anchor: UnitPoint? = nil) { (self.rect, self.anchor) = (rect, anchor) }

    public static func == (one: ScrollTarget, other: ScrollTarget) -> Bool { one.rect == other.rect && one.anchor == other.anchor }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(rect.origin.x); hasher.combine(rect.origin.y); hasher.combine(rect.size.width); hasher.combine(rect.size.height); hasher.combine(anchor)
    }
}

public struct ScrollTargetBehaviorProperties: Equatable, Sendable {
    public var limitsScrolls = false
    public init() {}
}
public struct ScrollTargetBehaviorPropertiesContext: @unchecked Sendable {
    public let environment: EnvironmentValues
    public let axes: Axis.Set
}
public struct _ScrollTargetBehaviorEnvironmentContext: Sendable {}

/// Places are counted from the start of the content.
@dynamicMemberLookup public struct ScrollTargetBehaviorContext: @unchecked Sendable {
    public let originalTarget: ScrollTarget
    public let velocity: CGVector
    public let contentSize: CGSize
    public let containerSize: CGSize
    public let axes: Axis.Set
    let environment: EnvironmentValues
    let rows: [CGRect]
    public subscript<T>(dynamicMember keyPath: KeyPath<EnvironmentValues, T>) -> T { environment[keyPath: keyPath] }
}

public protocol ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: Self.TargetContext)
    func properties(context: Self.PropertiesContext) -> Self.Properties
    typealias TargetContext = ScrollTargetBehaviorContext
    typealias Properties = ScrollTargetBehaviorProperties
    typealias PropertiesContext = ScrollTargetBehaviorPropertiesContext
    static func _makeInputs(_ behavior: _GraphValue<Self>, inputs: inout _ViewInputs)
    func _updateEnvironment(_ env: inout EnvironmentValues, context: _ScrollTargetBehaviorEnvironmentContext)
}
extension ScrollTargetBehavior {
    public func properties(context: Self.PropertiesContext) -> Self.Properties { ScrollTargetBehaviorProperties() }
    public static func _makeInputs(_ behavior: _GraphValue<Self>, inputs: inout _ViewInputs) {}
    public func _updateEnvironment(_ env: inout EnvironmentValues, context: _ScrollTargetBehaviorEnvironmentContext) {}
}

/// Pages as large as the scroll view. UIKit does this by itself; the function is for behaviours of an app that build on it.
public struct PagingScrollTargetBehavior: ScrollTargetBehavior, Sendable {
    public init() {}
    public func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        func page(_ place: CGFloat, _ start: CGFloat, _ length: CGFloat) -> CGFloat {
            guard length > 0 else { return place }
            let now = (start / length).rounded()
            return min(max((place / length).rounded(), now - 1), now + 1) * length
        }
        let start = context.originalTarget.rect
        if context.axes.contains(.horizontal) { target.rect.origin.x = page(target.rect.minX, start.minX, context.containerSize.width) }
        if context.axes.contains(.vertical) { target.rect.origin.y = page(target.rect.minY, start.minY, context.containerSize.height) }
    }
    public static func _makeInputs(_ behavior: _GraphValue<PagingScrollTargetBehavior>, inputs: inout _ViewInputs) {}
    public func properties(context: PropertiesContext) -> Properties {
        var limited = ScrollTargetBehaviorProperties()
        limited.limitsScrolls = true
        return limited
    }
}

/// Stops where a row begins.
public struct ViewAlignedScrollTargetBehavior: ScrollTargetBehavior, Sendable {
    public struct LimitBehavior: Sendable {
        fileprivate enum Kind { case automatic, few, one, never }
        fileprivate let kind: Kind
        public static var automatic: LimitBehavior { LimitBehavior(kind: .automatic) }
        public static var always: LimitBehavior { LimitBehavior(kind: .few) }
        public static var alwaysByFew: LimitBehavior { LimitBehavior(kind: .few) }
        public static var alwaysByOne: LimitBehavior { LimitBehavior(kind: .one) }
        public static var never: LimitBehavior { LimitBehavior(kind: .never) }
    }
    private let limit: LimitBehavior
    public init(limitBehavior: LimitBehavior = .automatic) { limit = limitBehavior }

    public func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        func align(_ place: CGFloat, _ start: CGFloat, _ speed: CGFloat, _ length: CGFloat, _ rows: [(start: CGFloat, length: CGFloat)]) -> CGFloat {
            let edges = Array(Set(rows.map { $0.start.rounded() })).sorted()
            func closest(_ place: CGFloat) -> Int? { edges.indices.min { abs(edges[$0] - place) < abs(edges[$1] - place) } }
            guard let from = closest(start), var to = closest(place) else { return place }
            if to == from, abs(speed) > 200 { to += speed > 0 ? 1 : -1 }            // a flick goes on to the next row
            var most = edges.count
            switch limit.kind {
            case .one: most = 1
            case .never: break
            case .automatic, .few:                                                  // as many as fit
                if limit.kind == .automatic, context.environment.horizontalSizeClass != .compact { break }
                var shortest = length
                for row in rows where row.length > 0 { shortest = min(shortest, row.length) }
                most = max(Int(length / max(shortest, 1)), 1)
            }
            return edges[min(max(to, from - most, 0), from + most, edges.count - 1)]
        }
        let start = context.originalTarget.rect, rows = context.rows
        if context.axes.contains(.horizontal) {
            target.rect.origin.x = align(target.rect.minX, start.minX, context.velocity.dx, context.containerSize.width, rows.map { ($0.minX, $0.width) })
        }
        if context.axes.contains(.vertical) {
            target.rect.origin.y = align(target.rect.minY, start.minY, context.velocity.dy, context.containerSize.height, rows.map { ($0.minY, $0.height) })
        }
    }
    public static func _makeInputs(_ behavior: _GraphValue<ViewAlignedScrollTargetBehavior>, inputs: inout _ViewInputs) {}
    public func _updateEnvironment(_ env: inout EnvironmentValues, context: _ScrollTargetBehaviorEnvironmentContext) {}
    public func properties(context: PropertiesContext) -> Properties {
        var limited = ScrollTargetBehaviorProperties()
        switch limit.kind {
        case .automatic: limited.limitsScrolls = context.environment.horizontalSizeClass == .compact
        case .few, .one: limited.limitsScrolls = true
        case .never: break
        }
        return limited
    }
}

@frozen public struct AnyScrollTargetBehavior: ScrollTargetBehavior, @unchecked Sendable {
    public var base: any ScrollTargetBehavior
    @inlinable public init(_ base: some ScrollTargetBehavior) { self.base = base }
    @inlinable public func updateTarget(_ target: inout ScrollTarget, context: TargetContext) { base.updateTarget(&target, context: context) }
    @inlinable public func _updateEnvironment(_ env: inout EnvironmentValues, context: _ScrollTargetBehaviorEnvironmentContext) { base._updateEnvironment(&env, context: context) }
    @inlinable public func properties(context: PropertiesContext) -> Properties { base.properties(context: context) }
}

private struct EncoreSnapping: ViewModifier {
    let behavior: any ScrollTargetBehavior
    @State private var targets = EncoreTargets()
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        content.modifier(EncoreAroundRows(targets: targets, ready: { finder, scroll in
            let paging = behavior is PagingScrollTargetBehavior || (behavior as? AnyScrollTargetBehavior)?.base is PagingScrollTargetBehavior
            if scroll.isPagingEnabled != paging { scroll.isPagingEnabled = paging }
            finder.released = paging ? nil : { scroll, start, speed in stop(scroll, start, speed) }
        }, moved: {}))
    }

    /// The scroll view would run on to a place that follows from its speed. The behaviour may name another one.
    private func stop(_ scroll: UIScrollView, _ start: CGPoint, _ finger: CGPoint) {
        let inset = scroll.adjustedContentInset, size = scroll.bounds.inset(by: inset).size, now = scroll.contentOffset
        let low = CGPoint(x: -inset.left, y: -inset.top)
        let high = CGPoint(x: max(low.x, scroll.contentSize.width - scroll.bounds.width + inset.right),
                           y: max(low.y, scroll.contentSize.height - scroll.bounds.height + inset.bottom))
        let horizontal = high.x > low.x + 1, vertical = high.y > low.y + 1, rate = scroll.decelerationRate.rawValue, far = rate / (1 - rate) / 1000
        func inside(_ place: CGPoint) -> CGPoint {
            CGPoint(x: horizontal ? min(max(place.x, low.x), high.x) : now.x, y: vertical ? min(max(place.y, low.y), high.y) : now.y)
        }
        func target(_ offset: CGPoint) -> ScrollTarget { ScrollTarget(rect: CGRect(origin: CGPoint(x: offset.x - low.x, y: offset.y - low.y), size: size)) }
        let end = inside(CGPoint(x: now.x - finger.x * far, y: now.y - finger.y * far))
        var axes: Axis.Set = []
        if horizontal { axes.insert(.horizontal) }
        if vertical { axes.insert(.vertical) }
        var goal = target(end)
        behavior.updateTarget(&goal, context: ScrollTargetBehaviorContext(
            originalTarget: target(start), velocity: CGVector(dx: -finger.x, dy: -finger.y), contentSize: scroll.contentSize, containerSize: size,
            axes: axes, environment: environment, rows: targets.rows.map { $0.frame }))
        let anchor = goal.anchor ?? .topLeading
        let place = inside(CGPoint(x: goal.rect.minX + anchor.x * (goal.rect.width - size.width) + low.x, y: goal.rect.minY + anchor.y * (goal.rect.height - size.height) + low.y))
        if abs(place.x - end.x) > 0.5 || abs(place.y - end.y) > 0.5 { scroll.setContentOffset(place, animated: true) }
    }
}
extension View {
    nonisolated public func scrollTargetBehavior(_ behavior: some ScrollTargetBehavior) -> some View { modifier(EncoreSnapping(behavior: behavior)) }
}

// MARK: - scrollTransition

public struct ScrollTransitionConfiguration: Sendable {
    fileprivate enum Kind: Sendable { case identity, animated(Animation), interactive(UnitCurve) }
    fileprivate var kind: Kind
    fileprivate var limit: Threshold

    public static func animated(_ animation: Animation = .default) -> ScrollTransitionConfiguration {
        ScrollTransitionConfiguration(kind: .animated(animation), limit: .visible(0.2))
    }
    public static var animated: ScrollTransitionConfiguration { animated(.default) }
    public static func interactive(timingCurve: UnitCurve = .easeInOut) -> ScrollTransitionConfiguration {
        ScrollTransitionConfiguration(kind: .interactive(timingCurve), limit: .visible)
    }
    public static var interactive: ScrollTransitionConfiguration { interactive(timingCurve: .easeInOut) }
    public static var identity: ScrollTransitionConfiguration { ScrollTransitionConfiguration(kind: .identity, limit: .hidden) }
    public func animation(_ animation: Animation) -> ScrollTransitionConfiguration {
        var new = self
        if case .animated = kind { new.kind = .animated(animation) }
        return new
    }
    public func threshold(_ threshold: Threshold) -> ScrollTransitionConfiguration {
        var new = self
        new.limit = threshold
        return new
    }

    /// How much of the change there is when this part of the row is out of sight, from 0 to 1.
    fileprivate func amount(_ hidden: CGFloat, of length: CGFloat) -> Double {
        let wanted = limit.amount - limit.distance / Double(max(length, 1))
        let share = min(max(wanted, 0), 1), gone = Double(hidden)
        switch kind {
        case .identity: return 0
        case .animated: return gone > 1 - share ? 1 : 0
        case .interactive(let curve):
            guard share > 0 else { return gone >= 1 ? 1 : 0 }
            return curve.value(at: min(max((gone - (1 - share)) / share, 0), 1))
        }
    }
    fileprivate var switching: Animation? {
        if case .animated(let animation) = kind { return animation }
        return nil
    }
}

extension ScrollTransitionConfiguration {
    /// How much of a row has to be seen, and how many points less.
    public struct Threshold: Sendable {
        fileprivate var amount: Double
        fileprivate var distance = 0.0
        public static var visible: Threshold { Threshold(amount: 1) }
        public static var hidden: Threshold { Threshold(amount: 0) }
        public static var centered: Threshold { Threshold(amount: 0.5) }
        public static func visible(_ amount: Double) -> Threshold { Threshold(amount: amount) }
        public func interpolated(towards other: Threshold, amount: Double) -> Threshold {
            Threshold(amount: self.amount + (other.amount - self.amount) * amount, distance: distance + (other.distance - distance) * amount)
        }
        public func inset(by distance: Double) -> Threshold { Threshold(amount: amount, distance: self.distance + distance) }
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

/// How much of a row is out of sight at the start and at the end of the scroll view that it is in.
private struct EncoreHidden: Equatable { var before: CGFloat = 0, after: CGFloat = 0, length: CGFloat = 0 }

/// Behind a row, where none of its effects moves it.
private final class EncoreEdgeView: UIView {
    var axis: Axis?
    var changed: ((EncoreHidden) -> Void)?
    private var watch: NSKeyValueObservation?
    private weak var scroll: UIScrollView?
    private var last = EncoreHidden()

    override func didMoveToWindow() { super.didMoveToWindow(); look() }
    override func layoutSubviews() { super.layoutSubviews(); look() }
    func look() {
        let found = window == nil ? nil : encoreScrollView
        if found !== scroll || watch == nil {
            scroll = found
            watch = found?.observe(\.contentOffset) { [weak self] _, _ in self?.measure() }
        }
        measure()
    }
    private func measure() {
        guard let scroll, bounds.width > 0, bounds.height > 0 else { return }
        let area = scroll.bounds.inset(by: scroll.adjustedContentInset), own = convert(bounds, to: scroll)
        let horizontal: Bool
        if let axis { horizontal = axis == .horizontal } else {
            horizontal = scroll.contentSize.width > scroll.bounds.width + 1 && scroll.contentSize.height <= scroll.bounds.height + 1
        }
        let length = horizontal ? own.width : own.height
        var before = horizontal ? area.minX - own.minX : area.minY - own.minY
        var after = horizontal ? own.maxX - area.maxX : own.maxY - area.maxY
        if horizontal, scroll.effectiveUserInterfaceLayoutDirection == .rightToLeft { (before, after) = (after, before) }
        let now = EncoreHidden(before: min(max(before / length, 0), 1), after: min(max(after / length, 0), 1), length: length)
        guard now != last else { return }
        last = now
        DispatchQueue.main.async { [weak self] in           // SwiftUI may be at work right now
            guard let self else { return }
            self.changed?(self.last)
        }
    }
}
private struct EncoreEdge: UIViewRepresentable {
    let axis: Axis?
    let changed: (EncoreHidden) -> Void
    func makeUIView(context: Context) -> EncoreEdgeView {
        let view = EncoreEdgeView()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: EncoreEdgeView, context: Context) {
        (view.axis, view.changed) = (axis, changed)
        view.look()
    }
}

private struct EncoreScrollTransition: ViewModifier {
    let first: ScrollTransitionConfiguration, last: ScrollTransitionConfiguration, axis: Axis?
    let steps: @Sendable (ScrollTransitionPhase) -> [EncoreStep]
    @State private var hidden = EncoreHidden()

    func body(content: Content) -> some View {
        let atStart = hidden.before >= hidden.after, way = atStart ? first : last
        let amount = way.amount(atStart ? hidden.before : hidden.after, of: hidden.length)
        content.modifier(EncoreEffects(steps: EncoreStep.between(steps(.identity), steps(atStart ? .topLeading : .bottomTrailing), amount)))
            .animation(way.switching, value: way.switching == nil ? 0 : amount)
            .background(EncoreEdge(axis: axis) { hidden = $0 }.allowsHitTesting(false))
    }
}

extension View {
    nonisolated public func scrollTransition<E: VisualEffect>(
        _ configuration: ScrollTransitionConfiguration = .interactive, axis: Axis? = nil,
        transition: @escaping @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> E) -> some View {
        modifier(EncoreScrollTransition(first: configuration, last: configuration, axis: axis) { transition(EmptyVisualEffect(), $0)._encoreSteps })
    }

    nonisolated public func scrollTransition<E: VisualEffect>(
        topLeading: ScrollTransitionConfiguration, bottomTrailing: ScrollTransitionConfiguration, axis: Axis? = nil,
        transition: @escaping @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> E) -> some View {
        modifier(EncoreScrollTransition(first: topLeading, last: bottomTrailing, axis: axis) { transition(EmptyVisualEffect(), $0)._encoreSteps })
    }
}
