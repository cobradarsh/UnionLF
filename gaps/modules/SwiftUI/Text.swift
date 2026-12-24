// Text fields and texts.
import Foundation
import Observation
import SwiftUI
import UIKit

// MARK: - What is selected in a text field

public enum TextSelectionAffinity: Hashable, Sendable { case automatic, upstream, downstream }

public struct TextSelection: Hashable, @unchecked Sendable {
    public enum Indices: Hashable, @unchecked Sendable {
        case selection(Range<String.Index>)
        case multiSelection(RangeSet<String.Index>)
    }
    public var indices: Indices
    public var affinity: TextSelectionAffinity { .automatic }
    public init(range: Range<String.Index>) { indices = .selection(range) }
    public init(ranges: RangeSet<String.Index>) { indices = .multiSelection(ranges) }
    public init(insertionPoint: String.Index) { indices = .selection(insertionPoint..<insertionPoint) }
    public var isInsertion: Bool {
        switch indices {
        case .selection(let range): return range.isEmpty
        case .multiSelection(let ranges): return ranges.isEmpty
        }
    }
}

private weak var firstResponder: UIResponder?
extension UIResponder { @objc fileprivate func encoreIsFirst(_ sender: Any?) { firstResponder = self } }

/// iOS 16's TextField does not say what is selected. From the first change of its text on, this asks the UIKit field behind it.
@MainActor private final class SelectionLink {
    static var current: SelectionLink?
    weak var input: (UIView & UITextInput)?
    var selection: Binding<TextSelection?>
    var changes: NSKeyValueObservation?
    var last: NSRange?

    init(_ input: UIView & UITextInput, _ selection: Binding<TextSelection?>) {
        (self.input, self.selection) = (input, selection)
        let changed = { @Sendable [weak self] in DispatchQueue.main.async { self?.report() } }
        if let field = input as? UITextField { changes = field.observe(\.selectedTextRange) { _, _ in changed() } }
        if let view = input as? UITextView { changes = view.observe(\.selectedTextRange) { _, _ in changed() } }
        changed()
    }
    var text: String {
        guard let input, let all = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument) else { return "" }
        return input.text(in: all) ?? ""
    }
    func report() {
        guard let input, input.isFirstResponder, let range = input.selectedTextRange else { return }
        let found = NSRange(location: input.offset(from: input.beginningOfDocument, to: range.start), length: input.offset(from: range.start, to: range.end))
        guard found != last else { return }
        last = found
        var text = text
        text.makeContiguousUTF8()
        selection.wrappedValue = Range(found, in: text).map { TextSelection(range: $0) }
    }

    /// The text changed because someone typed: the field that has the keyboard is the one.
    static func typed(_ selection: Binding<TextSelection?>) {
        firstResponder = nil
        UIApplication.shared.sendAction(#selector(UIResponder.encoreIsFirst(_:)), to: nil, from: nil, for: nil)
        guard let input = firstResponder as? UIView & UITextInput else { return }
        if let current, current.input === input { current.selection = selection } else { current = SelectionLink(input, selection) }
    }
    /// The app may have chosen another selection.
    static func show(_ selection: TextSelection?, in text: String) {
        guard let current, let input = current.input, input.isFirstResponder, case .selection(let range)? = selection?.indices,
              range.upperBound <= text.endIndex, current.text == text else { return }
        let wanted = NSRange(range, in: text)
        guard wanted != current.last else { return }
        current.last = wanted
        DispatchQueue.main.async {
            guard let start = input.position(from: input.beginningOfDocument, offset: wanted.location), let end = input.position(from: start, offset: wanted.length) else { return }
            input.selectedTextRange = input.textRange(from: start, to: end)
        }
    }
    static func following(_ text: Binding<String>, _ selection: Binding<TextSelection?>) -> Binding<String> {
        show(selection.wrappedValue, in: text.wrappedValue)
        return Binding(get: { text.wrappedValue }, set: { new, transaction in
            text.transaction(transaction).wrappedValue = new
            MainActor.assumeIsolated { typed(selection) }
        })
    }
}

extension TextField {
    @MainActor @preconcurrency public init(text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil, @ViewBuilder label: () -> Label) {
        let text = SelectionLink.following(text, selection)
        if let axis { self.init(text: text, prompt: prompt, axis: axis, label: label) } else { self.init(text: text, prompt: prompt, label: label) }
    }
}
extension TextField where Label == Text {
    @MainActor @preconcurrency public init(_ titleKey: LocalizedStringKey, text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil) {
        self.init(text: text, selection: selection, prompt: prompt, axis: axis) { Text(titleKey) }
    }
    @MainActor @preconcurrency @_disfavoredOverload public init<S: StringProtocol>(_ title: S, text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil) {
        self.init(text: text, selection: selection, prompt: prompt, axis: axis) { Text(title) }
    }
}

// MARK: - Styles of text editors

public struct TextEditorStyleConfiguration {}
@preconcurrency @MainActor public protocol TextEditorStyle {
    associatedtype Body: View
    @ViewBuilder @MainActor @preconcurrency func makeBody(configuration: Configuration) -> Body
    typealias Configuration = TextEditorStyleConfiguration
}
public struct PlainTextEditorStyle: TextEditorStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { EmptyView() }
}
@MainActor @preconcurrency public struct AutomaticTextEditorStyle: TextEditorStyle {
    public struct Body: View { public var body: some View { EmptyView() } }
    public init() {}
    public func makeBody(configuration: Configuration) -> Body { Body() }
}
extension View {
    /// The plain style has no background. iOS 16 knows no others.
    public func textEditorStyle(_ style: some TextEditorStyle) -> some View { scrollContentBackground(style is PlainTextEditorStyle ? .hidden : .automatic) }
}

// MARK: - The language that a text is set in: iOS 16 finds it out by itself

public struct TypesettingLanguage: Sendable, Equatable {
    let language: Locale.Language?
    public static let automatic = TypesettingLanguage(language: nil)
    public static func explicit(_ language: Locale.Language) -> TypesettingLanguage { TypesettingLanguage(language: language) }
}
extension View {
    public func typesettingLanguage(_ language: Locale.Language, isEnabled: Bool = true) -> some View { self }
    public func typesettingLanguage(_ language: TypesettingLanguage, isEnabled: Bool = true) -> some View { self }
}
extension Text {
    public func typesettingLanguage(_ language: TypesettingLanguage, isEnabled: Bool = true) -> Text { self }
}

// MARK: - Texts that change with the time

public struct TimeDataSource<Value> {
    let value: (Date) -> Value
    let date: (Value) -> Date       // when it has this value

    func now<F: DiscreteFormatStyle>(_ format: F) -> F.FormatOutput where F.FormatInput == Value {
        let now = value(Date())
        if let next = format.discreteInput(after: now) { Clock.wait(until: date(next)) }
        return format.format(now)
    }
}
extension TimeDataSource {
    public static var currentDate: TimeDataSource<Date> { .init(value: { $0 }, date: { $0 }) }
    public static func durationOffset(to date: Date) -> TimeDataSource<Duration> {
        .init(value: { .seconds($0.timeIntervalSince(date)) }, date: { date + Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 })
    }
    public static func dateRange(startingAt date: Date) -> TimeDataSource<Range<Date>> { .init(value: { date..<max($0, date) }, date: { $0.upperBound }) }
    public static func dateRange(endingAt date: Date) -> TimeDataSource<Range<Date>> { .init(value: { min($0, date)..<date }, date: { $0.lowerBound }) }
}

/// Has the view around a text made once more at the moment when the text is to change: the view has looked at `rung`.
private final class Clock: Observable, @unchecked Sendable {
    let registrar = ObservationRegistrar()
    var rung = false
    static func wait(until date: Date) {
        let clock = Clock(), delay = max(date.timeIntervalSinceNow, 0.05)
        guard delay < 86400 else { return }
        clock.registrar.access(clock, keyPath: \.rung)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { clock.registrar.withMutation(of: clock, keyPath: \.rung) { clock.rung = true } }
    }
}
extension Text {
    public init<V, F: DiscreteFormatStyle>(_ source: TimeDataSource<V>, format: F) where V == F.FormatInput, F.FormatOutput == AttributedString { self.init(source.now(format)) }
    @_disfavoredOverload public init<V, F: DiscreteFormatStyle>(_ source: TimeDataSource<V>, format: F) where V == F.FormatInput, F.FormatOutput == String { self.init(verbatim: source.now(format)) }
}

// MARK: - Where the lines of a text are: iOS 16 does not say it, so there are never any lines

extension Text {
    public struct EncoreLayoutKey: PreferenceKey, Sendable {
        public struct AnchoredLayout: Equatable {
            public var origin: Anchor<CGPoint>
            public var layout: Text.Layout
            public static func == (a: AnchoredLayout, b: AnchoredLayout) -> Bool { a.origin == b.origin }
        }
        public static let defaultValue: [AnchoredLayout] = []
        public static func reduce(value: inout [AnchoredLayout], nextValue: () -> [AnchoredLayout]) { value += nextValue() }
    }
}
extension Text.Layout { public var isTruncated: Bool { false } }
extension Text.Layout.Line {
    public var origin: CGPoint { get { .zero } set {} }
    public var typographicBounds: Text.Layout.TypographicBounds { Text.Layout.TypographicBounds() }
}
extension Text.Layout.Run {
    public subscript<T: TextAttribute>(key: T.Type) -> T? { nil }
    public var layoutDirection: LayoutDirection { .leftToRight }
    public var typographicBounds: Text.Layout.TypographicBounds { Text.Layout.TypographicBounds() }
}
extension GraphicsContext {
    public func draw(_ line: Text.Layout.Line, options: Text.Layout.DrawingOptions = .init()) {}
    public func draw(_ run: Text.Layout.Run, options: Text.Layout.DrawingOptions = .init()) {}
}
