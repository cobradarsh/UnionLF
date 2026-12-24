// The parts and sections of a view. ForEach(subviews:) and ForEach(sections:) need them at once, before iOS 16 lays the view out, so the
// view is taken apart as far as its type tells: a view of the app's own counts as one part.
import SwiftUI

/// The same fields as EncoreApps16's Subview and SubviewsCollection, whose initialisers cannot be called from here.
private struct SubviewFields { let index: Int, values: ContainerValues, content: AnyView }
extension SubviewsCollection {
    fileprivate init(_ parts: [Part], from first: Int) {
        let all = parts.enumerated().map { unsafeBitCast(SubviewFields(index: first + $0.offset, values: $0.element.values, content: $0.element.view), to: Subview.self) }
        self = unsafeBitCast(all, to: SubviewsCollection.self)
    }
}

private protocol Several { var encoreParts: [Part] { get } }
extension ForEach: Several where Content: View { fileprivate var encoreParts: [Part] { data.flatMap { Part.all(in: content($0)) } } }
extension SubviewsCollection: Several { fileprivate var encoreParts: [Part] { map(Part.init) } }
extension SubviewsCollectionSlice: Several { fileprivate var encoreParts: [Part] { map(Part.init) } }

private protocol ValueWriter { func write(into values: inout ContainerValues) }
extension _ContainerValueWritingModifier: ValueWriter { fileprivate func write(into values: inout ContainerValues) { values[keyPath: keyPath] = value } }

private struct Part {
    var view: AnyView
    var values: ContainerValues
    var section: (header: [Part], content: [Part], footer: [Part])?

    init(_ subview: Subview) { (view, values) = (AnyView(subview), subview.containerValues) }
    init(_ view: some View) { (self.view, values) = (AnyView(view), EmptyView().encoreValues) }

    static func all(in value: Any) -> [Part] {
        if value is EmptyView { return [] }
        if let several = value as? Several { return several.encoreParts }
        let fields = Mirror(reflecting: value), type = String(describing: type(of: value))
        func field(_ name: String) -> [Part] { fields.descendant(name).map(all) ?? [] }
        if type.hasPrefix("TupleView<") { return fields.descendant("value").map { tuple in
            let parts = Mirror(reflecting: tuple)
            return parts.displayStyle == .tuple ? parts.children.flatMap { all(in: $0.value) } : all(in: tuple)
        } ?? [] }
        if type.hasPrefix("Group<") { return field("content") }
        if type.hasPrefix("Optional<") { return fields.children.first.map { all(in: $0.value) } ?? [] }
        if type.hasPrefix("_ConditionalContent<") { return fields.children.first.flatMap { Mirror(reflecting: $0.value).children.first }.map { all(in: $0.value) } ?? [] }
        if type == "AnyView", let inner = fields.descendant("storage", "view") { return all(in: inner) }
        guard let view = value as? any View else { return [] }
        if type.hasPrefix("Section<") {
            var section = Part(view)
            section.section = (field("header"), field("content"), field("footer"))
            return [section]
        }
        if type.hasPrefix("ModifiedContent<"), let modifier = fields.descendant("modifier") as? any ViewModifier, let content = fields.descendant("content") {
            let inner = all(in: content)
            guard inner.count != 1 || inner[0].section != nil else {
                var whole = Part(view)
                whole.values = inner[0].with(modifier).values
                return [whole]
            }
            return inner.map { $0.with(modifier) }
        }
        return [Part(view)]
    }

    private func with(_ modifier: some ViewModifier) -> Part {
        var part = self
        part.view = AnyView(view.modifier(modifier))
        (modifier as? ValueWriter)?.write(into: &part.values)
        part.section = section.map { ($0.header.map { $0.with(modifier) }, $0.content.map { $0.with(modifier) }, $0.footer.map { $0.with(modifier) }) }
        return part
    }

    /// Parts next to each other without a section around them are in one of their own, as on iOS 18.
    static func sections(in view: Any) -> [SectionConfiguration] {
        var found: [(Part?, header: [Part], content: [Part], footer: [Part])] = []
        for part in all(in: view) {
            if let section = part.section { found.append((part, section.header, section.content.flatMap { $0.section?.content ?? [$0] }, section.footer)) }
            else if let last = found.last, last.0 == nil { found[found.count - 1].content.append(part) }
            else { found.append((nil, [], [part], [])) }
        }
        return found.enumerated().map { number, section in
            SectionConfiguration(id: .init(index: number), containerValues: section.0?.values ?? EmptyView().encoreValues, header: SubviewsCollection(section.header, from: 0),
                                 footer: SubviewsCollection(section.footer, from: 0), content: SubviewsCollection(section.content, from: 0))
        }
    }
}
extension View {
    /// ContainerValues without any, for which there is no initialiser: a dictionary is all that is in it.
    fileprivate var encoreValues: ContainerValues { unsafeBitCast([ObjectIdentifier: Any](), to: ContainerValues.self) }
}

public struct SectionConfiguration: Identifiable {
    public struct ID: Hashable { let index: Int }
    public let id: ID
    public let containerValues: ContainerValues
    public let header: SubviewsCollection
    public let footer: SubviewsCollection
    public let content: SubviewsCollection
}
public struct SectionCollection: RandomAccessCollection {
    let sections: [SectionConfiguration]
    public var startIndex: Int { 0 }
    public var endIndex: Int { sections.count }
    public subscript(index: Int) -> SectionConfiguration { sections[index] }
}
public struct GroupSectionsOfContent<Sections: View, Content: View>: View {
    let sections: Sections
    let content: (SectionCollection) -> Content
    public var body: some View { content(SectionCollection(sections: Part.sections(in: sections))) }
}
public struct ForEachSectionCollection<Content: View>: RandomAccessCollection {
    let sections: [SectionConfiguration]
    public var startIndex: Int { 0 }
    public var endIndex: Int { sections.count }
    public subscript(index: Int) -> SectionConfiguration { sections[index] }
}
public struct ForEachSubviewCollection<Content: View>: RandomAccessCollection {
    let subviews: SubviewsCollection
    public var startIndex: Int { 0 }
    public var endIndex: Int { subviews.count }
    public subscript(index: Int) -> Subview { subviews[index] }
}
extension Group {
    public init<Base: View, Result: View>(sections view: Base, @ViewBuilder transform: @escaping (SectionCollection) -> Result) where Content == GroupSectionsOfContent<Base, Result> {
        self.init { GroupSectionsOfContent(sections: view, content: transform) }
    }
}
extension ForEach {
    public init<V: View>(sections view: V, @ViewBuilder content: @escaping (SectionConfiguration) -> Content) where Data == ForEachSectionCollection<Content>, ID == SectionConfiguration.ID, Content: View {
        self.init(ForEachSectionCollection(sections: Part.sections(in: view)), content: content)
    }
    public init<V: View>(subviews view: V, @ViewBuilder content: @escaping (Subview) -> Content) where Data == ForEachSubviewCollection<Content>, ID == Subview.ID, Content: View {
        self.init(ForEachSubviewCollection(subviews: SubviewsCollection(Part.all(in: view), from: 0)), content: content)
    }
}
