// Effects on symbols, as far as they can be drawn with what iOS 16 can do to any view: the whole symbol is moved or dimmed, not its layers.
import EncoreTransitions
import Encore_Symbols
import SwiftUI

public typealias EncoreConfiguration = Encore_Symbols.SymbolEffectConfiguration
public typealias EncoreOptions = Encore_Symbols.SymbolEffectOptions

private struct EncoreActive: ViewModifier {
    let config: EncoreConfiguration, options: EncoreOptions, isActive: Bool
    @State private var phase = false

    private var pulses: Bool { [.pulse, .variableColor, .breathe].contains(config.encoreKind) && options.encoreRepeats != false }
    func body(content: Content) -> some View {
        let on = isActive && phase, scales = config.encoreKind == .scale && isActive
        content
            .opacity(config.encoreKind == .disappear && isActive ? 0 : on && pulses ? 0.4 : 1)
            .animation(on && pulses ? .easeInOut(duration: 0.9 / max(options.encoreSpeed, 0.1)).repeatForever(autoreverses: true) : .easeInOut(duration: 0.25), value: on)
            .rotationEffect(on && config.encoreKind == .rotate ? .degrees(config.encoreDown ? -360 : 360) : .zero)
            .animation(on && config.encoreKind == .rotate ? .linear(duration: 2 / max(options.encoreSpeed, 0.1)).repeatForever(autoreverses: false) : .default, value: on)
            .scaleEffect(scales ? (config.encoreDown ? 0.85 : 1.15) : 1)
            .animation(.spring(), value: isActive)
            .onAppear { phase = true }
    }
}

private struct EncoreOnce<Value: Equatable>: ViewModifier {
    let config: EncoreConfiguration, options: EncoreOptions, value: Value
    @State private var away = false

    func body(content: Content) -> some View {
        let dims = [.pulse, .variableColor, .breathe].contains(config.encoreKind)
        content
            .scaleEffect(away && !dims ? (config.encoreDown ? 0.8 : 1.2) : 1)
            .opacity(away && dims ? 0.4 : 1)
            .animation(.spring(response: 0.25 / max(options.encoreSpeed, 0.1), dampingFraction: 0.55), value: away)
            .onChange(of: value) { _ in
                away = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { away = false }
            }
    }
}

@frozen public struct _IndefiniteSymbolEffectModifier: ViewModifier {
    var config: EncoreConfiguration
    var options: EncoreOptions
    var isActive: Bool
    public func body(content: Content) -> some View { content.modifier(EncoreActive(config: config, options: options, isActive: isActive)) }
}

@frozen public struct _DiscreteSymbolEffectModifier<T: Equatable>: ViewModifier {
    var config: EncoreConfiguration
    var options: EncoreOptions
    var value: T
    public func body(content: Content) -> some View { content.modifier(EncoreOnce(config: config, options: options, value: value)) }
}

/// A symbol that comes and goes: it grows and appears.
@frozen public struct SymbolEffectTransition: EncoreTransitions.Transition {
    var config: EncoreConfiguration
    var options: EncoreOptions
    public func body(content: EncoreTransitions.PlaceholderContentView<Self>, phase: EncoreTransitions.TransitionPhase) -> some View {
        content.scaleEffect(phase.isIdentity ? 1 : 0.6).opacity(phase.isIdentity ? 1 : 0)
    }
}

extension ContentTransition {
    public static func symbolEffect<T: Encore_Symbols.ContentTransitionSymbolEffect & Encore_Symbols.SymbolEffect>(_ effect: T, options: EncoreOptions) -> ContentTransition { .opacity }
}
