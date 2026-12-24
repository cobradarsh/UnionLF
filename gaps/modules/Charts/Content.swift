// The parts of a chart that iOS 16 does not have, put together from those that it has.
import ChartsStub
import CoreGraphics

/// What the chart builders of iOS 18 return for several parts. iOS 16 puts them together in pairs.
@frozen public struct BuilderTuple<each T> {
    public var elements: (repeat each T)
    public init(elements: (repeat each T)) { self.elements = elements }
}

extension BuilderTuple: ChartContent where repeat each T: ChartContent {
    public var body: Never { fatalError() }
    private var chartPairs: any ChartContent {
        var all: (any ChartContent)?
        func add(_ next: some ChartContent) {
            func pair(_ first: some ChartContent) -> any ChartContent { BuilderPair(first, next) }
            if let before = all { all = pair(before) } else { all = next }
        }
        repeat add(each elements)
        return all ?? BuilderEmpty()
    }
    public static func _layoutChartContent(_ content: BuilderTuple, _ inputs: _ChartContentLayoutInputs) {
        func layout<Content: ChartContent>(_ content: Content) { Content._layoutChartContent(content, inputs) }
        layout(content.chartPairs)
    }
    public static func _renderChartContent(_ content: BuilderTuple, _ inputs: _ChartContentRenderInputs) -> _ChartContentRenderOutputs {
        func render<Content: ChartContent>(_ content: Content) -> _ChartContentRenderOutputs { Content._renderChartContent(content, inputs) }
        return render(content.chartPairs)
    }
}

extension BuilderTuple: AxisContent where repeat each T: AxisContent {
    private var axisPairs: any AxisContent {
        var all: (any AxisContent)?
        func add(_ next: some AxisContent) {
            func pair(_ first: some AxisContent) -> any AxisContent { BuilderPair(first, next) }
            if let before = all { all = pair(before) } else { all = next }
        }
        repeat add(each elements)
        return all ?? BuilderEmpty()
    }
    public static func _makeAxisContent(_ content: BuilderTuple, _ inputs: _AxisContentInputs) -> _AxisContentOutputs {
        func make<Content: AxisContent>(_ content: Content) -> _AxisContentOutputs { Content._makeAxisContent(content, inputs) }
        return make(content.axisPairs)
    }
}

extension BuilderTuple: AxisMark where repeat each T: AxisMark {
    private var markPairs: any AxisMark {
        var all: (any AxisMark)?
        func add(_ next: some AxisMark) {
            func pair(_ first: some AxisMark) -> any AxisMark { BuilderPair(first, next) }
            if let before = all { all = pair(before) } else { all = next }
        }
        repeat add(each elements)
        return all ?? BuilderEmpty()
    }
    public static func _layoutAxisMark(_ content: BuilderTuple, _ inputs: _AxisMarkLayoutInputs) {
        func layout<Content: AxisMark>(_ content: Content) { Content._layoutAxisMark(content, inputs) }
        layout(content.markPairs)
    }
    public static func _renderAxisMark(_ content: BuilderTuple, _ inputs: _AxisMarkRenderInputs) -> _AxisMarkRenderOutputs {
        func render<Content: AxisMark>(_ content: Content) -> _AxisMarkRenderOutputs { Content._renderAxisMark(content, inputs) }
        return render(content.markPairs)
    }
}

/// iOS 16 has no round charts: the sectors become the parts of one bar.
public struct SectorMark: ChartContent {
    private let part: BarMark
    public init(angle: PlottableValue<some Plottable>, innerRadius: MarkDimension = .automatic, outerRadius: MarkDimension = .automatic, angularInset: CGFloat? = nil) {
        part = BarMark(x: angle)
    }
    public var body: Never { fatalError() }
    public static func _layoutChartContent(_ content: SectorMark, _ inputs: _ChartContentLayoutInputs) { BarMark._layoutChartContent(content.part, inputs) }
    public static func _renderChartContent(_ content: SectorMark, _ inputs: _ChartContentRenderInputs) -> _ChartContentRenderOutputs {
        BarMark._renderChartContent(content.part, inputs)
    }
}
