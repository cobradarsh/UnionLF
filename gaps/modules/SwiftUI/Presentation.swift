// Sheets. iOS 16 on an iPhone has one size for them, so PresentationSizing only has to exist: it changes nothing.
import SwiftUI

public struct PresentationSizingRoot: Sendable {
    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { proposal.replacingUnspecifiedDimensions() }
}
public struct PresentationSizingContext: Sendable {}

public protocol PresentationSizing {
    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize
}

public struct AutomaticPresentationSizing: PresentationSizing, Sendable {
    public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { .unspecified }
}
public struct FormPresentationSizing: PresentationSizing, Sendable {
    public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { .unspecified }
}
public struct PagePresentationSizing: PresentationSizing, Sendable {
    public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { .unspecified }
}
public struct FittedPresentationSizing: PresentationSizing, Sendable {
    public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { ProposedViewSize(root.sizeThatFits(.unspecified)) }
}

extension PresentationSizing where Self == AutomaticPresentationSizing { public static var automatic: AutomaticPresentationSizing { AutomaticPresentationSizing() } }
extension PresentationSizing where Self == FormPresentationSizing { public static var form: FormPresentationSizing { FormPresentationSizing() } }
extension PresentationSizing where Self == PagePresentationSizing { public static var page: PagePresentationSizing { PagePresentationSizing() } }
extension PresentationSizing where Self == FittedPresentationSizing { public static var fitted: FittedPresentationSizing { FittedPresentationSizing() } }

extension PresentationSizing {
    public func sticky(horizontal: Bool = false, vertical: Bool = false) -> some PresentationSizing { self }
    public func fitted(horizontal: Bool, vertical: Bool) -> some PresentationSizing { self }
}

extension View {
    nonisolated public func presentationSizing(_ sizing: some PresentationSizing) -> some View { self }
}
