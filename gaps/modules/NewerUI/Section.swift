// SwiftUI's Section as apps have it that were built with Xcode 26. Since iOS 17 a section knows whether it is open, and these apps put
// sections together by themselves, with this fourth value: they stop if the type has room for three as on iOS 16. encore-patch lets apps ask
// for this type (kOwnTypes in patcher/rewrite.cpp). It is called NewerUI.Section, since iOS 16's is needed to show it. The name of the module
// matters: Swift abbreviates words that come again in a name by their number, and like "SwiftUI" it has seven letters in two words.
import SwiftUI
import SwiftUIStub

public struct Section<Parent, Content, Footer> {
    var header: Parent
    var content: Content
    var footer: Footer
    var isExpanded: Binding<Bool>?

    public static func create(isExpanded: Binding<Bool>?, content: Content, header: Parent, footer: Footer) -> Section {
        Section(header: header, content: content, footer: footer, isExpanded: isExpanded)
    }
    fileprivate var shown: Content? { isExpanded?.wrappedValue ?? true ? content : nil }
}

// MARK: - In lists, forms and menus

/// listSectionSpacing(_:) for lists that are not plain: iOS 16 knows two spaces there, and wants to hear from each section which one.
private struct Spaced<Content: View>: View {
    @Environment(\._plainListSectionSpacing) private var spacing
    let content: Content
    var body: some View { content._trait(UseCompactSectionSpacingTraitKey.self, spacing.map { $0 < 26 } ?? false) }
}

extension Section: View where Parent: View, Content: View, Footer: View {
    public var body: some View { Spaced(content: SwiftUI.Section(header: header, footer: footer) { shown }) }

    public init(header: Parent, footer: Footer, @ViewBuilder content: () -> Content) {
        self.init(header: header, content: content(), footer: footer, isExpanded: nil)
    }
}
extension Section where Parent == EmptyView, Content: View, Footer: View {
    public init(footer: Footer, @ViewBuilder content: () -> Content) { self.init(header: EmptyView(), content: content(), footer: footer, isExpanded: nil) }
}
extension Section where Parent: View, Content: View, Footer == EmptyView {
    public init(header: Parent, @ViewBuilder content: () -> Content) { self.init(header: header, content: content(), footer: EmptyView(), isExpanded: nil) }
    public init(isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent) {
        self.init(header: header(), content: content(), footer: EmptyView(), isExpanded: isExpanded)
    }
}
extension Section where Footer == EmptyView {
    // Xcode 26 has it without asking that the parts are views.
    @_disfavoredOverload public init(isExpanded: Binding<Bool>, content: () -> Content, header: () -> Parent) {
        self.init(header: header(), content: content(), footer: EmptyView(), isExpanded: isExpanded)
    }
}
extension Section where Parent == EmptyView, Content: View, Footer == EmptyView {
    public init(@ViewBuilder content: () -> Content) { self.init(header: EmptyView(), content: content(), footer: EmptyView(), isExpanded: nil) }
}
extension Section where Parent == Text, Content: View, Footer == EmptyView {
    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(header: Text(titleKey), content: content(), footer: EmptyView(), isExpanded: nil)
    }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(header: Text(title), content: content(), footer: EmptyView(), isExpanded: nil)
    }
    public init(_ titleKey: LocalizedStringKey, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.init(header: Text(titleKey), content: content(), footer: EmptyView(), isExpanded: isExpanded)
    }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.init(header: Text(title), content: content(), footer: EmptyView(), isExpanded: isExpanded)
    }
}

// MARK: - In tables

/// What iOS 16's Section is made of. It has no initializer for parts of any kind.
private struct Parts<Parent, Content, Footer> { let header: Parent, content: Content, footer: Footer }

extension Section: TableRowContent where Parent: TableRowContent, Content: TableRowContent, Footer: TableRowContent {
    public typealias TableRowValue = Content.TableRowValue
    nonisolated public static func _containsOutlineSymbol(inputs: _TableRowInputs) -> Bool { false }      // asked for since iOS 17
    public var tableRowBody: SwiftUI.Section<Parent, Content?, Footer> {
        unsafeBitCast(Parts(header: header, content: shown, footer: footer), to: SwiftUI.Section<Parent, Content?, Footer>.self)
    }

    public init<V, H>(@TableRowBuilder<V> content: () -> Content, @ViewBuilder header: () -> H)
        where Parent == TableHeaderRowContent<V, H>, Footer == EmptyTableRowContent<V>, V == Content.TableRowValue, H: View {
        self.init(header: .encore(header()), content: content(), footer: .encore, isExpanded: nil)
    }
    public init<V>(_ titleKey: LocalizedStringKey, @TableRowBuilder<V> content: () -> Content)
        where Parent == TableHeaderRowContent<V, Text>, Footer == EmptyTableRowContent<V>, V == Content.TableRowValue {
        self.init(header: .encore(Text(titleKey)), content: content(), footer: .encore, isExpanded: nil)
    }
    @_disfavoredOverload public init<V, S>(_ title: S, @TableRowBuilder<V> content: () -> Content)
        where Parent == TableHeaderRowContent<V, Text>, Footer == EmptyTableRowContent<V>, V == Content.TableRowValue, S: StringProtocol {
        self.init(header: .encore(Text(title)), content: content(), footer: .encore, isExpanded: nil)
    }
    public init<V>(@TableRowBuilder<V> content: () -> Content)
        where Parent == EmptyTableRowContent<V>, Footer == EmptyTableRowContent<V>, V == Content.TableRowValue {
        self.init(header: .encore, content: content(), footer: .encore, isExpanded: nil)
    }
}
extension Section where Parent: TableRowContent, Content: TableRowContent {
    public init<V, H>(isExpanded: Binding<Bool>, @TableRowBuilder<V> content: () -> Content, @ViewBuilder header: () -> H)
        where Parent == TableHeaderRowContent<V, H>, Footer == EmptyTableRowContent<V>, V == Content.TableRowValue, H: View {
        self.init(header: .encore(header()), content: content(), footer: .encore, isExpanded: isExpanded)
    }
    public init<V>(_ titleKey: LocalizedStringKey, isExpanded: Binding<Bool>, @TableRowBuilder<V> content: () -> Content)
        where Parent == TableHeaderRowContent<V, Text>, Footer == EmptyTableRowContent<V>, V == Content.TableRowValue {
        self.init(header: .encore(Text(titleKey)), content: content(), footer: .encore, isExpanded: isExpanded)
    }
    @_disfavoredOverload public init<V, S>(_ title: S, isExpanded: Binding<Bool>, @TableRowBuilder<V> content: () -> Content)
        where Parent == TableHeaderRowContent<V, Text>, Footer == EmptyTableRowContent<V>, V == Content.TableRowValue, S: StringProtocol {
        self.init(header: .encore(Text(title)), content: content(), footer: .encore, isExpanded: isExpanded)
    }
}

// The rows around the content, which only SwiftUI can make: one has its view in it, the other nothing.
extension TableHeaderRowContent { fileprivate static func encore(_ content: Content) -> Self { unsafeBitCast(content, to: Self.self) } }
extension EmptyTableRowContent { fileprivate static var encore: Self { unsafeBitCast((), to: Self.self) } }
