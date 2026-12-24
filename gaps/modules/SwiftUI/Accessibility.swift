// VoiceOver and the other helpers.
import SwiftUI

public struct AccessibilityDirectTouchOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let silentOnTouch = AccessibilityDirectTouchOptions(rawValue: 1)
    public static let requiresActivation = AccessibilityDirectTouchOptions(rawValue: 2)
}
extension AccessibilityTraits {
    /// VoiceOver says "button" on iOS 16.
    public static var isToggle: AccessibilityTraits { .isButton }
}

// The functions that can be switched off. Those for a String are in EncoreApps16.
extension View {
    public typealias EncoreAccessible = ModifiedContent<Self, AccessibilityAttachmentModifier>
    private var unchanged: EncoreAccessible { accessibilityAddTraits([]) }
    public func accessibilityHint(_ hint: Text, isEnabled: Bool) -> EncoreAccessible { isEnabled ? accessibilityHint(hint) : unchanged }
    public func accessibilityHint(_ hintKey: LocalizedStringKey, isEnabled: Bool) -> EncoreAccessible { isEnabled ? accessibilityHint(hintKey) : unchanged }
    public func accessibilityInputLabels(_ inputLabels: [Text], isEnabled: Bool) -> EncoreAccessible { isEnabled ? accessibilityInputLabels(inputLabels) : unchanged }
    public func accessibilityActivationPoint(_ activationPoint: CGPoint, isEnabled: Bool) -> EncoreAccessible { isEnabled ? accessibilityActivationPoint(activationPoint) : unchanged }
    public func accessibilityActivationPoint(_ activationPoint: UnitPoint, isEnabled: Bool) -> EncoreAccessible { isEnabled ? accessibilityActivationPoint(activationPoint) : unchanged }
    public func accessibilityRespondsToUserInteraction(_ respondsToUserInteraction: Bool, isEnabled: Bool) -> EncoreAccessible {
        isEnabled ? accessibilityRespondsToUserInteraction(respondsToUserInteraction) : unchanged
    }
    public func accessibilityDirectTouch(_ isDirectTouchArea: Bool = true, options: AccessibilityDirectTouchOptions = []) -> EncoreAccessible {
        isDirectTouchArea ? accessibilityAddTraits(.allowsDirectInteraction) : unchanged
    }
}
extension ModifiedContent where Modifier == AccessibilityAttachmentModifier {
    public func accessibilityHint(_ hint: Text, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityHint(hint) : self }
    public func accessibilityHint(_ hintKey: LocalizedStringKey, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityHint(hintKey) : self }
    public func accessibilityHint<S: StringProtocol>(_ hint: S, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityHint(hint) : self }
    public func accessibilityLabel(_ label: Text, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityLabel(label) : self }
    public func accessibilityHidden(_ hidden: Bool, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityHidden(hidden) : self }
    public func accessibilityIdentifier(_ identifier: String, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityIdentifier(identifier) : self }
    public func accessibilityInputLabels(_ inputLabels: [Text], isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityInputLabels(inputLabels) : self }
    public func accessibilityActivationPoint(_ activationPoint: UnitPoint, isEnabled: Bool) -> ModifiedContent<Content, Modifier> { isEnabled ? accessibilityActivationPoint(activationPoint) : self }
    public func accessibilityRespondsToUserInteraction(_ respondsToUserInteraction: Bool, isEnabled: Bool) -> ModifiedContent<Content, Modifier> {
        isEnabled ? accessibilityRespondsToUserInteraction(respondsToUserInteraction) : self
    }
    public func accessibilityDirectTouch(_ isDirectTouchArea: Bool = true, options: AccessibilityDirectTouchOptions = []) -> ModifiedContent<Content, Modifier> {
        isDirectTouchArea ? accessibilityAddTraits(.allowsDirectInteraction) : accessibilityRemoveTraits(.allowsDirectInteraction)
    }
}
