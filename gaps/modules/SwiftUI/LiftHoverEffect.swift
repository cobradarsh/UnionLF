// An iPhone has no pointer, so the effects only have to exist.
import EncoreViews

public struct LiftHoverEffect: CustomHoverEffect {}
public struct HighlightHoverEffect: CustomHoverEffect {}
extension CustomHoverEffect where Self == LiftHoverEffect { public static var lift: LiftHoverEffect { LiftHoverEffect() } }
extension CustomHoverEffect where Self == HighlightHoverEffect { public static var highlight: HighlightHoverEffect { HighlightHoverEffect() } }
