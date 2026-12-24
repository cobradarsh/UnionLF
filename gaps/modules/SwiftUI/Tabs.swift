// Tab and TabContent, shown by iOS 16's TabView through tabItem and tag.
import SwiftUI

@MainActor @preconcurrency public protocol TabContent<TabValue> {
    associatedtype TabValue: Hashable where TabValue == Body.TabValue
    associatedtype _IdentifiedView: View = _TabContentBodyAdaptor<Self>
    var _identifiedView: _IdentifiedView { get }
    associatedtype Body: TabContent
    var body: Body { get }
}

public struct _TabContentBodyAdaptor<C: TabContent>: View {
    let content: C
    public var body: C.Body._IdentifiedView { content.body._identifiedView }
}
extension TabContent where _IdentifiedView == _TabContentBodyAdaptor<Self> {
    public var _identifiedView: _TabContentBodyAdaptor<Self> { _TabContentBodyAdaptor(content: self) }
}

public struct TabContentBuilder<TabValue: Hashable> {
    public struct Content<C: TabContent>: View {
        let content: C
        public var body: some View { content._identifiedView }
    }
}

@frozen public struct _TupleTabContent<T: Hashable, U>: TabContent {
    public typealias TabValue = T
    public let _identifiedView: TupleView<U>
    public init(_ content: U) { _identifiedView = TupleView(content) }
    public var body: _TupleTabContent<T, U> { self }
}

public struct AnyTabContent<SelectionValue: Hashable>: TabContent {
    public typealias TabValue = SelectionValue
    public let _identifiedView: AnyView
    public init<T: TabContent>(_ tabContent: T) where SelectionValue == T.TabValue { _identifiedView = AnyView(tabContent._identifiedView) }
    public var body: AnyTabContent<SelectionValue> { self }
}

extension Optional: TabContent where Wrapped: TabContent {
    public typealias TabValue = Wrapped.TabValue
    public var _identifiedView: Wrapped._IdentifiedView? { self?._identifiedView }
    public var body: Wrapped? { self }
}
extension _ConditionalContent: TabContent where TrueContent: TabContent, FalseContent: TabContent, TrueContent.TabValue == FalseContent.TabValue {
    public typealias TabValue = TrueContent.TabValue
    public var _identifiedView: _ConditionalContent<TrueContent._IdentifiedView, FalseContent._IdentifiedView> {
        switch unsafeBitCast(self, to: Storage.self) {
        case .trueContent(let content): return ViewBuilder.buildEither(first: content._identifiedView)
        case .falseContent(let content): return ViewBuilder.buildEither(second: content._identifiedView)
        }
    }
    public var body: _ConditionalContent<TrueContent, FalseContent> { self }
}
extension Group: TabContent where Content: TabContent {
    public typealias TabValue = Content.TabValue
    public typealias Body = Group<Content>
    public var _identifiedView: Content._IdentifiedView { unsafeBitCast(self, to: Content.self)._identifiedView }
    public var body: Group<Content> { self }
}
extension ForEach: TabContent where Content: TabContent {
    public typealias TabValue = Content.TabValue
    public var _identifiedView: some View {
        ForEach<[Int], Int, Content._IdentifiedView>(Array(0..<data.count), id: \.self) { offset in
            content(data[data.index(data.startIndex, offsetBy: offset)])._identifiedView
        }
    }
    public var body: ForEach<Data, ID, Content> { self }
}

public struct TabRole: Hashable, Sendable {
    let kind: Int
    public static var search: TabRole { TabRole(kind: 0) }
}

public struct DefaultTabLabel: View {
    enum Source { case text(Text, image: Image), role(TabRole?) }
    let source: Source
    public var body: some View {
        switch source {
        case .text(let text, let image): Label { text } icon: { image }
        case .role(.some): Label("Search", systemImage: "magnifyingglass")
        case .role(nil): EmptyView()
        }
    }
}

public struct Tab<Value, Content, Label> {
    let value: Value?
    let content: Content
    let label: Label
}

extension Tab: TabContent where Value: Hashable, Content: View, Label: View {
    public typealias TabValue = Value
    @ViewBuilder public var _identifiedView: some View {
        if let value { content.tabItem { label }.tag(value) } else { content.tabItem { label } }
    }
    public var body: Tab<Value, Content, Label> { self }

    nonisolated init(_ value: Value?, _ source: DefaultTabLabel.Source, _ content: Content) where Label == DefaultTabLabel {
        self.init(value: value, content: content, label: DefaultTabLabel(source: source))
    }

    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image: String, value: Value, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
        self.init(value, .text(Text(title), image: Image(image)), content())
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
        self.init(value, .text(Text(title), image: Image(image)), content())
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol, T: Hashable>(_ title: S, image: String, value: T, @ViewBuilder content: () -> Content) where Value == T?, Label == DefaultTabLabel {
        self.init(.some(value), .text(Text(title), image: Image(image)), content())
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol, T: Hashable>(_ title: S, image: String, value: T, role: TabRole?, @ViewBuilder content: () -> Content) where Value == T?, Label == DefaultTabLabel {
        self.init(.some(value), .text(Text(title), image: Image(image)), content())
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, image: String, value: Value, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
        self.init(value, .text(Text(titleKey), image: Image(image)), content())
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, image: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
        self.init(value, .text(Text(titleKey), image: Image(image)), content())
    }
    nonisolated public init<T: Hashable>(_ titleKey: LocalizedStringKey, image: String, value: T, @ViewBuilder content: () -> Content) where Value == T?, Label == DefaultTabLabel {
        self.init(.some(value), .text(Text(titleKey), image: Image(image)), content())
    }
    nonisolated public init<T: Hashable>(_ titleKey: LocalizedStringKey, image: String, value: T, role: TabRole?, @ViewBuilder content: () -> Content) where Value == T?, Label == DefaultTabLabel {
        self.init(.some(value), .text(Text(titleKey), image: Image(image)), content())
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, value: Value, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
        self.init(value, .text(Text(title), image: Image(systemName: systemImage)), content())
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
        self.init(value, .text(Text(title), image: Image(systemName: systemImage)), content())
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol, T: Hashable>(_ title: S, systemImage: String, value: T, @ViewBuilder content: () -> Content) where Value == T?, Label == DefaultTabLabel {
        self.init(.some(value), .text(Text(title), image: Image(systemName: systemImage)), content())
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol, T: Hashable>(_ title: S, systemImage: String, value: T, role: TabRole?, @ViewBuilder content: () -> Content) where Value == T?, Label == DefaultTabLabel {
        self.init(.some(value), .text(Text(title), image: Image(systemName: systemImage)), content())
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, value: Value, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
        self.init(value, .text(Text(titleKey), image: Image(systemName: systemImage)), content())
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel {
        self.init(value, .text(Text(titleKey), image: Image(systemName: systemImage)), content())
    }
    nonisolated public init<T: Hashable>(_ titleKey: LocalizedStringKey, systemImage: String, value: T, @ViewBuilder content: () -> Content) where Value == T?, Label == DefaultTabLabel {
        self.init(.some(value), .text(Text(titleKey), image: Image(systemName: systemImage)), content())
    }
    nonisolated public init<T: Hashable>(_ titleKey: LocalizedStringKey, systemImage: String, value: T, role: TabRole?, @ViewBuilder content: () -> Content) where Value == T?, Label == DefaultTabLabel {
        self.init(.some(value), .text(Text(titleKey), image: Image(systemName: systemImage)), content())
    }
    nonisolated public init(value: Value, @ViewBuilder content: () -> Content) where Label == EmptyView { self.init(value: value, content: content(), label: EmptyView()) }
    nonisolated public init<V: Hashable>(value: V, @ViewBuilder content: () -> Content) where Value == V?, Label == EmptyView { self.init(value: .some(value), content: content(), label: EmptyView()) }
    nonisolated public init(value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, .role(role), content()) }
    nonisolated public init<V: Hashable>(value: V, role: TabRole?, @ViewBuilder content: () -> Content) where Value == V?, Label == DefaultTabLabel { self.init(.some(value), .role(role), content()) }
    nonisolated public init(value: Value, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.init(value: value, content: content(), label: label()) }
    nonisolated public init(value: Value, role: TabRole?, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.init(value: value, content: content(), label: label()) }
    nonisolated public init<V: Hashable>(value: V, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) where Value == V? { self.init(value: .some(value), content: content(), label: label()) }
    nonisolated public init<V: Hashable>(value: V, role: TabRole?, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) where Value == V? { self.init(value: .some(value), content: content(), label: label()) }
}

extension TabView {
    public init<C: TabContent>(selection: Binding<SelectionValue>, content: () -> C) where Content == TabContentBuilder<SelectionValue>.Content<C> {
        let tabs = content()
        self.init(selection: Optional(selection)) { TabContentBuilder<SelectionValue>.Content(content: tabs) }
    }
    public init<C: TabContent>(content: () -> C) where SelectionValue == Never, Content == TabContentBuilder<Never>.Content<C> {
        let tabs = content()
        self.init(selection: nil) { TabContentBuilder<Never>.Content(content: tabs) }
    }
}

/// The only place for tabs on an iPhone with iOS 16.
public struct TabBarOnlyTabViewStyle: TabViewStyle {
    let base = DefaultTabViewStyle()
    public init() {}
    nonisolated public static func _makeView<SelectionValue: Hashable>(value: _GraphValue<_TabViewValue<TabBarOnlyTabViewStyle, SelectionValue>>, inputs: _ViewInputs) -> _ViewOutputs {
        DefaultTabViewStyle._makeView(value: value[\.encoreDefault], inputs: inputs)
    }
    nonisolated public static func _makeViewList<SelectionValue: Hashable>(value: _GraphValue<_TabViewValue<TabBarOnlyTabViewStyle, SelectionValue>>, inputs: _ViewListInputs) -> _ViewListOutputs {
        DefaultTabViewStyle._makeViewList(value: value[\.encoreDefault], inputs: inputs)
    }
}
extension _TabViewValue where Style == TabBarOnlyTabViewStyle {
    var encoreDefault: _TabViewValue<DefaultTabViewStyle, SelectionValue> { unsafeBitCast(self, to: _TabViewValue<DefaultTabViewStyle, SelectionValue>.self) }
}
