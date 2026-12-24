// Compiled under the module name _Translation_SwiftUI, so the function and the type it returns get Apple's names.
import SwiftUI
import Translation

extension View {
    /// iOS 16 has no translation session to hand to the action, so it never runs. As in Encore's shims/missing/swiftui/ported.
    public func translationTask(_ configuration: TranslationSession.Configuration?, action: @escaping (TranslationSession) async -> Void) -> some View { self }
}
