// The photo picker. EncoreApps16 has types of its own under PhotosUI's names, and SwiftUI's photosPicker(isPresented:…) crashes when it is
// given one of those. tools/build_deb.py hides them, so apps use the ones of iOS 16. This is what iOS 16's lack.
import PhotosUI
import UIKit

public struct PHPickerMode: Hashable, Sendable {
    let compactLook: Bool
    public static let `default` = PHPickerMode(compactLook: false)
    public static let compact = PHPickerMode(compactLook: true)
}

// iOS 16's picker has one look, with all its buttons and margins.
extension PHPickerConfiguration {
    public var mode: PHPickerMode { get { .default } set {} }
    public var disabledCapabilities: PHPickerCapabilities { get { [] } set {} }
    public var edgesWithoutContentMargins: NSDirectionalRectEdge { get { [] } set {} }

    public struct EncoreUpdate {
        public var selectionLimit: Int?
        public var edgesWithoutContentMargins: NSDirectionalRectEdge?
        public init() {}
    }
}

extension PHPickerViewController {
    /// A picker that is open keeps its settings.
    public func updatePicker(using configuration: PHPickerConfiguration.EncoreUpdate) {}
}
