import Charts
import SwiftUI

/// Where a note goes that does not fit. iOS 16 leaves it where it was asked for.
public struct AnnotationOverflowResolution {
    let x, y: Strategy
    public init(x: Strategy = .automatic, y: Strategy = .automatic) { (self.x, self.y) = (x, y) }
    public static var automatic: AnnotationOverflowResolution { AnnotationOverflowResolution() }
    public struct Strategy {
        let kind: Int
        public static var automatic: Strategy { Strategy(kind: 0) }
        public static var fit: Strategy { Strategy(kind: 1) }
        public static func fit(to boundary: Boundary) -> Strategy { Strategy(kind: 1) }
        public static var padScale: Strategy { Strategy(kind: 2) }
        public static var disabled: Strategy { Strategy(kind: 3) }
    }
    public struct Boundary {
        let kind: Int
        public static var automatic: Boundary { Boundary(kind: 0) }
        public static var plot: Boundary { Boundary(kind: 1) }
        public static var chart: Boundary { Boundary(kind: 2) }
    }
}
extension Charts.ChartContent {
    public func annotation<C: View>(position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil,
                                    overflowResolution: AnnotationOverflowResolution, @ViewBuilder content: () -> C) -> some Charts.ChartContent {
        annotation(position: position, alignment: alignment, spacing: spacing, content: content)
    }
    public func annotation<C: View>(position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil,
                                    overflowResolution: AnnotationOverflowResolution, @ViewBuilder content: @escaping (AnnotationContext) -> C) -> some Charts.ChartContent {
        annotation(position: position, alignment: alignment, spacing: spacing, content: content)
    }
    /// iOS 16 draws in the order in which the parts are listed.
    public func zIndex(_ value: Double) -> some Charts.ChartContent { self }
}

extension ChartProxy {
    public var plotSize: CGSize { plotAreaSize }
    public var plotFrame: Anchor<CGRect>? { plotAreaFrame }
    /// Clockwise from the top, around the middle.
    public func angle(at position: CGPoint) -> Angle {
        let angle = atan2(position.x - plotAreaSize.width / 2, plotAreaSize.height / 2 - position.y)
        return .radians(angle < 0 ? angle + 2 * .pi : angle)
    }
    public func value<P: Plottable>(atAngle angle: Angle, as: P.Type = P.self) -> P? { value(atX: plotAreaSize.width * angle.radians / (2 * .pi)) }
}
extension View {
    public func chartGesture(_ gesture: @escaping (ChartProxy) -> some Gesture) -> some View {
        chartOverlay { proxy in Rectangle().fill(.clear).contentShape(Rectangle()).gesture(gesture(proxy)) }
    }
}
