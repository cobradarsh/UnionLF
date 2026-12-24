// What iOS 16's Charts asks of the parts of a chart. In Xcode's SDK these protocols have requirements that iOS 16 does not know.
import CoreGraphics

public struct _ChartContentLayoutInputs {}
public struct _ChartContentRenderInputs {}
public struct _ChartContentRenderOutputs {}
public protocol ChartContent {
    associatedtype Body: ChartContent
    var body: Body { get }
    static func _layoutChartContent(_ content: Self, _ inputs: _ChartContentLayoutInputs)
    static func _renderChartContent(_ content: Self, _ inputs: _ChartContentRenderInputs) -> _ChartContentRenderOutputs
}
extension Never: ChartContent {
    public var body: Never { fatalError() }
    public static func _layoutChartContent(_ content: Never, _ inputs: _ChartContentLayoutInputs) {}
    public static func _renderChartContent(_ content: Never, _ inputs: _ChartContentRenderInputs) -> _ChartContentRenderOutputs {}
}

public struct _AxisContentInputs {}
public struct _AxisContentOutputs {}
public protocol AxisContent {
    static func _makeAxisContent(_ content: Self, _ inputs: _AxisContentInputs) -> _AxisContentOutputs
}
public struct _AxisMarkLayoutInputs {}
public struct _AxisMarkRenderInputs {}
public struct _AxisMarkRenderOutputs {}
public protocol AxisMark {
    static func _layoutAxisMark(_ content: Self, _ inputs: _AxisMarkLayoutInputs)
    static func _renderAxisMark(_ content: Self, _ inputs: _AxisMarkRenderInputs) -> _AxisMarkRenderOutputs
}

@frozen public struct BuilderEmpty: ChartContent, AxisContent, AxisMark {
    public init() { fatalError() }
    public var body: Never { fatalError() }
    public static func _layoutChartContent(_ content: BuilderEmpty, _ inputs: _ChartContentLayoutInputs) { fatalError() }
    public static func _renderChartContent(_ content: BuilderEmpty, _ inputs: _ChartContentRenderInputs) -> _ChartContentRenderOutputs { fatalError() }
    public static func _makeAxisContent(_ content: BuilderEmpty, _ inputs: _AxisContentInputs) -> _AxisContentOutputs { fatalError() }
    public static func _layoutAxisMark(_ content: BuilderEmpty, _ inputs: _AxisMarkLayoutInputs) { fatalError() }
    public static func _renderAxisMark(_ content: BuilderEmpty, _ inputs: _AxisMarkRenderInputs) -> _AxisMarkRenderOutputs { fatalError() }
}
@frozen public struct BuilderPair<T0, T1> {
    let first: T0, firstConformance: UnsafeRawPointer, second: T1, secondConformance: UnsafeRawPointer
}
extension BuilderPair: ChartContent where T0: ChartContent, T1: ChartContent {
    public init(_ first: T0, _ second: T1) { fatalError() }
    public var body: Never { fatalError() }
    public static func _layoutChartContent(_ content: BuilderPair<T0, T1>, _ inputs: _ChartContentLayoutInputs) { fatalError() }
    public static func _renderChartContent(_ content: BuilderPair<T0, T1>, _ inputs: _ChartContentRenderInputs) -> _ChartContentRenderOutputs { fatalError() }
}
extension BuilderPair: AxisContent where T0: AxisContent, T1: AxisContent {
    public init(_ first: T0, _ second: T1) { fatalError() }
    public static func _makeAxisContent(_ content: BuilderPair<T0, T1>, _ inputs: _AxisContentInputs) -> _AxisContentOutputs { fatalError() }
}
extension BuilderPair: AxisMark where T0: AxisMark, T1: AxisMark {
    public init(_ first: T0, _ second: T1) { fatalError() }
    public static func _layoutAxisMark(_ content: BuilderPair<T0, T1>, _ inputs: _AxisMarkLayoutInputs) { fatalError() }
    public static func _renderAxisMark(_ content: BuilderPair<T0, T1>, _ inputs: _AxisMarkRenderInputs) -> _AxisMarkRenderOutputs { fatalError() }
}

public protocol Plottable {}
public struct PlottableValue<Value: Plottable> {}
@frozen public struct MarkDimension {
    @usableFromInline let storage: Storage
    @usableFromInline @frozen enum Storage { case automatic, fixed(CGFloat), ratio(CGFloat), inset(CGFloat) }
    public static var automatic: MarkDimension { fatalError() }
}
@frozen public struct MarkStackingMethod {
    @usableFromInline let storage: Storage
    @usableFromInline @frozen enum Storage { case standard, normalized, center, unstacked }
    public static var standard: MarkStackingMethod { fatalError() }
}
public struct BarMark: ChartContent {
    public init<X: Plottable>(x: PlottableValue<X>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil, width: MarkDimension = .automatic, stacking: MarkStackingMethod = .standard) { fatalError() }
    public var body: Never { fatalError() }
    public static func _layoutChartContent(_ content: BarMark, _ inputs: _ChartContentLayoutInputs) { fatalError() }
    public static func _renderChartContent(_ content: BarMark, _ inputs: _ChartContentRenderInputs) -> _ChartContentRenderOutputs { fatalError() }
}
