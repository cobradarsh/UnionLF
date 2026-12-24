// Toolbars, lists, menus and gestures.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Toolbars

/// EncoreApps16's only knows the small title.
public struct ToolbarTitleDisplayMode {
    let title: NavigationBarItem.TitleDisplayMode
    public static var automatic: ToolbarTitleDisplayMode { .init(title: .automatic) }
    public static var large: ToolbarTitleDisplayMode { .init(title: .large) }
    public static var inlineLarge: ToolbarTitleDisplayMode { .init(title: .large) }
    public static var inline: ToolbarTitleDisplayMode { .init(title: .inline) }
}
public struct SearchPresentationToolbarBehavior {
    let hides: Bool
    public static var automatic: SearchPresentationToolbarBehavior { .init(hides: true) }
    public static var avoidHidingContent: SearchPresentationToolbarBehavior { .init(hides: false) }
}
extension View {
    public func toolbarTitleDisplayMode(_ mode: ToolbarTitleDisplayMode) -> some View { navigationBarTitleDisplayMode(mode.title) }
    /// iOS 16 calls these toolbar(_:for:) and toolbarBackground(_:for:). EncoreApps16 leaves the bars as they are.
    @ViewBuilder public func toolbarVisibility(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {
        switch bars.count {
        case 0: toolbar(visibility, for: .automatic)
        case 1: toolbar(visibility, for: bars[0])
        case 2: toolbar(visibility, for: bars[0], bars[1])
        default: toolbar(visibility, for: bars[0], bars[1], bars[2])
        }
    }
    @ViewBuilder public func toolbarBackgroundVisibility(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {
        switch bars.count {
        case 0: toolbarBackground(visibility, for: .automatic)
        case 1: toolbarBackground(visibility, for: bars[0])
        case 2: toolbarBackground(visibility, for: bars[0], bars[1])
        default: toolbarBackground(visibility, for: bars[0], bars[1], bars[2])
        }
    }
    /// iOS 16 always hides the toolbar during a search.
    public func searchPresentationToolbarBehavior(_ behavior: SearchPresentationToolbarBehavior) -> some View { self }
}

/// What a toolbar has inside of `if #available`: its items are read out and made again. EncoreApps16's is not CustomizableToolbarContent.
@frozen public struct LimitedAvailabilityToolbarContent: ToolbarContent, CustomizableToolbarContent {
    @usableFromInline let storage: AnyObject
    private final class Items {
        var found: [(placement: ToolbarItemPlacement, view: AnyView)] = []
        func collect(_ value: Any, _ depth: Int) {
            guard depth < 8 else { return }
            let parts = Mirror(reflecting: value).children.map(\.value)
            if String(describing: type(of: value)).hasPrefix("ToolbarItem"), let view = parts.lazy.compactMap({ $0 as? any View }).first {
                found.append((parts.lazy.compactMap { $0 as? ToolbarItemPlacement }.first ?? .automatic, AnyView(view)))
            } else {
                for part in parts { collect(part, depth + 1) }
            }
        }
    }
    public init(erasing content: some ToolbarContent) {
        let items = Items()
        items.collect(content, 0)
        storage = items
    }
    @ToolbarContentBuilder public var body: some CustomizableToolbarContent {
        item(0)
        item(1)
        item(2)
        item(3)
        item(4)
        item(5)
    }
    private func item(_ number: Int) -> ToolbarItem<String, AnyView>? {
        let found = (storage as! Items).found
        return number < found.count ? ToolbarItem(id: "encore.\(number)", placement: found[number].placement) { found[number].view } : nil
    }
}
extension ToolbarContent {
    @ToolbarContentBuilder public func hidden(_ hidden: Bool = true) -> some ToolbarContent { if !hidden { self } }
}

// MARK: - Menus, pickers, lists, files

/// iOS 16 shows a group in a menu as a row of symbols, as a palette is.
public struct PaletteControlGroupStyle: ControlGroupStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { ControlGroup { configuration.content }.controlGroupStyle(.automatic) }
}
extension Picker {
    /// iOS 16 shows the choice itself.
    public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(selection: selection, content: content, label: label)
    }
}
extension Picker where Label == Text {
    public init(_ titleKey: LocalizedStringKey, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(titleKey, selection: selection, content: content)
    }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(title, selection: selection, content: content)
    }
}

/// Tells that a window for files was closed without a choice, which iOS 16 does not.
private struct Cancellation<Presented: View>: View {
    let isPresented: Binding<Bool>, cancelled: () -> Void
    let presented: (_ finished: @escaping () -> Void) -> Presented
    @State private var finished = false
    var body: some View {
        presented { finished = true }.onChange(of: isPresented.wrappedValue) { shown in
            if shown { finished = false } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if !finished { cancelled() } } }
        }
    }
}
extension View {
    public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool,
                             onCompletion: @escaping (_ result: Result<[URL], any Error>) -> Void, onCancellation: @escaping () -> Void) -> some View {
        Cancellation(isPresented: isPresented, cancelled: onCancellation) { finished in
            fileImporter(isPresented: isPresented, allowedContentTypes: allowedContentTypes, allowsMultipleSelection: allowsMultipleSelection) { finished(); onCompletion($0) }
        }
    }
    public func fileExporter<D: FileDocument>(isPresented: Binding<Bool>, document: D?, contentTypes: [UTType] = [], defaultFilename: String? = nil,
                                              onCompletion: @escaping (_ result: Result<URL, any Error>) -> Void, onCancellation: @escaping () -> Void = {}) -> some View {
        Cancellation(isPresented: isPresented, cancelled: onCancellation) { finished in
            fileExporter(isPresented: isPresented, document: document, contentType: contentTypes.first ?? D.writableContentTypes.first ?? .data, defaultFilename: defaultFilename) { finished(); onCompletion($0) }
        }
    }
    public func listSectionSpacing(_ spacing: CGFloat) -> some View { listSectionSpacing(ListSectionSpacing.custom(spacing)) }
    public func onContinuousHover(coordinateSpace: some CoordinateSpaceProtocol, perform action: @escaping (HoverPhase) -> Void) -> some View {
        onContinuousHover(coordinateSpace: coordinateSpace.coordinateSpace, perform: action)
    }
}
extension MatchedTransitionSourceConfiguration {
    /// iOS 16 has no zoom from one view into another, so there is nothing behind it.
    public func background(_ color: Color) -> some MatchedTransitionSourceConfiguration { self }
}
extension Label where Title == Text, Icon == Image {
    public init(_ titleKey: LocalizedStringKey, image resource: ImageResource) { self.init { Text(titleKey) } icon: { Image(resource) } }
}

// MARK: - Gestures

public struct RotateGesture: Gesture {
    public struct Value: Equatable, Sendable {
        public var time: Date
        public var rotation: Angle
        public var velocity: Angle
        public var startAnchor: UnitPoint
        public var startLocation: CGPoint
    }
    public var minimumAngleDelta: Angle
    public init(minimumAngleDelta: Angle = .degrees(1)) { self.minimumAngleDelta = minimumAngleDelta }
    /// iOS 16 tells the angle only.
    public var body: _MapGesture<RotationGesture, Value> {
        RotationGesture(minimumAngleDelta: minimumAngleDelta).map { Value(time: Date(), rotation: $0, velocity: .zero, startAnchor: .center, startLocation: .zero) }
    }
}
