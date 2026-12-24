import AppIntents
import SwiftUI

extension Toggle {
    /// Shows what the intent's owner says, so it moves when the intent has changed that.
    public init<I: AppIntent>(isOn: Bool, intent: I, @ViewBuilder label: () -> Label) {
        self.init(isOn: Binding(get: { isOn }, set: { _ in start(intent) }), label: label)
    }
}
extension View {
    public func accessibilityAction<I: AppIntent>(_ actionKind: AccessibilityActionKind = .default, intent: I) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityAction(actionKind) { start(intent) }
    }
}
private func start(_ intent: some AppIntent) { Task { @MainActor in _ = try? await intent.perform() } }
