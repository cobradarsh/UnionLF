// EncoreGaps16: functions of iOS 17 and 18 that EncoreApps16 does not have. An app that calls one of those gets a stand-in that returns
// nothing: it crashes where it needs a value, or takes a wrong turn. EncoreApps16 passes these on (tools/build_deb.py), each under the
// name apps ask for; tools/check_gaps.py compares the names with Apple's SDK. Types that iOS 16 lacks come from EncoreApps16.
import SwiftUI
import UIKit

// MARK: - Date

@_silgen_name("$s10Foundation4DateV2geoiySbAC_ACtFZ")
public func isNotBefore(_ a: Date, _ b: Date) -> Bool { a.timeIntervalSinceReferenceDate >= b.timeIntervalSinceReferenceDate }

@_silgen_name("$s10Foundation4DateV2leoiySbAC_ACtFZ")
public func isNotAfter(_ a: Date, _ b: Date) -> Bool { a.timeIntervalSinceReferenceDate <= b.timeIntervalSinceReferenceDate }

// MARK: - UIShape

// It holds one object of the class UIShape, which remembers how it was made. An iPhone has no pointer, so nothing draws these shapes.
private func shape(_ maker: String, _ values: [String: Any] = [:]) -> UIShape {
    let shapes: AnyObject = NSClassFromString("UIShape")!
    let object = shapes.perform(NSSelectorFromString(maker))!.takeUnretainedValue() as! NSObject
    for (key, value) in values { object.setValue(value, forKey: key) }
    return unsafeBitCast(object, to: UIShape.self)
}

extension UIShape {
    public static var encoreRect: UIShape { @_silgen_name("$s5UIKit7UIShapeV4rectACvgZ") get { shape("rectShape") } }
    public static var encoreCapsule: UIShape { @_silgen_name("$s5UIKit7UIShapeV7capsuleACvgZ") get { shape("capsuleShape") } }

    @_silgen_name("$s5UIKit7UIShapeV4rect12cornerRadius0D5Curve13maskedCornersAC12CoreGraphics7CGFloatV_So08UICornerF0OSo12UIRectCornerVtFZ")
    public static func encoreRounded(cornerRadius: CGFloat, cornerCurve: UICornerCurve, maskedCorners: UIRectCorner) -> UIShape {
        shape("rectShape", ["cornerRadius": cornerRadius])
    }

    @_silgen_name("$s5UIKit7UIShapeV9fixedRect_12cornerRadius0E5Curve13maskedCornersACSo6CGRectV_12CoreGraphics7CGFloatVSo08UICornerG0OSo12UIRectCornerVtFZ")
    public static func encoreFixed(_ rect: CGRect, cornerRadius: CGFloat, cornerCurve: UICornerCurve, maskedCorners: UIRectCorner) -> UIShape {
        shape("rectShape", ["fixedRect": NSValue(cgRect: rect), "cornerRadius": cornerRadius])
    }

    @_silgen_name("$s5UIKit7UIShapeV4pathyACSo12UIBezierPathCFZ")
    public static func encorePath(_ path: UIBezierPath) -> UIShape { shape("rectShape", ["kind": 3, "path": path]) }

    @_silgen_name("$s5UIKit7UIShapeV5inset2byAC12CoreGraphics7CGFloatV_tF")
    public func encoreInset(amount: CGFloat) -> UIShape {
        let object = unsafeBitCast(self, to: NSObject.self).copy() as! NSObject
        object.setValue((object.value(forKey: "inset") as! CGFloat) + amount, forKey: "inset")
        return unsafeBitCast(object, to: UIShape.self)
    }

    // One inset for all sides, as in EncoreApps16's own class.
    @_silgen_name("$s5UIKit7UIShapeV5inset2byACSo12UIEdgeInsetsV_tF")
    public func encoreInset(insets: UIEdgeInsets) -> UIShape { encoreInset(amount: insets.top) }
}

// MARK: - ContentUnavailableView

extension ContentUnavailableView where Label == SwiftUI.Label<Text, Image>, Description == Text?, Actions == EmptyView {
    @_silgen_name("$s7SwiftUI22ContentUnavailableViewVA2A5LabelVyAA4TextVAA5ImageVGRszAGSgRs_AA05EmptyE0VRs0_rlE_06systemH011descriptionACyAjkMGAA18LocalizedStringKeyV_SSAKtcfC")
    public init(encoreKey title: LocalizedStringKey, systemImage: String, description: Text?) {
        self.init { SwiftUI.Label(title, systemImage: systemImage) } description: { description } actions: { EmptyView() }
    }

    @_silgen_name("$s7SwiftUI22ContentUnavailableViewVA2A5LabelVyAA4TextVAA5ImageVGRszAGSgRs_AA05EmptyE0VRs0_rlE_5image11descriptionACyAjkMGAA18LocalizedStringKeyV_SSAKtcfC")
    public init(encoreKey title: LocalizedStringKey, image: String, description: Text?) {
        self.init { SwiftUI.Label(title, image: image) } description: { description } actions: { EmptyView() }
    }

    @_silgen_name("$s7SwiftUI22ContentUnavailableViewVA2A5LabelVyAA4TextVAA5ImageVGRszAGSgRs_AA05EmptyE0VRs0_rlE_06systemH011descriptionACyAjkMGqd___SSAKtcSyRd__lufC")
    public init<S: StringProtocol>(encoreText title: S, systemImage: String, description: Text?) {
        self.init { SwiftUI.Label(title, systemImage: systemImage) } description: { description } actions: { EmptyView() }
    }

    @_silgen_name("$s7SwiftUI22ContentUnavailableViewVA2A5LabelVyAA4TextVAA5ImageVGRszAGSgRs_AA05EmptyE0VRs0_rlE_5image11descriptionACyAjkMGqd___SSAKtcSyRd__lufC")
    public init<S: StringProtocol>(encoreText title: S, image: String, description: Text?) {
        self.init { SwiftUI.Label(title, image: image) } description: { description } actions: { EmptyView() }
    }
}

extension ContentUnavailableView where Label == SearchUnavailableContent.Label, Description == SearchUnavailableContent.Description,
        Actions == SearchUnavailableContent.Actions {
    public static var encoreSearch: Self {
        @_silgen_name("$s7SwiftUI22ContentUnavailableViewVA2A06SearchdC0V5LabelVRszAE11DescriptionVRs_AE7ActionsVRs0_rlE6searchACyAgiKGvgZ")
        get { .search(text: "") }
    }
}
