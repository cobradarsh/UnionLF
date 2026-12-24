// iOS 18's Swift functions of Vision, beyond the text recognition that Encore Lite has.
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import VisionStub

public enum CoordinateOrigin: Hashable { case upperLeft, lowerLeft }

extension NormalizedPoint {
    public init(normalizedPoint: CGPoint) { self.init(x: normalizedPoint.x, y: normalizedPoint.y) }
    public static var zero: NormalizedPoint { NormalizedPoint(x: 0, y: 0) }
    public func verticallyFlipped() -> NormalizedPoint { NormalizedPoint(x: x, y: 1 - y) }
    public func toImageCoordinates(_ imageSize: CGSize, origin: CoordinateOrigin = .lowerLeft) -> CGPoint {
        CGPoint(x: x * imageSize.width, y: (origin == .upperLeft ? 1 - y : y) * imageSize.height)
    }
}
extension NormalizedRect {
    public func verticallyFlipped() -> NormalizedRect {
        NormalizedRect(x: cgRect.minX, y: 1 - cgRect.maxY, width: cgRect.width, height: cgRect.height)
    }
    public func toImageCoordinates(_ imageSize: CGSize, origin: CoordinateOrigin = .lowerLeft) -> CGRect {
        CGRect(x: cgRect.minX * imageSize.width, y: (origin == .upperLeft ? 1 - cgRect.maxY : cgRect.minY) * imageSize.height,
               width: cgRect.width * imageSize.width, height: cgRect.height * imageSize.height)
    }
}

public enum VisionError: Error {
    case dataUnavailable(String), internalError(String), invalidArgument(String), invalidFormat(String), invalidImage(String), invalidModel(String)
    case invalidOperation(String), ioError(String), operationFailed(String), outOfBoundsError(String), outOfMemory(String)
    case pixelBufferCreationFailed(CVReturn)
    case requestCancelled(String), timeout(String), timeStampNotFound(String), unsupportedComputeDevice(String), unsupportedComputeStage(String)
    case unsupportedRequest(String), unsupportedRevision(String)
}

// MARK: - What stands in front of a picture

// iOS 16 finds people, not other things: they are the one "instance".
@_silgen_name("encore_people") private func people(_ image: CIImage, _ orientation: UInt32) -> Unmanaged<CVPixelBuffer>?

public struct PixelBufferObservation: VisionObservation, @unchecked Sendable {
    let mask: Mask
    public var uuid: UUID { mask.uuid }
    public var confidence: Float { 1 }
    public var timeRange: CMTimeRange? { nil }
    public var description: String { "PixelBufferObservation \(uuid)" }
}
public struct InstanceMaskObservation: VisionObservation, @unchecked Sendable {
    let mask: Mask
    public var allInstances: IndexSet { [1] }
    public var allInstancesMask: PixelBufferObservation { PixelBufferObservation(mask: mask) }
    public var uuid: UUID { mask.uuid }
    public var confidence: Float { 1 }
    public var timeRange: CMTimeRange? { nil }
    public var description: String { "InstanceMaskObservation \(uuid)" }
    public func instanceAtPoint(_ point: NormalizedPoint) -> IndexSet { mask.value(at: point) > 0.5 ? [1] : [] }
    public func generateScaledMask(for instances: IndexSet, scaledToImageFrom requestHandler: ImageRequestHandler) throws -> CVPixelBuffer {
        guard instances.contains(1) else { throw VisionError.invalidArgument("no such instance") }
        return mask.pixels
    }
}
/// How much each point of a picture belongs to a person: from 0 to 1.
struct Mask: Hashable, Codable, @unchecked Sendable {
    let uuid: UUID, pixels: CVPixelBuffer
    init?(_ pixels: CVPixelBuffer) {
        (uuid, self.pixels) = (UUID(), pixels)
        var most: Float = 0
        read { row, _ in for value in row { most = max(most, value) } }
        if most < 0.5 { return nil }
    }
    private func read(_ body: (UnsafeBufferPointer<Float>, Int) -> Void) {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let start = CVPixelBufferGetBaseAddress(pixels) else { return }
        for y in 0..<CVPixelBufferGetHeight(pixels) {
            let row = (start + y * CVPixelBufferGetBytesPerRow(pixels)).assumingMemoryBound(to: Float.self)
            body(UnsafeBufferPointer(start: row, count: CVPixelBufferGetWidth(pixels)), y)
        }
    }
    func value(at point: NormalizedPoint) -> Float {
        var found: Float = 0
        let line = Int((1 - point.y) * CGFloat(CVPixelBufferGetHeight(pixels))), column = Int(point.x * CGFloat(CVPixelBufferGetWidth(pixels)))
        read { row, y in if y == line, row.indices.contains(column) { found = row[column] } }
        return found
    }
    static func == (a: Mask, b: Mask) -> Bool { a.uuid == b.uuid }
    func hash(into hasher: inout Hasher) { hasher.combine(uuid) }
    func encode(to encoder: any Encoder) throws { throw VisionError.invalidOperation("a mask cannot be saved") }
    init(from decoder: any Decoder) throws { throw VisionError.invalidOperation("a mask cannot be read") }
}

public struct GenerateForegroundInstanceMaskRequest: VisionRequest {
    public typealias Result = InstanceMaskObservation?
    public enum Revision: Comparable, Sendable, Codable, Hashable { case revision1 }
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public static let supportedRevisions: [Revision] = [.revision1]
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
}

public final class ImageRequestHandler: @unchecked Sendable {
    private let image: CIImage, orientation: CGImagePropertyOrientation?
    public init(_ image: CIImage, orientation: CGImagePropertyOrientation? = nil) { (self.image, self.orientation) = (image, orientation) }
    public convenience init(_ image: CGImage, orientation: CGImagePropertyOrientation? = nil) { self.init(CIImage(cgImage: image), orientation: orientation) }
    public convenience init(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation?) { self.init(CIImage(cvPixelBuffer: pixelBuffer), orientation: orientation) }

    public func perform<T: VisionRequest>(_ request: T) async throws -> T.Result {
        try Task.checkCancellation()
        if request is GenerateForegroundInstanceMaskRequest {
            let found = await Task.detached { [image, orientation] in people(image, (orientation ?? .up).rawValue)?.takeRetainedValue() }.value
            return found.flatMap(Mask.init).map(InstanceMaskObservation.init(mask:)) as InstanceMaskObservation? as! T.Result
        }
        if let request = request as? any ImageProcessingRequest, let picture = CIContext().createCGImage(image, from: image.extent) {
            return try await run(request, on: picture) as! T.Result
        }
        throw VisionError.unsupportedRequest("\(T.self)")
    }
    private func run<R: ImageProcessingRequest>(_ request: R, on picture: CGImage) async throws -> Any {
        try await request.perform(on: picture, orientation: orientation)
    }
}
