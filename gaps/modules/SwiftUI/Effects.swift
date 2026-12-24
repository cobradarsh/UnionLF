// visualEffect(_:) and what can be done in it. EncoreApps16 knows opacity, offset and scale only, so these replace its functions.
// Shaders are left out: iOS 16's SwiftUI cannot run them.
import SwiftUI
import QuartzCore

public enum EncoreStep: Equatable, Sendable {
    case opacity(Double)
    case blur(CGFloat, opaque: Bool)
    case offset(CGSize)
    case scale(CGSize, UnitPoint)
    case rotation(Angle, UnitPoint)
    case rotation3D(Angle, x: CGFloat, y: CGFloat, z: CGFloat, UnitPoint, anchorZ: CGFloat, perspective: CGFloat)
    case affine(CGAffineTransform)
    case projection(ProjectionTransform)
    case brightness(Double), contrast(Double), grayscale(Double), saturation(Double), hue(Angle)

    /// How a view of this size moves; nil for what does not move it.
    func transform(_ size: CGSize) -> ProjectionTransform? {
        func around(_ anchor: UnitPoint, _ inner: CGAffineTransform) -> ProjectionTransform {
            let x = anchor.x * size.width, y = anchor.y * size.height
            return ProjectionTransform(CGAffineTransform(translationX: -x, y: -y).concatenating(inner).concatenating(CGAffineTransform(translationX: x, y: y)))
        }
        switch self {
        case .offset(let by): return ProjectionTransform(CGAffineTransform(translationX: by.width, y: by.height))
        case .scale(let by, let anchor): return around(anchor, CGAffineTransform(scaleX: by.width, y: by.height))
        case .rotation(let angle, let anchor): return around(anchor, CGAffineTransform(rotationAngle: CGFloat(angle.radians)))
        case .rotation3D(let angle, let x, let y, let z, let anchor, let anchorZ, let perspective):
            let left = anchor.x * size.width, top = anchor.y * size.height
            var turn = CATransform3DIdentity
            turn.m34 = -perspective / max(size.width, size.height, 1)
            turn = CATransform3DRotate(turn, CGFloat(angle.radians), x, y, z)
            turn = CATransform3DTranslate(turn, -left, -top, -anchorZ)
            return ProjectionTransform(turn).concatenating(ProjectionTransform(CGAffineTransform(translationX: left, y: top)))
        case .affine(let by): return ProjectionTransform(by)
        case .projection(let by): return by
        default: return nil
        }
    }

    /// The numbers in it, always in the same order.
    var numbers: [Double] {
        switch self {
        case .opacity(let by), .brightness(let by), .contrast(let by), .grayscale(let by), .saturation(let by): return [by]
        case .blur(let radius, opaque: _): return [Double(radius)]
        case .offset(let by), .scale(let by, _): return [Double(by.width), Double(by.height)]
        case .rotation(let angle, _), .hue(let angle), .rotation3D(let angle, x: _, y: _, z: _, _, anchorZ: _, perspective: _): return [angle.radians]
        case .affine(let by): return [by.a, by.b, by.c, by.d, by.tx, by.ty].map { Double($0) }
        case .projection(let by): return [by.m11, by.m12, by.m13, by.m21, by.m22, by.m23, by.m31, by.m32, by.m33].map { Double($0) }
        }
    }
    /// The same step with other numbers.
    func with(_ next: () -> Double) -> EncoreStep {
        func length() -> CGFloat { CGFloat(next()) }
        func size() -> CGSize { let width = length(); return CGSize(width: width, height: length()) }
        switch self {
        case .opacity: return .opacity(next())
        case .brightness: return .brightness(next())
        case .contrast: return .contrast(next())
        case .grayscale: return .grayscale(next())
        case .saturation: return .saturation(next())
        case .hue: return .hue(.radians(next()))
        case .blur(_, let opaque): return .blur(length(), opaque: opaque)
        case .offset: return .offset(size())
        case .scale(_, let anchor): return .scale(size(), anchor)
        case .rotation(_, let anchor): return .rotation(.radians(next()), anchor)
        case .rotation3D(_, let x, let y, let z, let anchor, let anchorZ, let perspective):
            return .rotation3D(.radians(next()), x: x, y: y, z: z, anchor, anchorZ: anchorZ, perspective: perspective)
        case .affine:
            var by = CGAffineTransform.identity
            (by.a, by.b, by.c, by.d, by.tx, by.ty) = (length(), length(), length(), length(), length(), length())
            return .affine(by)
        case .projection:
            var by = ProjectionTransform()
            (by.m11, by.m12, by.m13, by.m21, by.m22) = (length(), length(), length(), length(), length())
            (by.m23, by.m31, by.m32, by.m33) = (length(), length(), length(), length())
            return .projection(by)
        }
    }
    static func with(_ numbers: [Double], _ steps: [EncoreStep]) -> [EncoreStep] {
        var left = numbers[...]
        return steps.map { step in step.with { left.popFirst() ?? 0 } }
    }
    /// What lies between two effects that are made of the same steps.
    static func between(_ from: [EncoreStep], _ to: [EncoreStep], _ amount: Double) -> [EncoreStep] {
        let start = from.flatMap(\.numbers), end = to.flatMap(\.numbers)
        guard from.count == to.count, start.count == end.count else { return amount < 0.5 ? from : to }
        return with(zip(start, end).map { $0 + ($1 - $0) * amount }, to)
    }
}

/// The numbers of an effect, for animations. With another number of them it is another effect, and nothing lies between the two.
struct EncoreNumbers: VectorArithmetic {
    var values: [Double] = []
    static var zero: EncoreNumbers { EncoreNumbers() }
    static func + (one: EncoreNumbers, other: EncoreNumbers) -> EncoreNumbers {
        if one.values.isEmpty { return other }
        return one.values.count == other.values.count ? EncoreNumbers(values: zip(one.values, other.values).map { $0 + $1 }) : one
    }
    static func - (one: EncoreNumbers, other: EncoreNumbers) -> EncoreNumbers {
        if other.values.isEmpty { return one }
        if one.values.isEmpty { return EncoreNumbers(values: other.values.map { -$0 }) }
        return EncoreNumbers(values: one.values.count == other.values.count ? zip(one.values, other.values).map { $0 - $1 } : one.values.map { _ in 0 })
    }
    mutating func scale(by factor: Double) { values = values.map { $0 * factor } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
}

public protocol VisualEffect: Sendable, Animatable {
    var _encoreSteps: [EncoreStep] { get }
}
extension VisualEffect {
    public var _encoreSteps: [EncoreStep] { [] }
}

public struct EmptyVisualEffect: VisualEffect {
    public init() {}
    public typealias AnimatableData = EmptyAnimatableData
}

struct EncoreEffect: VisualEffect {
    var steps: [EncoreStep]
    var _encoreSteps: [EncoreStep] { steps }
    typealias AnimatableData = EmptyAnimatableData
}

private struct EncoreMotion: GeometryEffect {
    var steps: [EncoreStep]
    var animatableData: EncoreNumbers {
        get { EncoreNumbers(values: steps.flatMap(\.numbers)) }
        set { if newValue.values.count == animatableData.values.count { steps = EncoreStep.with(newValue.values, steps) } }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        steps.reduce(ProjectionTransform()) { sum, step in step.transform(size).map { sum.concatenating($0) } ?? sum }
    }
}

struct EncoreEffects: ViewModifier {
    let steps: [EncoreStep]

    func body(content: Content) -> some View {
        var opacity = 1.0, blur: CGFloat = 0, opaque = false, brightness = 0.0, contrast = 1.0, grayscale = 0.0, saturation = 1.0, hue = Angle.zero
        for step in steps {
            switch step {
            case .opacity(let by): opacity *= by
            case .blur(let radius, let whole): blur += radius; opaque = opaque || whole
            case .brightness(let by): brightness += by
            case .contrast(let by): contrast *= by
            case .grayscale(let by): grayscale = max(grayscale, by)
            case .saturation(let by): saturation *= by
            case .hue(let by): hue += by
            default: break
            }
        }
        return content.blur(radius: blur, opaque: opaque).brightness(brightness).contrast(contrast).grayscale(grayscale).saturation(saturation)
            .hueRotation(hue).opacity(opacity).modifier(EncoreMotion(steps: steps))
    }
}

/// Asks for the effect whenever the view's place or size changes. The question is asked outside of the effect, which does not count then.
private struct EncoreVisual: ViewModifier {
    let effect: (GeometryProxy) -> [EncoreStep]
    @State private var steps: [EncoreStep] = []

    func body(content: Content) -> some View {
        content.modifier(EncoreEffects(steps: steps)).background(GeometryReader { proxy in
            let now = effect(proxy)
            Color.clear.onAppear { steps = now }.onChange(of: now) { steps = $0 }
        })
    }
}

extension View {
    nonisolated public func visualEffect<E: VisualEffect>(_ effect: @escaping @Sendable (EmptyVisualEffect, GeometryProxy) -> E) -> some View {
        modifier(EncoreVisual { effect(EmptyVisualEffect(), $0)._encoreSteps })
    }

    nonisolated public func distortionEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some View { self }
}

extension VisualEffect {
    private func then(_ step: EncoreStep) -> EncoreEffect { EncoreEffect(steps: _encoreSteps + [step]) }

    public func opacity(_ opacity: Double) -> some VisualEffect { then(.opacity(opacity)) }
    public func blur(radius: CGFloat, opaque: Bool = false) -> some VisualEffect { then(.blur(radius, opaque: opaque)) }
    public func brightness(_ amount: Double) -> some VisualEffect { then(.brightness(amount)) }
    public func contrast(_ amount: Double) -> some VisualEffect { then(.contrast(amount)) }
    public func grayscale(_ amount: Double) -> some VisualEffect { then(.grayscale(amount)) }
    public func saturation(_ amount: Double) -> some VisualEffect { then(.saturation(amount)) }
    public func hueRotation(_ angle: Angle) -> some VisualEffect { then(.hue(angle)) }
    public func offset(_ offset: CGSize) -> some VisualEffect { then(.offset(offset)) }
    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some VisualEffect { then(.offset(CGSize(width: x, height: y))) }
    public func scaleEffect(_ scale: CGSize, anchor: UnitPoint = .center) -> some VisualEffect { then(.scale(scale, anchor)) }
    public func scaleEffect(_ s: CGFloat, anchor: UnitPoint = .center) -> some VisualEffect { then(.scale(CGSize(width: s, height: s), anchor)) }
    public func scaleEffect(x: CGFloat = 1.0, y: CGFloat = 1.0, anchor: UnitPoint = .center) -> some VisualEffect {
        then(.scale(CGSize(width: x, height: y), anchor))
    }
    public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some VisualEffect { then(.rotation(angle, anchor)) }
    public func rotation3DEffect(_ angle: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat), anchor: UnitPoint = .center, anchorZ: CGFloat = 0,
                                 perspective: CGFloat = 1) -> some VisualEffect {
        then(.rotation3D(angle, x: axis.x, y: axis.y, z: axis.z, anchor, anchorZ: anchorZ, perspective: perspective))
    }
    public func transformEffect(_ transform: ProjectionTransform) -> some VisualEffect { then(.projection(transform)) }
    public func transformEffect(_ transform: CGAffineTransform) -> some VisualEffect { then(.affine(transform)) }

    public func colorEffect(_ shader: Shader, isEnabled: Bool = true) -> some VisualEffect { self }
    public func distortionEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some VisualEffect { self }
    public func layerEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some VisualEffect { self }
}

// MARK: - Shaders

extension ShaderLibrary {
    public static subscript(dynamicMember name: String) -> ShaderFunction { ShaderFunction(library: .bundle(.main), name: name) }
}

// The values that EncoreApps16's Shader.Argument cannot hold are not kept: nothing reads them.
extension Shader.Argument {
    public static func _float3(_ x: Float, _ y: Float, _ z: Float) -> Shader.Argument { .float2(x, y) }
    public static func _float4(_ x: Float, _ y: Float, _ z: Float, _ w: Float) -> Shader.Argument { .float2(x, y) }
    public static func floatArray(_ array: [Float]) -> Shader.Argument { .float2(array.first ?? 0, Float(array.count)) }
    public static func data(_ data: Data) -> Shader.Argument { .float2(0, Float(data.count)) }
    public static func image(_ image: Image) -> Shader.Argument { .boundingRect }
}

extension Shader {
    public struct EncoreUsageType: Sendable {
        public static var shapeStyle: EncoreUsageType { EncoreUsageType() }
        public static var colorEffect: EncoreUsageType { EncoreUsageType() }
        public static var distortionEffect: EncoreUsageType { EncoreUsageType() }
        public static var layerEffect: EncoreUsageType { EncoreUsageType() }
    }
    nonisolated public func compile(as type: EncoreUsageType) async throws {}
}
