// iOS 17's maps with content, for iOS 16, drawn by MapKit's own view. Encore Lite has the beginning of this (markers on a map that starts at
// a region); everything that names these types has to come from one place, so all of it is here.
import MapKit
import SwiftUI

/// What is on a map.
public struct EncorePart {
    enum Kind {
        case marker(title: String?, CLLocationCoordinate2D)
        case view(CLLocationCoordinate2D, UnitPoint, AnyView)
        case user(UnitPoint, AnyView)
        case line(MKPolyline)
    }
    let kind: Kind
    var tag: AnyHashable?
    var color: UIColor?
    var stroke = StrokeStyle(lineWidth: 1)
    var titles = Visibility.automatic
}

public protocol MapContent {
    var _encoreParts: [EncorePart] { get }
}
extension Never: MapContent { public var _encoreParts: [EncorePart] { [] } }
extension Optional: MapContent where Wrapped: MapContent { public var _encoreParts: [EncorePart] { self?._encoreParts ?? [] } }
extension Group: MapContent where Content: MapContent {
    public var _encoreParts: [EncorePart] { Mirror(reflecting: self).children.lazy.compactMap { $0.value as? any MapContent }.first?._encoreParts ?? [] }
}

public struct EmptyMapContent: MapContent {
    public init() {}
    public var _encoreParts: [EncorePart] { [] }
}
@frozen public struct TupleMapContent<T>: MapContent {
    public var value: T
    public init(_ value: T) { self.value = value }
    public var _encoreParts: [EncorePart] {
        if let one = value as? any MapContent { return one._encoreParts }
        return Mirror(reflecting: value).children.flatMap { ($0.value as? any MapContent)?._encoreParts ?? [] }
    }
}

extension ForEach: MapContent where Content: MapContent {
    public var _encoreParts: [EncorePart] { data.flatMap { content($0)._encoreParts } }
}
/// SwiftUI's own, for views (Runtime.c): what kind of content it is makes no difference to it.
@_silgen_name("encore_for_each")
private func forEach<Data: RandomAccessCollection, ID, Content: MapContent>(_ data: __owned Data, _ content: __owned @escaping (Data.Element) -> Content)
    -> ForEach<Data, ID, Content> where Data.Element: Identifiable, ID == Data.Element.ID
extension ForEach where Content: MapContent {
    public init(_ data: Data, content: @escaping (Data.Element) -> Content) where ID == Data.Element.ID, Data.Element: Identifiable { self = forEach(data, content) }
}

public struct Marker<Label: View>: MapContent {
    let title: String?, coordinate: CLLocationCoordinate2D
    public init(_ titleKey: LocalizedStringKey, coordinate: CLLocationCoordinate2D) where Label == Text {
        let key = Mirror(reflecting: titleKey).children.first { $0.label == "key" }?.value as? String
        (title, self.coordinate) = (key.map { NSLocalizedString($0, comment: "") }, coordinate)
    }
    public init(_ title: some StringProtocol, coordinate: CLLocationCoordinate2D) where Label == Text { (self.title, self.coordinate) = (String(title), coordinate) }
    public var _encoreParts: [EncorePart] { [EncorePart(kind: .marker(title: title, coordinate))] }
}

public struct Annotation<Label: View, Content: View>: MapContent {
    let coordinate: CLLocationCoordinate2D, anchor: UnitPoint, content: Content, label: Label
    public init(coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        (self.coordinate, self.anchor, self.content, self.label) = (coordinate, anchor, content(), label())
    }
    public init(_ title: some StringProtocol, coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Content) where Label == Text {
        self.init(coordinate: coordinate, anchor: anchor, content: content) { Text(title) }
    }
    public init(_ titleKey: LocalizedStringKey, coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Content) where Label == Text {
        self.init(coordinate: coordinate, anchor: anchor, content: content) { Text(titleKey) }
    }
    public var _encoreParts: [EncorePart] {
        let view = content.overlay(alignment: .bottom) {
            label.font(.caption2.weight(.semibold)).fixedSize().alignmentGuide(.bottom) { $0[.top] - 2 }.allowsHitTesting(false)
        }
        return [EncorePart(kind: .view(coordinate, anchor, AnyView(view)))]
    }
}

public struct UserAnnotation<Content: View>: MapContent {
    let anchor: UnitPoint, content: () -> Content
    public init(anchor: UnitPoint = .center, @ViewBuilder content: @escaping () -> Content) { (self.anchor, self.content) = (anchor, content) }
    public var _encoreParts: [EncorePart] { [EncorePart(kind: .user(anchor, AnyView(content())))] }
}

public struct MapPolyline: MapContent {
    let line: MKPolyline
    public init(_ polyline: MKPolyline) { line = polyline }
    public init(coordinates: [CLLocationCoordinate2D]) { line = MKPolyline(coordinates: coordinates, count: coordinates.count) }
    public init(points: [MKMapPoint]) { line = MKPolyline(points: points, count: points.count) }
    public var _encoreParts: [EncorePart] { [EncorePart(kind: .line(line))] }
}

private struct EncoreChanged<Content: MapContent>: MapContent {
    let content: Content, change: (inout EncorePart) -> Void
    var _encoreParts: [EncorePart] { content._encoreParts.map { var part = $0; change(&part); return part } }
}
extension MapContent {
    public func tag<V: Hashable>(_ tag: V) -> some MapContent { EncoreChanged(content: self) { $0.tag = $0.tag ?? AnyHashable(tag) } }
    public func stroke(_ content: some ShapeStyle, style: StrokeStyle) -> some MapContent {
        let color = (content as? Color).map { UIColor($0) }
        return EncoreChanged(content: self) { ($0.color, $0.stroke) = (color, style) }
    }
    public func stroke(_ content: some ShapeStyle, lineWidth: CGFloat = 1) -> some MapContent { stroke(content, style: StrokeStyle(lineWidth: lineWidth)) }
    public func annotationTitles(_ visibility: Visibility) -> some MapContent { EncoreChanged(content: self) { $0.titles = visibility } }
}

// MARK: - Where a map looks

public struct MapCamera: Equatable {
    public var centerCoordinate: CLLocationCoordinate2D, distance: Double, heading: Double, pitch: Double
    public init(centerCoordinate: CLLocationCoordinate2D, distance: Double, heading: Double = 0, pitch: Double = 0) {
        (self.centerCoordinate, self.distance, self.heading, self.pitch) = (centerCoordinate, distance, heading, pitch)
    }
    public init(_ camera: MKMapCamera) {
        self.init(centerCoordinate: camera.centerCoordinate, distance: camera.centerCoordinateDistance, heading: camera.heading, pitch: camera.pitch)
    }
    public static func == (a: MapCamera, b: MapCamera) -> Bool {
        a.centerCoordinate.latitude == b.centerCoordinate.latitude && a.centerCoordinate.longitude == b.centerCoordinate.longitude
            && a.distance == b.distance && a.heading == b.heading && a.pitch == b.pitch
    }
}
/// How far a map can be moved: not limited on iOS 16.
public struct MapCameraBounds {
    public init(minimumDistance: Double? = nil, maximumDistance: Double? = nil) {}
}
public struct MapCameraPosition: Equatable {
    enum Kind { case automatic, camera, region, rect, item, user }
    var kind = Kind.automatic
    public internal(set) var camera: MapCamera?
    public internal(set) var region: MKCoordinateRegion?
    public internal(set) var rect: MKMapRect?
    public internal(set) var item: MKMapItem?
    public internal(set) var positionedByUser = false
    public internal(set) var followsUserHeading = false
    var fallback: [MapCameraPosition] = []

    public var followsUserLocation: Bool { kind == .user }
    public var fallbackPosition: MapCameraPosition? { fallback.first }
    public static var automatic: MapCameraPosition { MapCameraPosition() }
    public static func camera(_ camera: MapCamera) -> MapCameraPosition { MapCameraPosition(kind: .camera, camera: camera) }
    public static func region(_ region: MKCoordinateRegion) -> MapCameraPosition { MapCameraPosition(kind: .region, region: region) }
    public static func rect(_ rect: MKMapRect) -> MapCameraPosition { MapCameraPosition(kind: .rect, rect: rect) }
    public static func item(_ item: MKMapItem, allowsAutomaticPitch: Bool = true) -> MapCameraPosition { MapCameraPosition(kind: .item, item: item) }
    public static func userLocation(followsHeading: Bool = false, fallback: MapCameraPosition) -> MapCameraPosition {
        MapCameraPosition(kind: .user, followsUserHeading: followsHeading, fallback: [fallback])
    }
    public static func == (a: MapCameraPosition, b: MapCameraPosition) -> Bool {
        func same(_ a: MKCoordinateRegion?, _ b: MKCoordinateRegion?) -> Bool {
            guard let a, let b else { return a == nil && b == nil }
            return a.center.latitude == b.center.latitude && a.center.longitude == b.center.longitude
                && a.span.latitudeDelta == b.span.latitudeDelta && a.span.longitudeDelta == b.span.longitudeDelta
        }
        func same(_ a: MKMapRect?, _ b: MKMapRect?) -> Bool {
            guard let a, let b else { return a == nil && b == nil }
            return MKMapRectEqualToRect(a, b)
        }
        return a.kind == b.kind && a.camera == b.camera && same(a.region, b.region) && same(a.rect, b.rect) && a.item == b.item
            && a.positionedByUser == b.positionedByUser && a.followsUserHeading == b.followsUserHeading && a.fallback == b.fallback
    }
}
extension _MapKit_SwiftUI.MapInteractionModes {
    public static var pitch: _MapKit_SwiftUI.MapInteractionModes { .init(rawValue: 4) }
    public static var rotate: _MapKit_SwiftUI.MapInteractionModes { .init(rawValue: 8) }
}

public struct MapCameraUpdateContext { public let camera: MapCamera, region: MKCoordinateRegion, rect: MKMapRect }
public struct MapCameraUpdateFrequency {
    let isContinuous: Bool
    public static var onEnd: MapCameraUpdateFrequency { .init(isContinuous: false) }
    public static var continuous: MapCameraUpdateFrequency { .init(isContinuous: true) }
}

// MARK: - Looks

public struct PointOfInterestCategories: ExpressibleByArrayLiteral {
    let filter: MKPointOfInterestFilter
    public static var all: PointOfInterestCategories { .init(filter: .includingAll) }
    public static var excludingAll: PointOfInterestCategories { .init(filter: .excludingAll) }
    public static func including(_ categories: [MKPointOfInterestCategory]) -> PointOfInterestCategories { .init(filter: MKPointOfInterestFilter(including: categories)) }
    public static func excluding(_ categories: [MKPointOfInterestCategory]) -> PointOfInterestCategories { .init(filter: MKPointOfInterestFilter(excluding: categories)) }
    init(filter: MKPointOfInterestFilter) { self.filter = filter }
    public init(arrayLiteral: MKPointOfInterestCategory...) { filter = MKPointOfInterestFilter(including: arrayLiteral) }
}
public struct MapStyle {
    public struct Elevation {
        let isRealistic: Bool
        public static var automatic: Elevation { .init(isRealistic: false) }
        public static var flat: Elevation { .init(isRealistic: false) }
        public static var realistic: Elevation { .init(isRealistic: true) }
        var style: MKMapConfiguration.ElevationStyle { isRealistic ? .realistic : .flat }
    }
    public struct StandardEmphasis {
        let isMuted: Bool
        public static var automatic: StandardEmphasis { .init(isMuted: false) }
        public static var muted: StandardEmphasis { .init(isMuted: true) }
    }
    let make: () -> MKMapConfiguration
    public static var standard: MapStyle { standard() }
    public static var imagery: MapStyle { imagery() }
    public static var hybrid: MapStyle { hybrid() }
    public static func standard(elevation: Elevation = .automatic, emphasis: StandardEmphasis = .automatic, pointsOfInterest: PointOfInterestCategories = .all,
                                showsTraffic: Bool = false) -> MapStyle {
        MapStyle {
            let new = MKStandardMapConfiguration(elevationStyle: elevation.style, emphasisStyle: emphasis.isMuted ? .muted : .default)
            (new.pointOfInterestFilter, new.showsTraffic) = (pointsOfInterest.filter, showsTraffic)
            return new
        }
    }
    public static func imagery(elevation: Elevation = .automatic) -> MapStyle { MapStyle { MKImageryMapConfiguration(elevationStyle: elevation.style) } }
    public static func hybrid(elevation: Elevation = .automatic, pointsOfInterest: PointOfInterestCategories = .all, showsTraffic: Bool = false) -> MapStyle {
        MapStyle {
            let new = MKHybridMapConfiguration(elevationStyle: elevation.style)
            (new.pointOfInterestFilter, new.showsTraffic) = (pointsOfInterest.filter, showsTraffic)
            return new
        }
    }
}
