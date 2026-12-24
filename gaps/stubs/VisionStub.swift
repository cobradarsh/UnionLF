// The part of iOS 18's Vision that EncoreApps16 has, as it declares it: its protocols ask for less than those in Xcode's SDK.
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO

public struct NormalizedPoint: Equatable, Hashable, Codable, Sendable {
    public init(x: CGFloat, y: CGFloat) { fatalError() }
    public var x: CGFloat { fatalError() }
    public var y: CGFloat { fatalError() }
}
public struct NormalizedRect: Equatable, Hashable, Codable, Sendable {
    public init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) { fatalError() }
    public var cgRect: CGRect { fatalError() }
    public static var fullImage: NormalizedRect { fatalError() }
}
public protocol VisionObservation: CustomStringConvertible, Codable, Hashable, Sendable {
    var uuid: UUID { get }
    var confidence: Float { get }
    var timeRange: CMTimeRange? { get }
}
public protocol VisionRequest: CustomStringConvertible, Hashable, Sendable {
    associatedtype Result
}
extension VisionRequest { public var description: String { fatalError() } }
public struct EncoreImageSource {}
public protocol ImageProcessingRequest: VisionRequest {
    var regionOfInterest: NormalizedRect { get set }
    func _encorePerform(on source: EncoreImageSource, orientation: CGImagePropertyOrientation?) async throws -> Result
}
extension ImageProcessingRequest {
    public func perform(on image: CGImage, orientation: CGImagePropertyOrientation? = nil) async throws -> Result { fatalError() }
}
