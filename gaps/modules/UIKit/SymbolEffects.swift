// Effects on symbols in image views, as far as iOS 16 can draw them: the whole picture is moved or dimmed, not its layers.
import Encore_Symbols
import UIKit

@MainActor public struct UISymbolEffectCompletionContext {
    public let isFinished: Bool
    public private(set) weak var sender: AnyObject?
    public let effect: any Encore_Symbols.SymbolEffect
}
public typealias UISymbolEffectCompletion = (UISymbolEffectCompletionContext) -> Void

extension UIImageView {
    public func addSymbolEffect(_ effect: some Encore_Symbols.SymbolEffect & Encore_Symbols.DiscreteSymbolEffect, options: Encore_Symbols.SymbolEffectOptions = .default,
                                animated: Bool = true, completion: UISymbolEffectCompletion? = nil) { encoreShow(effect, options, animated, completion) }
    public func addSymbolEffect(_ effect: some Encore_Symbols.SymbolEffect & Encore_Symbols.IndefiniteSymbolEffect, options: Encore_Symbols.SymbolEffectOptions = .default,
                                animated: Bool = true, completion: UISymbolEffectCompletion? = nil) { encoreShow(effect, options, animated, completion) }
    public func addSymbolEffect(_ effect: some Encore_Symbols.SymbolEffect & Encore_Symbols.DiscreteSymbolEffect & Encore_Symbols.IndefiniteSymbolEffect,
                                options: Encore_Symbols.SymbolEffectOptions = .default, animated: Bool = true, completion: UISymbolEffectCompletion? = nil) {
        encoreShow(effect, options, animated, completion)
    }

    public func setSymbolImage(_ image: UIImage, contentTransition: some Encore_Symbols.SymbolEffect & Encore_Symbols.ContentTransitionSymbolEffect,
                               options: Encore_Symbols.SymbolEffectOptions = .default, completion: UISymbolEffectCompletion? = nil) {
        UIView.transition(with: self, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState],
                          animations: { self.image = image }) { [weak self] finished in
            completion?(UISymbolEffectCompletionContext(isFinished: finished, sender: self, effect: contentTransition))
        }
    }

    public func removeAllSymbolEffects(options: Encore_Symbols.SymbolEffectOptions = .default, animated: Bool = true) {
        for key in layer.animationKeys() ?? [] where key.hasPrefix("encore.") { layer.removeAnimation(forKey: key) }
    }

    private func encoreShow(_ effect: any Encore_Symbols.SymbolEffect, _ options: Encore_Symbols.SymbolEffectOptions, _ animated: Bool, _ completion: UISymbolEffectCompletion?) {
        let kind = effect.configuration.encoreKind, down = effect.configuration.encoreDown
        let path: String, values: [Double], duration: Double
        var goesOn = false, stays = false
        switch kind {
        case .pulse, .variableColor, .breathe: (path, values, duration, goesOn) = ("opacity", [1, 0.35, 1], 1.6, true)
        case .bounce: (path, values, duration) = ("transform.scale", down ? [1, 0.8, 1.05, 1] : [1, 1.2, 0.95, 1], 0.5)
        case .wiggle: (path, values, duration) = ("transform.rotation.z", [0, 0.15, -0.15, 0.1, -0.1, 0], 0.6)
        case .rotate: (path, values, duration, goesOn) = ("transform.rotation.z", [0, down ? -2 * .pi : 2 * .pi], 2, true)
        case .scale: (path, values, duration, stays) = ("transform.scale", [1, down ? 0.85 : 1.15], 0.25, true)
        case .appear: (path, values, duration) = ("opacity", [0, 1], 0.25)
        case .disappear: (path, values, duration, stays) = ("opacity", [1, 0], 0.25, true)
        case .replace, .automatic: return
        }
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = values
        animation.duration = animated ? duration : 0.001
        animation.speed = Float(max(options.encoreSpeed, 0.1))
        if stays {
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        } else if kind != .appear {
            animation.repeatCount = options.encoreCount.map(Float.init) ?? (options.encoreRepeats ?? goesOn ? .infinity : 1)
        }
        if kind == .appear { layer.removeAnimation(forKey: "encore.disappear") }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            completion?(UISymbolEffectCompletionContext(isFinished: true, sender: self, effect: effect))
        }
        layer.add(animation, forKey: "encore.\(kind)")
        CATransaction.commit()
    }
}
