// The functions and types in gaps/: each is used here the way apps use it. What can be checked is reported; the rest has to be drawn
// without a crash.
import PhotosUI
import SwiftUI

struct AddedCheck {
    let report: (String) -> Void
    func check(_ what: String, _ good: Bool, _ seen: Any = "") { report((good ? "ok  " : "FAIL") + " \(what)" + ("\(seen)" == "" ? "" : ": \(seen)")) }

    @MainActor func picker() {
        var settings = PHPickerConfiguration(photoLibrary: .shared())
        settings.selection = .continuousAndOrdered
        settings.mode = .compact
        settings.filter = .any(of: [.images, .not(.livePhotos)])
        settings.disabledCapabilities.insert(.search)
        settings.edgesWithoutContentMargins = .all
        settings.selectionLimit = 3
        let controller = PHPickerViewController(configuration: settings)
        var change = PHPickerConfiguration.Update()
        change.selectionLimit = 2
        controller.updatePicker(using: change)
        check("picker", controller.configuration.selectionLimit == 3 && settings.selection == .ordered && settings.disabledCapabilities.isEmpty)
    }
}

/// Opens the photo picker for a moment, as Grok and ChatGPT do.
struct Pickers: View {
    @Binding var open: Bool
    @State private var items: [PhotosPickerItem] = []
    var body: some View {
        PhotosPicker(selection: $items, maxSelectionCount: 3, selectionBehavior: .continuousAndOrdered, matching: .images, photoLibrary: .shared()) {
            Text("Photo picker")
        }
        .photosPicker(isPresented: $open, selection: $items, maxSelectionCount: 3, selectionBehavior: .continuous, matching: .any(of: [.images, .videos]),
                      preferredItemEncoding: .current, photoLibrary: .shared())
        .photosPickerStyle(.presentation).photosPickerDisabledCapabilities([.search]).photosPickerAccessoryVisibility(.hidden, edges: .bottom)
    }
}
