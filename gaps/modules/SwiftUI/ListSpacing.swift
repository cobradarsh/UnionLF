// The space between the sections of a list. iOS 16.5 has an unfinished form of this under the same names: its type takes up one byte where
// apps expect nine, and its function makes a view of another kind. Apps know from the SDK how the view is put together, so they get all of it here.
import SwiftUI

public struct ListSectionSpacing: Sendable {
    public let value: CGFloat?
    public static let `default` = ListSectionSpacing(value: nil), compact = ListSectionSpacing(value: 16)
    public static func custom(_ spacing: CGFloat) -> ListSectionSpacing { ListSectionSpacing(value: spacing) }
}
public struct ListSectionSpacingTraitKey: _ViewTraitKey {
    public static var defaultValue: ListSectionSpacing? { nil }
}
private struct ListSectionSpacingKey: EnvironmentKey { static let defaultValue: ListSectionSpacing? = nil }

extension EnvironmentValues {
    /// Our sections ask for _plainListSectionSpacing (gaps/modules/NewerUI/Section.swift). Plain lists of iOS 16 don't change with it.
    public var listSectionSpacing: ListSectionSpacing? {
        get { self[ListSectionSpacingKey.self] }
        set { self[ListSectionSpacingKey.self] = newValue; _plainListSectionSpacing = newValue?.value }
    }
}
extension View {
    // Exactly these two modifiers: apps count on it.
    nonisolated public func listSectionSpacing(_ spacing: ListSectionSpacing) -> some View {
        modifier(_TraitWritingModifier<ListSectionSpacingTraitKey>(value: spacing)).environment(\.listSectionSpacing, spacing)
    }
    nonisolated public func listSectionSpacing(_ spacing: CGFloat) -> some View { listSectionSpacing(ListSectionSpacing.custom(spacing)) }
}
