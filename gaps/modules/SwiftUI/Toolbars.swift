// What a screen asks of its navigation bar: toolbar(removing:) and searchPresentationToolbarBehavior. iOS 16 has no such settings, so a view
// behind the screen looks for its navigation item and changes that.
import SwiftUI
import UIKit

public struct ToolbarDefaultItemKind: Hashable, Sendable {
    private let number: Int
    init(_ number: Int) { self.number = number }
    /// Only wide screens have such a button.
    public static var sidebarToggle: ToolbarDefaultItemKind { ToolbarDefaultItemKind(0) }
    public static var title: ToolbarDefaultItemKind { ToolbarDefaultItemKind(1) }
}

public struct SearchPresentationToolbarBehavior: Hashable, Sendable {
    let keepsBar: Bool
    init(keepsBar: Bool) { self.keepsBar = keepsBar }
    public static var automatic: SearchPresentationToolbarBehavior { SearchPresentationToolbarBehavior(keepsBar: false) }
    public static var avoidHidingContent: SearchPresentationToolbarBehavior { SearchPresentationToolbarBehavior(keepsBar: true) }
}

/// In the place of a title that is not to be seen.
private final class EncoreNoTitle: UIView {}

private final class EncoreBarView: UIView {
    var hidesTitle = false
    var keepsBar: Bool?
    private weak var item: UINavigationItem?
    private weak var blank: EncoreNoTitle?              // only the one that this view has put there may go: another setting has a view of its own
    private var watch: [NSKeyValueObservation] = []

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { leave() } else { later() }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        later()
    }
    func later() { DispatchQueue.main.async { [weak self] in self?.look() } }

    private func look() {
        guard window != nil else { return }
        let found = navigationItem()
        if found !== item {
            leave()
            item = found
            // SwiftUI sets the item up anew when something on the screen changes.
            if let found {
                watch = [found.observe(\.titleView) { [weak self] _, _ in self?.change() }, found.observe(\.searchController) { [weak self] _, _ in self?.change() }]
            }
        }
        change()
    }
    private func change() {
        guard let item else { return }
        if hidesTitle {
            guard item.titleView == nil else { return limit(item) }                 // a view of the app's own stays
            let view = EncoreNoTitle()
            blank = view
            item.titleView = view
        } else if let blank, item.titleView === blank {
            item.titleView = nil
        }
        limit(item)
    }
    private func limit(_ item: UINavigationItem) {
        if let keepsBar, let search = item.searchController, search.hidesNavigationBarDuringPresentation == keepsBar {
            search.hidesNavigationBarDuringPresentation = !keepsBar
        }
    }
    func leave() {
        watch = []
        if let blank, item?.titleView === blank { item?.titleView = nil }
        item = nil
    }

    /// The one of the screen that this view is in, or of the first screen of a NavigationStack that is inside the modified view.
    private func navigationItem() -> UINavigationItem? {
        var next: UIResponder? = self
        while let responder = next {
            if let controller = responder as? UIViewController {
                if controller.parent is UINavigationController { return controller.navigationItem }
                for child in controller.children {
                    if let top = (child as? UINavigationController)?.topViewController { return top.navigationItem }
                }
            }
            next = responder.next
        }
        return nil
    }
}

private struct EncoreBar: UIViewRepresentable {
    var hidesTitle = false
    var keepsBar: Bool?
    func makeUIView(context: Context) -> EncoreBarView {
        let view = EncoreBarView()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: EncoreBarView, context: Context) {
        (view.hidesTitle, view.keepsBar) = (hidesTitle, keepsBar)
        view.later()
    }
    static func dismantleUIView(_ view: EncoreBarView, coordinator: ()) { view.leave() }
}
private struct EncoreBarSettings: ViewModifier {
    let bar: EncoreBar
    func body(content: Content) -> some View { content.background(bar.allowsHitTesting(false).accessibilityHidden(true)) }
}

extension View {
    nonisolated public func toolbar(removing defaultItemKind: ToolbarDefaultItemKind?) -> some View {
        modifier(EncoreBarSettings(bar: EncoreBar(hidesTitle: defaultItemKind == .title)))
    }
    nonisolated public func searchPresentationToolbarBehavior(_ behavior: SearchPresentationToolbarBehavior) -> some View {
        modifier(EncoreBarSettings(bar: EncoreBar(keepsBar: behavior.keepsBar)))
    }
}
