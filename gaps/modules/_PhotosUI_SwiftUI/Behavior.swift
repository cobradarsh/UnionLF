// iOS 16's picker reports what was chosen when it is closed, and it always covers the screen, with all its buttons.
import PhotosUI
import SwiftUI

extension PhotosPickerSelectionBehavior {
    public static var continuous: PhotosPickerSelectionBehavior { .default }
    public static var continuousAndOrdered: PhotosPickerSelectionBehavior { .ordered }
}

public struct PhotosPickerStyle: Hashable, Sendable {
    let look: Int
    public static let presentation = PhotosPickerStyle(look: 0)
    public static let inline = PhotosPickerStyle(look: 1)
    public static let compact = PhotosPickerStyle(look: 2)
}

extension View {
    public func photosPickerStyle(_ style: PhotosPickerStyle) -> some View { self }
    public func photosPickerDisabledCapabilities(_ disabledCapabilities: PHPickerCapabilities) -> some View { self }
    public func photosPickerAccessoryVisibility(_ visibility: Visibility, edges: Edge.Set = .all) -> some View { self }
}
