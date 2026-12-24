// Colours, paths, shapes and values.
import CoreGraphics
import EncoreViews
import SwiftUI
import SwiftUIStub
import UIKit

// MARK: - Transactions

/// iOS 16 keeps the values of its own keys only: an app's own keys always have their default value.
public protocol TransactionKey {
    associatedtype Value
    static var defaultValue: Value { get }
    static func _valuesEqual(_ lhs: Value, _ rhs: Value) -> Bool
}
extension TransactionKey {
    public static func _valuesEqual(_ lhs: Value, _ rhs: Value) -> Bool { false }
}
extension TransactionKey where Value: Equatable {
    public static func _valuesEqual(_ lhs: Value, _ rhs: Value) -> Bool { lhs == rhs }
}
extension TransactionKey where Self: EnvironmentKey, Value: Equatable {
    public static func _valuesEqual(_ lhs: Value, _ rhs: Value) -> Bool { lhs == rhs }
}
extension Transaction {
    public subscript<K: TransactionKey>(key: K.Type) -> K.Value {
        get { K.defaultValue }
        set {}
    }
}

// MARK: - Colours

extension Color {
    public init(_ resolved: Color.Resolved) {
        self.init(.sRGBLinear, red: Double(resolved.linearRed), green: Double(resolved.linearGreen), blue: Double(resolved.linearBlue), opacity: Double(resolved.opacity))
    }
}

// Styles that iOS 16 has as colours of UIKit.
@frozen public struct LinkShapeStyle: ShapeStyle {
    public init() {}
    public func _apply(to shape: inout _ShapeStyle_Shape) { Color(uiColor: .link)._apply(to: &shape) }
}
@frozen public struct PlaceholderTextShapeStyle: ShapeStyle {
    public init() {}
    public func _apply(to shape: inout _ShapeStyle_Shape) { Color(uiColor: .placeholderText)._apply(to: &shape) }
}
@frozen public struct FillShapeStyle: ShapeStyle {
    public init() {}
    public func _apply(to shape: inout _ShapeStyle_Shape) { Color(uiColor: .systemFill)._apply(to: &shape) }
}

public struct BackgroundProminence: Hashable, Sendable {
    let isIncreased: Bool
    public static let standard = BackgroundProminence(isIncreased: false)
    public static let increased = BackgroundProminence(isIncreased: true)
}

extension Image {
    public struct EncoreDynamicRange: Hashable, Sendable {
        let kind: UInt8
        public static let standard = EncoreDynamicRange(kind: 0)
        public static let constrainedHigh = EncoreDynamicRange(kind: 1)
        public static let high = EncoreDynamicRange(kind: 2)
    }
    /// iOS 16 draws every picture in standard range.
    public func allowedDynamicRange(_ range: EncoreDynamicRange?) -> Image { self }
}

private struct ProminenceKey: EnvironmentKey { static var defaultValue: BackgroundProminence { .standard } }
private struct RangeKey: EnvironmentKey { static var defaultValue: Image.EncoreDynamicRange? { nil } }
private struct IndicatorKey: EnvironmentKey { static var defaultValue: Visibility { .automatic } }
extension EnvironmentValues {
    public var backgroundProminence: BackgroundProminence { get { self[ProminenceKey.self] } set { self[ProminenceKey.self] = newValue } }
    public var allowedDynamicRange: Image.EncoreDynamicRange? { get { self[RangeKey.self] } set { self[RangeKey.self] = newValue } }
    /// Kept for the app only: the lists of iOS 16 show their arrows anyway.
    public var navigationIndicatorVisibility: Visibility { get { self[IndicatorKey.self] } set { self[IndicatorKey.self] = newValue } }
    // iOS 16 can read these two, but nobody else can set them.
    public var verticalScrollIndicatorVisibility: ScrollIndicatorVisibility { get { .automatic } set {} }
    public var horizontalScrollIndicatorVisibility: ScrollIndicatorVisibility { get { .automatic } set {} }
}

/// A gradient over four corners and more. iOS 16 has none like it: this goes from the average colour of the first row to that of the last.
public struct MeshGradient: ShapeStyle, View, Equatable, @unchecked Sendable {
    public enum Locations: Equatable, Sendable {
        case points([SIMD2<Float>])
        case bezierPoints([BezierPoint])
    }
    public enum Colors: Equatable, Sendable {
        case colors([Color])
        case resolvedColors([Color.Resolved])
        public static func == (a: Colors, b: Colors) -> Bool { a.all == b.all }
        fileprivate var all: [Color] {
            switch self {
            case .colors(let colors): return colors
            case .resolvedColors(let colors): return colors.map { Color($0) }
            }
        }
    }
    @frozen public struct BezierPoint: Equatable, Sendable {
        public var position: SIMD2<Float>
        public var leadingControlPoint: SIMD2<Float>
        public var topControlPoint: SIMD2<Float>
        public var trailingControlPoint: SIMD2<Float>
        public var bottomControlPoint: SIMD2<Float>
    }
    public var width: Int
    public var height: Int
    public var locations: Locations
    public var colors: Colors
    public var background: Color
    public var smoothsColors: Bool
    public var colorSpace: Gradient.ColorSpace
    public init(width: Int, height: Int, locations: Locations, colors: Colors, background: Color = .clear, smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
        (self.width, self.height, self.locations, self.colors) = (width, height, locations, colors)
        (self.background, self.smoothsColors, self.colorSpace) = (background, smoothsColors, colorSpace)
    }
    public static func == (a: MeshGradient, b: MeshGradient) -> Bool {
        a.width == b.width && a.height == b.height && a.locations == b.locations && a.colors == b.colors && a.background == b.background
    }

    private var gradient: LinearGradient {
        let all = colors.all, rows = stride(from: 0, to: all.count, by: max(width, 1)).map { row in
            let parts = all[row..<min(row + max(width, 1), all.count)].map { UIColor($0) }
            return Color(uiColor: UIColor { traits in
                var sum = [CGFloat](repeating: 0, count: 4)
                for part in parts {
                    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                    part.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                    for (i, value) in [red, green, blue, alpha].enumerated() { sum[i] += value / CGFloat(parts.count) }
                }
                return UIColor(red: sum[0], green: sum[1], blue: sum[2], alpha: sum[3])
            })
        }
        return LinearGradient(colors: rows.isEmpty ? [background] : rows, startPoint: .top, endPoint: .bottom)
    }
    public func _apply(to shape: inout _ShapeStyle_Shape) { gradient._apply(to: &shape) }
    public var body: _ShapeView<Rectangle, MeshGradient> { _ShapeView(shape: Rectangle(), style: self) }
}

// MARK: - Paths and shapes

extension Path {
    private func with(_ other: Path, _ change: (CGPath, CGPath) -> CGPath?) -> Path { change(cgPath, other.cgPath).map { Path($0) } ?? self }
    private func rule(_ evenOdd: Bool) -> CGPathFillRule { evenOdd ? .evenOdd : .winding }
    public func normalized(eoFill: Bool = true) -> Path { Path(cgPath.normalized(using: rule(eoFill))) }
    public func intersection(_ other: Path, eoFill: Bool = false) -> Path { with(other) { $0.intersection($1, using: rule(eoFill)) } }
    public func union(_ other: Path, eoFill: Bool = false) -> Path { with(other) { $0.union($1, using: rule(eoFill)) } }
    public func subtracting(_ other: Path, eoFill: Bool = false) -> Path { with(other) { $0.subtracting($1, using: rule(eoFill)) } }
    public func symmetricDifference(_ other: Path, eoFill: Bool = false) -> Path { with(other) { $0.symmetricDifference($1, using: rule(eoFill)) } }
    public func lineIntersection(_ other: Path, eoFill: Bool = false) -> Path { with(other) { $0.lineIntersection($1, using: rule(eoFill)) } }
    public func lineSubtraction(_ other: Path, eoFill: Bool = false) -> Path { with(other) { $0.lineSubtracting($1, using: rule(eoFill)) } }
}

/// The shape with a size of its own, inside of the space that there is.
private struct Anchored<S: Shape>: Shape {
    var shape: S
    var size: CGSize
    var anchor: UnitPoint
    var animatableData: AnimatablePair<S.AnimatableData, AnimatablePair<CGSize.AnimatableData, UnitPoint.AnimatableData>> {
        get { AnimatablePair(shape.animatableData, AnimatablePair(size.animatableData, anchor.animatableData)) }
        set { shape.animatableData = newValue.first; size.animatableData = newValue.second.first; anchor.animatableData = newValue.second.second }
    }
    func path(in rect: CGRect) -> Path {
        shape.path(in: CGRect(x: rect.minX + (rect.width - size.width) * anchor.x, y: rect.minY + (rect.height - size.height) * anchor.y, width: size.width, height: size.height))
    }
}
extension Shape {
    public func size(_ size: CGSize, anchor: UnitPoint) -> some Shape { Anchored(shape: self, size: size, anchor: anchor) }
    public func size(width: CGFloat, height: CGFloat, anchor: UnitPoint) -> some Shape { Anchored(shape: self, size: CGSize(width: width, height: height), anchor: anchor) }

    /// What a shape says that does not say anything. (The name is that of the call through the protocol, which on iOS 16 has no such entry.)
    public var encoreLayoutDirectionBehavior: LayoutDirectionBehavior {
        @_silgen_name("$s7SwiftUI5ShapeP23layoutDirectionBehaviorAA06LayouteF0OvgTj") get { .mirrors }
    }
}

// iOS 16 has this type, but it is not a shape there. (SwiftUIStub: Apple's SDK says that it is one, so a type that looks the same is used.)
extension SwiftUIStub.ButtonBorderShape: Shape, InsettableShape {
    private var radius: CGFloat? {      // nil: a capsule
        let kind = unsafeBitCast(self, to: SwiftUI.ButtonBorderShape.self)
        if kind == .capsule { return nil }
        func number(_ value: Any, _ depth: Int) -> CGFloat? {
            if let found = value as? CGFloat { return found }
            return depth > 4 ? nil : Mirror(reflecting: value).children.lazy.compactMap { number($0.value, depth + 1) }.first
        }
        return number(kind, 0) ?? 8
    }
    public func path(in rect: CGRect) -> Path { radius.map { Path(roundedRect: rect, cornerRadius: $0, style: .continuous) } ?? Capsule().path(in: rect) }
    public func inset(by amount: CGFloat) -> some InsettableShape { EncoreInsetBorder(radius: radius, amount: amount) }
}
private struct EncoreInsetBorder: InsettableShape {
    let radius: CGFloat?, amount: CGFloat
    func path(in rect: CGRect) -> Path {
        let inner = rect.insetBy(dx: amount, dy: amount)
        return radius.map { Path(roundedRect: inner, cornerRadius: max($0 - amount, 0), style: .continuous) } ?? Capsule().path(in: inner)
    }
    func inset(by more: CGFloat) -> EncoreInsetBorder { EncoreInsetBorder(radius: radius, amount: amount + more) }
}
extension Shape where Self == SwiftUIStub.ButtonBorderShape {
    public static var buttonBorder: SwiftUIStub.ButtonBorderShape { unsafeBitCast(SwiftUI.ButtonBorderShape.automatic, to: SwiftUIStub.ButtonBorderShape.self) }
}

@frozen public struct FillShapeView<Content: Shape, Style: ShapeStyle, Background: View>: View {
    public var view: ModifiedContent<_ShapeView<Content, Style>, _BackgroundModifier<Background>>
    public var body: some View { view }
}

// MARK: - Keys, content transitions

extension SwiftUIStub.KeyEquivalent: Hashable {
    private var letter: Character { unsafeBitCast(self, to: SwiftUI.KeyEquivalent.self).character }
    public static func == (lhs: SwiftUIStub.KeyEquivalent, rhs: SwiftUIStub.KeyEquivalent) -> Bool { lhs.letter == rhs.letter }
    public func hash(into hasher: inout Hasher) { hasher.combine(letter) }
}

extension ContentTransition {
    public static func numericText(value: Double) -> ContentTransition { .numericText() }
}
