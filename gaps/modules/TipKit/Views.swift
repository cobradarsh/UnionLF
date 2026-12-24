// Where a tip would be, there is nothing.
import Foundation
import SwiftUI
import UIKit

public struct TipView<Content: Tip>: View {
    public init(_ tip: (any Tip)?, arrowEdge: Edge? = nil, action: @escaping (Tips.Action) -> Void = { _ in }) where Content == AnyTip {}
    public init(_ tip: Content, arrowEdge: Edge? = nil, action: @escaping (Tips.Action) -> Void = { _ in }) {}
    public init(_ tip: (any Tip)?, arrowEdge: Edge? = nil) where Content == AnyTip {}
    public var body: some View { EmptyView() }
}

public struct TipViewStyleConfiguration: Sendable {
    public let tip: any Tip
    public var image: Image? { tip.image }
    public var title: Text? { tip.title }
    public var message: Text? { tip.message }
    public var actions: [Tips.Action] { tip.actions }
}
public protocol TipViewStyle {
    typealias Configuration = TipViewStyleConfiguration
    associatedtype Body: View
    @preconcurrency @MainActor @ViewBuilder func makeBody(configuration: Configuration) -> Body
}
public struct MiniTipViewStyle: TipViewStyle, Sendable {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { EmptyView() }
}
extension TipViewStyle where Self == MiniTipViewStyle { public static var miniTip: MiniTipViewStyle { MiniTipViewStyle() } }

extension View {
    public func tipBackground(_ style: some ShapeStyle) -> some View { self }
    public func tipCornerRadius(_ cornerRadius: CGFloat, antialiased: Bool = true) -> some View { self }
    public func tipImageSize(_ size: CGSize) -> some View { self }
    public func tipImageStyle<S: ShapeStyle>(_ style: S) -> some View { self }
    public func tipImageStyle<S1: ShapeStyle, S2: ShapeStyle>(_ primary: S1, _ secondary: S2) -> some View { self }
    public func tipImageStyle<S1: ShapeStyle, S2: ShapeStyle, S3: ShapeStyle>(_ primary: S1, _ secondary: S2, _ tertiary: S3) -> some View { self }
    public func tipViewStyle(_ style: some TipViewStyle) -> some View { self }
    public func popoverTip(_ tip: (any Tip)?, arrowEdge: Edge? = nil, action: @escaping (Tips.Action) -> Void = { _ in }) -> some View { self }
    @_disfavoredOverload public func popoverTip(_ tip: (any Tip)?, arrowEdge: Edge = .top, action: @escaping (Tips.Action) -> Void = { _ in }) -> some View { self }
    @_disfavoredOverload public func popoverTip<Content: Tip>(_ tip: Content, arrowEdge: Edge = .top, action: @escaping (Tips.Action) -> Void) -> some View { self }
    @_disfavoredOverload public func popoverTip<Content: Tip>(_ tip: Content, arrowEdge: Edge = .top) -> some View { self }
}

public final class TipUIView: UIView {
    public var cornerRadius: CGFloat = 0
    public var imageSize: CGSize = .zero
    public var imageStyle: (any ShapeStyle)?
    public var viewStyle: any TipViewStyle = MiniTipViewStyle()
    public init(_ tip: any Tip, arrowEdge: Edge? = nil, actionHandler: @escaping (Tips.Action) -> Void = { _ in }) { super.init(frame: .zero) }
    @_disfavoredOverload public init(_ tip: some Tip, arrowEdge: Edge? = nil, actionHandler: @escaping (Tips.Action) -> Void = { _ in }) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }
}
public final class TipUICollectionViewCell: UICollectionViewCell {
    public var cornerRadius: CGFloat = 0
    public var imageSize: CGSize = .zero
    public var imageStyle: (any ShapeStyle)?
    public var viewStyle: any TipViewStyle = MiniTipViewStyle()
    @discardableResult public func configureTip(_ tip: any Tip, arrowEdge: Edge? = nil, actionHandler: @escaping (Tips.Action) -> Void = { _ in }) -> Self { self }
}
public final class TipUICollectionReusableView: UICollectionReusableView {
    public var cornerRadius: CGFloat = 0
    public var imageSize: CGSize = .zero
    public var imageStyle: (any ShapeStyle)?
    public var viewStyle: any TipViewStyle = MiniTipViewStyle()
    @discardableResult public func configureTip(_ tip: any Tip, arrowEdge: Edge? = nil, actionHandler: @escaping (Tips.Action) -> Void = { _ in }) -> Self { self }
}
