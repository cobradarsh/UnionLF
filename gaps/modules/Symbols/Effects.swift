// The Symbols framework: descriptions of effects. SwiftUI/Symbols.swift and UIKit/SymbolEffects.swift show what iOS 16 can show of them.
// EncoreApps16 has some of these types, but without the configuration that apps read from them, so all of them are replaced.

public protocol SymbolEffect: Hashable, Sendable {
    var configuration: SymbolEffectConfiguration { get }
}
@_marker public protocol TransitionSymbolEffect {}
@_marker public protocol ContentTransitionSymbolEffect {}
@_marker public protocol IndefiniteSymbolEffect {}
@_marker public protocol DiscreteSymbolEffect {}

public struct SymbolEffectConfiguration: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case pulse, bounce, variableColor, scale, appear, disappear, replace, automatic, wiggle, rotate, breathe }
    public let encoreKind: Kind
    public var encoreDown = false
    init(_ kind: Kind, down: Bool = false) { encoreKind = kind; encoreDown = down }
}

public struct PulseSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect {
    public init() {}
    public var byLayer: PulseSymbolEffect { self }
    public var wholeSymbol: PulseSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.pulse) }
}
public struct BounceSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect {
    var isDown = false
    public init() {}
    public var up: BounceSymbolEffect { var new = self; new.isDown = false; return new }
    public var down: BounceSymbolEffect { var new = self; new.isDown = true; return new }
    public var byLayer: BounceSymbolEffect { self }
    public var wholeSymbol: BounceSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.bounce, down: isDown) }
}
public struct VariableColorSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect {
    public init() {}
    public var reversing: VariableColorSymbolEffect { self }
    public var nonReversing: VariableColorSymbolEffect { self }
    public var cumulative: VariableColorSymbolEffect { self }
    public var iterative: VariableColorSymbolEffect { self }
    public var hideInactiveLayers: VariableColorSymbolEffect { self }
    public var dimInactiveLayers: VariableColorSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.variableColor) }
}
public struct ScaleSymbolEffect: SymbolEffect, IndefiniteSymbolEffect {
    var isDown = false
    public init() {}
    public var up: ScaleSymbolEffect { var new = self; new.isDown = false; return new }
    public var down: ScaleSymbolEffect { var new = self; new.isDown = true; return new }
    public var byLayer: ScaleSymbolEffect { self }
    public var wholeSymbol: ScaleSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.scale, down: isDown) }
}
public struct AppearSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, TransitionSymbolEffect {
    public init() {}
    public var up: AppearSymbolEffect { self }
    public var down: AppearSymbolEffect { self }
    public var byLayer: AppearSymbolEffect { self }
    public var wholeSymbol: AppearSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.appear) }
}
public struct DisappearSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, TransitionSymbolEffect {
    public init() {}
    public var up: DisappearSymbolEffect { self }
    public var down: DisappearSymbolEffect { self }
    public var byLayer: DisappearSymbolEffect { self }
    public var wholeSymbol: DisappearSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.disappear) }
}
public struct ReplaceSymbolEffect: SymbolEffect, ContentTransitionSymbolEffect {
    public init() {}
    public var downUp: ReplaceSymbolEffect { self }
    public var upUp: ReplaceSymbolEffect { self }
    public var offUp: ReplaceSymbolEffect { self }
    public var byLayer: ReplaceSymbolEffect { self }
    public var wholeSymbol: ReplaceSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.replace) }
}
extension ReplaceSymbolEffect {
    public struct MagicReplace: SymbolEffect, ContentTransitionSymbolEffect {
        public var configuration: SymbolEffectConfiguration { .init(.replace) }
    }
    public func magic(fallback: ReplaceSymbolEffect) -> MagicReplace { MagicReplace() }
    public static var downUp: ReplaceSymbolEffect { ReplaceSymbolEffect() }
    public static var upUp: ReplaceSymbolEffect { ReplaceSymbolEffect() }
    public static var offUp: ReplaceSymbolEffect { ReplaceSymbolEffect() }
}
public struct AutomaticSymbolEffect: SymbolEffect, ContentTransitionSymbolEffect, TransitionSymbolEffect {
    public init() {}
    public var configuration: SymbolEffectConfiguration { .init(.automatic) }
}
public struct WiggleSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect {
    public init() {}
    public var clockwise: WiggleSymbolEffect { self }
    public var counterClockwise: WiggleSymbolEffect { self }
    public var left: WiggleSymbolEffect { self }
    public var right: WiggleSymbolEffect { self }
    public var up: WiggleSymbolEffect { self }
    public var down: WiggleSymbolEffect { self }
    public var forward: WiggleSymbolEffect { self }
    public var backward: WiggleSymbolEffect { self }
    public func custom(angle: Double) -> WiggleSymbolEffect { self }
    public var byLayer: WiggleSymbolEffect { self }
    public var wholeSymbol: WiggleSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.wiggle) }
}
public struct RotateSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect {
    var backwards = false
    public init() {}
    public var clockwise: RotateSymbolEffect { var new = self; new.backwards = false; return new }
    public var counterClockwise: RotateSymbolEffect { var new = self; new.backwards = true; return new }
    public var byLayer: RotateSymbolEffect { self }
    public var wholeSymbol: RotateSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.rotate, down: backwards) }
}
public struct BreatheSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, DiscreteSymbolEffect {
    public init() {}
    public var pulse: BreatheSymbolEffect { self }
    public var plain: BreatheSymbolEffect { self }
    public var byLayer: BreatheSymbolEffect { self }
    public var wholeSymbol: BreatheSymbolEffect { self }
    public var configuration: SymbolEffectConfiguration { .init(.breathe) }
}

public struct SymbolEffectOptions: Hashable, Sendable {
    public var encoreSpeed = 1.0
    public var encoreCount: Int?                // times; nil: as the effect likes
    public var encoreRepeats: Bool?
    init() {}
    private func with(_ change: (inout SymbolEffectOptions) -> Void) -> SymbolEffectOptions { var new = self; change(&new); return new }

    public static var `default`: SymbolEffectOptions { SymbolEffectOptions() }
    public static func speed(_ speed: Double) -> SymbolEffectOptions { SymbolEffectOptions().speed(speed) }
    public func speed(_ speed: Double) -> SymbolEffectOptions { with { $0.encoreSpeed = speed } }
    public static func `repeat`(_ count: Int?) -> SymbolEffectOptions { SymbolEffectOptions().repeat(count) }
    public func `repeat`(_ count: Int?) -> SymbolEffectOptions { with { $0.encoreCount = count; $0.encoreRepeats = count == nil } }
    public static var repeating: SymbolEffectOptions { SymbolEffectOptions().repeating }
    public var repeating: SymbolEffectOptions { with { $0.encoreCount = nil; $0.encoreRepeats = true } }
    public static var nonRepeating: SymbolEffectOptions { SymbolEffectOptions().nonRepeating }
    public var nonRepeating: SymbolEffectOptions { with { $0.encoreCount = 1; $0.encoreRepeats = false } }

    public struct RepeatBehavior: Hashable, Sendable {
        let count: Int?
        public static var periodic: RepeatBehavior { RepeatBehavior(count: nil) }
        public static func periodic(_ count: Int? = nil, delay: Double? = nil) -> RepeatBehavior { RepeatBehavior(count: count) }
        public static var continuous: RepeatBehavior { RepeatBehavior(count: nil) }
    }
    public func `repeat`(_ behavior: RepeatBehavior) -> SymbolEffectOptions { self.repeat(behavior.count) }
    public static func `repeat`(_ behavior: RepeatBehavior) -> SymbolEffectOptions { SymbolEffectOptions().repeat(behavior.count) }
}
