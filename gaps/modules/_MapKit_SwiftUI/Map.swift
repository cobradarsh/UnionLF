import MapKit
import SwiftUI

private struct EncoreStyleKey: EnvironmentKey { static var defaultValue: MapStyle? { nil } }
private struct EncoreControlsKey: EnvironmentKey { static var defaultValue: Visibility { .automatic } }
private struct EncoreWatchersKey: EnvironmentKey { static var defaultValue: [(MapCameraUpdateFrequency, (MapCameraUpdateContext) -> Void)] { [] } }
extension EnvironmentValues {
    fileprivate var encoreMapStyle: MapStyle? { get { self[EncoreStyleKey.self] } set { self[EncoreStyleKey.self] = newValue } }
    fileprivate var encoreMapControls: Visibility { get { self[EncoreControlsKey.self] } set { self[EncoreControlsKey.self] = newValue } }
    fileprivate var encoreMapWatchers: [(MapCameraUpdateFrequency, (MapCameraUpdateContext) -> Void)] {
        get { self[EncoreWatchersKey.self] }
        set { self[EncoreWatchersKey.self] = newValue }
    }
}
extension View {
    public func mapStyle(_ value: MapStyle) -> some View { environment(\.encoreMapStyle, value) }
    public func mapControlVisibility(_ visibility: Visibility) -> some View { environment(\.encoreMapControls, visibility) }
    public func onMapCameraChange(frequency: MapCameraUpdateFrequency = .onEnd, _ action: @escaping (MapCameraUpdateContext) -> Void) -> some View {
        transformEnvironment(\.encoreMapWatchers) { $0.append((frequency, action)) }
    }
    public func onMapCameraChange(frequency: MapCameraUpdateFrequency = .onEnd, _ action: @escaping () -> Void) -> some View {
        onMapCameraChange(frequency: frequency) { (_: MapCameraUpdateContext) in action() }
    }
}

// MARK: - The view

public struct MapContentView<SelectionValue: Hashable, Content: MapContent>: View {
    let first: MapCameraPosition, position: Binding<MapCameraPosition>?, modes: _MapKit_SwiftUI.MapInteractionModes, selection: Binding<SelectionValue?>?, content: Content
    public var body: some View {
        EncoreMap(first: first, position: position, modes: modes, parts: content._encoreParts, selected: selection?.wrappedValue.map(AnyHashable.init),
                  select: selection.map { selection in { selection.wrappedValue = $0?.base as? SelectionValue } })
    }
}

private struct EncoreMap: UIViewRepresentable {
    let first: MapCameraPosition, position: Binding<MapCameraPosition>?, modes: _MapKit_SwiftUI.MapInteractionModes, parts: [EncorePart]
    let selected: AnyHashable?, select: ((AnyHashable?) -> Void)?

    func makeCoordinator() -> EncoreMapKeeper { EncoreMapKeeper() }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        let keeper = context.coordinator, all = modes == .all
        (keeper.binding, keeper.select, keeper.watchers) = (position, select, context.environment.encoreMapWatchers)
        (map.isScrollEnabled, map.isZoomEnabled) = (modes.contains(.pan), modes.contains(.zoom))
        (map.isRotateEnabled, map.isPitchEnabled) = (all || modes.contains(.rotate), all || modes.contains(.pitch))
        map.showsCompass = context.environment.encoreMapControls != .hidden
        if let style = context.environment.encoreMapStyle { map.preferredConfiguration = style.make() }
        keeper.show(parts, on: map)
        let wanted = position?.wrappedValue ?? first
        if keeper.position == nil || position != nil && keeper.position != wanted {
            let animated = keeper.position != nil && context.transaction.animation != nil
            keeper.position = wanted
            keeper.move(map, to: wanted, animated: animated)
        }
        keeper.mark(selected, on: map)
    }
}

private final class EncorePoint: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    let title: String?
    var part: EncorePart
    init(_ coordinate: CLLocationCoordinate2D, _ title: String?, _ part: EncorePart) { (self.coordinate, self.title, self.part) = (coordinate, title, part) }
}
/// Shows a SwiftUI view at a point of the map.
private final class EncoreHost: MKAnnotationView {
    private let host = UIHostingController(rootView: AnyView(EmptyView()))
    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        host.view.backgroundColor = .clear
        addSubview(host.view)
    }
    required init?(coder: NSCoder) { nil }
    func show(_ view: AnyView, at anchor: UnitPoint) {
        host.rootView = view
        let size = host.sizeThatFits(in: CGSize(width: 1000, height: 1000))
        bounds.size = size
        host.view.frame = CGRect(origin: .zero, size: size)
        centerOffset = CGPoint(x: (0.5 - anchor.x) * size.width, y: (0.5 - anchor.y) * size.height)
    }
}

private final class EncoreMapKeeper: NSObject, MKMapViewDelegate {
    var binding: Binding<MapCameraPosition>?, select: ((AnyHashable?) -> Void)?, watchers: [(MapCameraUpdateFrequency, (MapCameraUpdateContext) -> Void)] = []
    var position: MapCameraPosition?
    private var points: [EncorePoint] = [], lines: [(MKPolyline, EncorePart)] = [], user: EncorePart?, movedByUser = false, marking = false

    func show(_ parts: [EncorePart], on map: MKMapView) {
        var points: [EncorePoint] = [], lines: [(MKPolyline, EncorePart)] = []
        user = nil
        for part in parts {
            switch part.kind {
            case .marker(let title, let coordinate): points.append(EncorePoint(coordinate, title, part))
            case .view(let coordinate, _, _): points.append(EncorePoint(coordinate, nil, part))
            case .line(let line): lines.append((line, part))
            case .user: user = part
            }
        }
        if map.showsUserLocation != (user != nil) { map.showsUserLocation = user != nil }
        // Points that are still there keep their views.
        if points.count == self.points.count, zip(points, self.points).allSatisfy({ $0.title == $1.title && $0.part.titles == $1.part.titles }) {
            for (new, old) in zip(points, self.points) {
                old.part = new.part
                if old.coordinate.latitude != new.coordinate.latitude || old.coordinate.longitude != new.coordinate.longitude { old.coordinate = new.coordinate }
                if case .view(_, let anchor, let content) = new.part.kind { (map.view(for: old) as? EncoreHost)?.show(content, at: anchor) }
            }
        } else {
            map.removeAnnotations(self.points)
            map.addAnnotations(points)
            self.points = points
        }
        if case .user(let anchor, let content)? = user?.kind { (map.view(for: map.userLocation) as? EncoreHost)?.show(content, at: anchor) }
        let before = self.lines
        self.lines = lines
        if !lines.elementsEqual(before, by: { $0.0 === $1.0 && $0.1.color == $1.1.color && $0.1.stroke == $1.1.stroke }) {
            map.removeOverlays(before.map(\.0))
            map.addOverlays(lines.map(\.0))
        }
    }

    func move(_ map: MKMapView, to position: MapCameraPosition, animated: Bool) {
        if position.positionedByUser { return }
        if map.userTrackingMode != .none, position.kind != .user { map.setUserTrackingMode(.none, animated: false) }
        switch position.kind {
        case .camera:
            guard let to = position.camera else { return }
            map.setCamera(MKMapCamera(lookingAtCenter: to.centerCoordinate, fromDistance: to.distance, pitch: to.pitch, heading: to.heading), animated: animated)
        case .region:
            if let region = position.region, CLLocationCoordinate2DIsValid(region.center) { map.setRegion(map.regionThatFits(region), animated: animated) }
        case .rect:
            if let rect = position.rect { map.setVisibleMapRect(rect, animated: animated) }
        case .item:
            if let item = position.item { map.setRegion(MKCoordinateRegion(center: item.placemark.coordinate, latitudinalMeters: 1000, longitudinalMeters: 1000), animated: animated) }
        case .user:
            if map.userLocation.location == nil, let fallback = position.fallbackPosition { move(map, to: fallback, animated: animated) }
            map.setUserTrackingMode(position.followsUserHeading ? .followWithHeading : .follow, animated: animated)
        case .automatic:
            // Everything that is on it, once the map has a size.
            guard !map.bounds.isEmpty else { return DispatchQueue.main.async { [weak self, weak map] in if let map, !map.bounds.isEmpty { self?.move(map, to: position, animated: false) } } }
            let rect = points.map { MKMapRect(origin: MKMapPoint($0.coordinate), size: MKMapSize(width: 0, height: 0)) }.reduce(MKMapRect.null) { $0.union($1) }
            let whole = lines.reduce(rect) { $0.union($1.0.boundingMapRect) }
            guard !whole.isNull else { return }
            let least = 1000 * MKMapPointsPerMeterAtLatitude(MKMapPoint(x: whole.midX, y: whole.midY).coordinate.latitude)
            map.setVisibleMapRect(whole.insetBy(dx: min(0, (whole.width - least) / 2), dy: min(0, (whole.height - least) / 2)),
                                  edgePadding: UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40), animated: animated)
        }
    }

    func mark(_ selected: AnyHashable?, on map: MKMapView) {
        guard select != nil else { return }
        marking = true
        defer { marking = false }
        let now = map.selectedAnnotations.compactMap { $0 as? EncorePoint }.first
        guard now?.part.tag != selected else { return }
        if let now { map.deselectAnnotation(now, animated: true) }
        if let selected, let point = points.first(where: { $0.part.tag == selected }) { map.selectAnnotation(point, animated: true) }
    }

    // MARK: What the map tells

    func mapView(_ map: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        func host(_ content: AnyView, _ anchor: UnitPoint) -> MKAnnotationView {
            let view = map.dequeueReusableAnnotationView(withIdentifier: "encore") as? EncoreHost ?? EncoreHost(annotation: annotation, reuseIdentifier: "encore")
            view.annotation = annotation
            view.show(content, at: anchor)
            return view
        }
        if annotation is MKUserLocation, case .user(let anchor, let content)? = user?.kind { return host(content, anchor) }
        guard let point = annotation as? EncorePoint else { return nil }
        if case .view(_, let anchor, let content) = point.part.kind { return host(content, anchor) }
        let marker = MKMarkerAnnotationView(annotation: point, reuseIdentifier: nil)
        if point.part.titles != .automatic { marker.titleVisibility = point.part.titles == .hidden ? .hidden : .visible }
        return marker
    }
    func mapView(_ map: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
        let new = MKPolylineRenderer(polyline: line), part = lines.first { $0.0 === line }?.1, stroke = part?.stroke ?? StrokeStyle()
        (new.strokeColor, new.lineWidth, new.lineCap, new.lineJoin) = (part?.color ?? map.tintColor, stroke.lineWidth, stroke.lineCap, stroke.lineJoin)
        if !stroke.dash.isEmpty { (new.lineDashPattern, new.lineDashPhase) = (stroke.dash.map { $0 as NSNumber }, stroke.dashPhase) }
        return new
    }
    func mapView(_ map: MKMapView, didSelect annotation: any MKAnnotation) {
        if !marking, let point = annotation as? EncorePoint, let tag = point.part.tag { select?(tag) }
    }
    func mapView(_ map: MKMapView, didDeselect annotation: any MKAnnotation) { if !marking, annotation is EncorePoint { select?(nil) } }

    func mapView(_ map: MKMapView, regionWillChangeAnimated animated: Bool) {
        movedByUser = map.subviews.first?.gestureRecognizers?.contains { [.began, .changed, .ended].contains($0.state) } ?? false
    }
    func mapViewDidChangeVisibleRegion(_ map: MKMapView) { tell(map, whileMoving: true) }
    func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) {
        if movedByUser, let binding {
            movedByUser = false
            var new = MapCameraPosition()
            new.positionedByUser = true
            position = new
            binding.wrappedValue = new
        }
        tell(map, whileMoving: false)
    }
    private func tell(_ map: MKMapView, whileMoving: Bool) {
        let now = MapCameraUpdateContext(camera: MapCamera(map.camera), region: map.region, rect: map.visibleMapRect)
        for (frequency, action) in watchers where !whileMoving || frequency.isContinuous { action(now) }
    }
}

// MARK: - Map's new initialisers

// All that a Map stores is its content, so a function that returns the content makes a Map. An initialiser owns what it is given.
@_silgen_name("$s15_MapKit_SwiftUI0A0V15initialPosition6bounds16interactionModes5scope7contentACyAA0A11ContentViewVys5NeverOqd__GGAA0a6CameraF0V_AA0aO6BoundsVSgAA0a11InteractionI0V0cD09NamespaceV2IDVSgqd__yXEtcAMRszAA0aL0Rd__lufC")
public func encoreMap<C: MapContent>(_ position: __owned MapCameraPosition, _ bounds: __owned MapCameraBounds?, _ modes: __owned _MapKit_SwiftUI.MapInteractionModes,
                                     _ scope: __owned Namespace.ID?, _ content: () -> C) -> MapContentView<Never, C> {
    MapContentView(first: position, position: nil, modes: modes, selection: nil, content: content())
}
@_silgen_name("$s15_MapKit_SwiftUI0A0V8position6bounds16interactionModes9selection5scope7contentACyAA0A11ContentViewVyqd__qd_0_GG0cD07BindingVyAA0A14CameraPositionVG_AA0aO6BoundsVSgAA0a11InteractionH0VAPyqd__SgGAN9NamespaceV2IDVSgqd_0_yXEtcALRszSHRd__AA0aL0Rd_0_r0_lufC")
public func encoreMap<S: Hashable, C: MapContent>(_ position: __owned Binding<MapCameraPosition>, _ bounds: __owned MapCameraBounds?,
                                                  _ modes: __owned _MapKit_SwiftUI.MapInteractionModes, _ selection: __owned Binding<S?>,
                                                  _ scope: __owned Namespace.ID?, _ content: () -> C) -> MapContentView<S, C> {
    MapContentView(first: position.wrappedValue, position: position, modes: modes, selection: selection, content: content())
}
