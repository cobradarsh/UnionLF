// UIKit's gesture recognizers on SwiftUI views (iOS 18). EncoreApps16 has the types, but its gesture(_:) leaves the view as it is.
//
// iOS 16 lets UIKit views into a screen, so one that nobody sees is put behind the view that gets the gesture. It gives the recognizer to the
// UIKit view that the whole screen is drawn in, and lets it have only the touches that begin inside of its own bounds.
import SwiftUI
import UIKit

@MainActor @preconcurrency public protocol UIGestureRecognizerRepresentable {
    associatedtype UIGestureRecognizerType: UIGestureRecognizer
    associatedtype Coordinator = Void
    typealias Context = UIGestureRecognizerRepresentableContext<Self>
    typealias CoordinateSpaceConverter = UIGestureRecognizerRepresentableCoordinateSpaceConverter
    @MainActor @preconcurrency func makeCoordinator(converter: Self.CoordinateSpaceConverter) -> Self.Coordinator
    @MainActor @preconcurrency func makeUIGestureRecognizer(context: Self.Context) -> Self.UIGestureRecognizerType
    @MainActor @preconcurrency func updateUIGestureRecognizer(_ recognizer: Self.UIGestureRecognizerType, context: Self.Context)
    @MainActor @preconcurrency func handleUIGestureRecognizerAction(_ recognizer: Self.UIGestureRecognizerType, context: Self.Context)
}
extension UIGestureRecognizerRepresentable {
    @MainActor @preconcurrency public func updateUIGestureRecognizer(_ recognizer: Self.UIGestureRecognizerType, context: Self.Context) {}
    @MainActor @preconcurrency public func handleUIGestureRecognizerAction(_ recognizer: Self.UIGestureRecognizerType, context: Self.Context) {}
}
extension UIGestureRecognizerRepresentable where Self.Coordinator == () {
    @MainActor @preconcurrency public func makeCoordinator(converter: Self.CoordinateSpaceConverter) {}
}

public struct UIGestureRecognizerRepresentableContext<Representable> where Representable: UIGestureRecognizerRepresentable {
    public let coordinator: Representable.Coordinator
    public let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter
}

/// Where the view is, and what the recognizer says.
private final class Place {
    weak var view: UIView?
    weak var recognizer: UIGestureRecognizer?
    var geometry: GeometryProxy?
}

public struct UIGestureRecognizerRepresentableCoordinateSpaceConverter {
    private let place: Place
    fileprivate init(_ place: Place) { self.place = place }

    /// From the view's own space.
    private func convert(_ point: CGPoint, to space: CoordinateSpace) -> CGPoint {
        guard space != .local, let origin = place.geometry?.frame(in: space).origin else { return point }
        return CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }
    public func location(in coordinateSpace: some CoordinateSpaceProtocol) -> CGPoint {
        guard let view = place.view, let recognizer = place.recognizer else { return .zero }
        return convert(recognizer.location(in: view), to: coordinateSpace.coordinateSpace)
    }
    /// The spaces of one screen differ in where they begin, so a distance is the same in all of them.
    public func velocity(in coordinateSpace: some CoordinateSpaceProtocol) -> CGPoint? { (place.recognizer as? UIPanGestureRecognizer)?.velocity(in: place.view) }
    public func translation(in coordinateSpace: some CoordinateSpaceProtocol) -> CGPoint? { (place.recognizer as? UIPanGestureRecognizer)?.translation(in: place.view) }
    public func convert(globalPoint: CGPoint, to coordinateSpace: some CoordinateSpaceProtocol = .local) -> CGPoint {
        guard let origin = place.geometry?.frame(in: CoordinateSpace.global).origin else { return globalPoint }
        return convert(CGPoint(x: globalPoint.x - origin.x, y: globalPoint.y - origin.y), to: coordinateSpace.coordinateSpace)
    }
}

/// Behind the view that has the gesture, as large as it.
private final class GestureAnchor: UIView {
    var recognizer: UIGestureRecognizer?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        attach()
    }
    func attach() {
        guard let recognizer else { return }
        var holder = window == nil ? nil : superview
        while let view = holder, !NSStringFromClass(type(of: view)).contains("HostingView"), let next = view.superview { holder = next }
        guard recognizer.view !== holder else { return }
        recognizer.view?.removeGestureRecognizer(recognizer)
        holder?.addGestureRecognizer(recognizer)
    }
}

/// Gets what a recognizer says, and stands before the delegate that the app gave it.
private final class GestureKeeper: NSObject, UIGestureRecognizerDelegate {
    weak var anchor: UIView?
    var act: () -> Void = {}
    private weak var theirs: UIGestureRecognizerDelegate?

    func keep(_ recognizer: UIGestureRecognizer) {
        guard recognizer.delegate !== self else { return }
        // UIKit asks at once, and only once, what a delegate can do.
        theirs = recognizer.delegate
        recognizer.delegate = self
    }
    @objc func fire() { act() }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let anchor, anchor.window != nil, anchor.bounds.contains(touch.location(in: anchor)) else { return false }
        return theirs?.gestureRecognizer?(recognizer, shouldReceive: touch) ?? true
    }
    override func responds(to selector: Selector!) -> Bool { super.responds(to: selector) || theirs?.responds(to: selector) ?? false }
    override func forwardingTarget(for selector: Selector!) -> Any? { theirs }
}

private struct GestureCarrier<Representable: UIGestureRecognizerRepresentable>: UIViewRepresentable {
    let representable: Representable, geometry: GeometryProxy

    @MainActor final class Coordinator {
        let place = Place(), keeper = GestureKeeper()
        var recognizer: Representable.UIGestureRecognizerType?, context: Representable.Context?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> GestureAnchor {
        let view = GestureAnchor(), own = context.coordinator
        view.isUserInteractionEnabled = false
        (own.place.view, own.place.geometry, own.keeper.anchor) = (view, geometry, view)
        let converter = Representable.CoordinateSpaceConverter(own.place)
        let theirs = Representable.Context(coordinator: representable.makeCoordinator(converter: converter), converter: converter)
        let recognizer = representable.makeUIGestureRecognizer(context: theirs)
        (own.context, own.recognizer, own.place.recognizer, view.recognizer) = (theirs, recognizer, recognizer, recognizer)
        recognizer.addTarget(own.keeper, action: #selector(GestureKeeper.fire))
        return view
    }
    func updateUIView(_ view: GestureAnchor, context: Context) {
        let own = context.coordinator, representable = representable
        guard let recognizer = own.recognizer, let theirs = own.context else { return }
        own.place.geometry = geometry
        own.keeper.act = { representable.handleUIGestureRecognizerAction(recognizer, context: theirs) }
        representable.updateUIGestureRecognizer(recognizer, context: theirs)
        own.keeper.keep(recognizer)
        view.attach()
    }
    static func dismantleUIView(_ view: GestureAnchor, coordinator: Coordinator) {
        guard let recognizer = coordinator.recognizer else { return }
        recognizer.view?.removeGestureRecognizer(recognizer)
    }
}

extension View {
    public func gesture(_ representable: some UIGestureRecognizerRepresentable) -> some View {
        background(GeometryReader { GestureCarrier(representable: representable, geometry: $0) }.allowsHitTesting(false))
    }
}
