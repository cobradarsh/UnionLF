import Accessibility

extension AccessibilitySettings {
    /// iOS 16 has no such setting: the cursor always blinks.
    public static var prefersNonBlinkingTextInsertionIndicator: Bool { false }
}
