// What Symbols.swift needs to know of EncoreApps16, whose module for transitions has this name. Nothing of it goes into EncoreGaps16.
import SwiftUI

public enum TransitionPhase { case willAppear, identity, didDisappear; public var isIdentity: Bool { fatalError() } }
public struct TransitionProperties {}
public struct _Transition_ContentTransition {}
public struct PlaceholderContentView<Value>: View { public var body: Never { fatalError() } }

@MainActor @preconcurrency public protocol Transition {
    associatedtype Body: View
    @ViewBuilder @MainActor @preconcurrency func body(content: Self.Content, phase: TransitionPhase) -> Self.Body
    @MainActor @preconcurrency static var properties: TransitionProperties { get }
    typealias Content = PlaceholderContentView<Self>
    @MainActor @preconcurrency func _makeContentTransition(transition: inout _Transition_ContentTransition)
}
extension Transition {
    @MainActor @preconcurrency public static var properties: TransitionProperties { fatalError() }
    @MainActor @preconcurrency public func _makeContentTransition(transition: inout _Transition_ContentTransition) { fatalError() }
}
