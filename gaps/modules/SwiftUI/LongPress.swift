// A button with a long press on the same spot:
//     Button { … } label: { … }.highPriorityGesture(LongPressGesture().onEnded { … })
//     Button { … } label: { Picture().gesture(LongPressGesture().onEnded { … }) }
//
// A button of iOS 16 gives up as soon as a gesture that comes before it is under way, and a long press is under way from the first touch on.
// So a short tap does nothing there; later versions press the button. Here a long press doesn't tell the views around it that it is under way,
// only that it has ended or failed: the button goes on until the press was long enough. All other gestures are passed on as they are.
//
// iOS 16's own functions are needed too, so apps get these under other names (link_names.BESIDE, kRenamed in patcher/rewrite.cpp).
import SwiftUI

private protocol LongPress {}
extension LongPressGesture: LongPress {}
extension _EndedGesture: LongPress where Content: LongPress {}
extension _ChangedGesture: LongPress where Content: LongPress {}
extension _MapGesture: LongPress where Content: LongPress {}
extension GestureStateGesture: LongPress where Base: LongPress {}
extension Optional: LongPress where Wrapped: LongPress {}

/// SwiftUI's own GesturePhase, which apps don't get to see: the same cases in the same order.
private enum Phase<Value> { case possible(Value?), active(Value), ended(Value), failed }

/// What is in a _MapGesture on iOS 16: a gesture, and what is to be made of each of its phases. gesture.map { … } changes only the values.
private struct Mapped<Content: Gesture> {
    let content: Content
    let change: (Phase<Content.Value>) -> Phase<Content.Value>
}

/// A gesture as the views around it get to see it.
nonisolated private struct Quiet<Base: Gesture> {
    typealias Whole = _MapGesture<Base, Base.Value>
    let base: Base

    /// Decided by the type alone, not by whether an optional gesture is there: a view must not become another one when it comes and goes.
    static var waits: Bool { Base.self is LongPress.Type && MemoryLayout<Mapped<Base>>.size == MemoryLayout<Whole>.size }
    var waiting: Whole {
        let mapped = Mapped(content: base) { phase in
            if case .active(let value) = phase { return .possible(value) }
            return phase
        }
        return withUnsafeBytes(of: mapped) { $0.baseAddress!.assumingMemoryBound(to: Whole.self).pointee }
    }
}
extension Quiet: Gesture {
    typealias Value = Base.Value
    typealias Body = Never
    var body: Never { fatalError("a gesture that SwiftUI makes by itself") }
    nonisolated static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Base.Value> {
        if waits { return Whole._makeGesture(gesture: gesture[\.waiting], inputs: inputs) }
        return Base._makeGesture(gesture: gesture[\.base], inputs: inputs)
    }
}

extension View {
    nonisolated public func encoreGesture<T>(_ gesture: T, including mask: GestureMask = .all) -> some View where T: Gesture {
        self.gesture(Quiet(base: gesture), including: mask)
    }
    nonisolated public func encoreHighPriorityGesture<T>(_ gesture: T, including mask: GestureMask = .all) -> some View where T: Gesture {
        highPriorityGesture(Quiet(base: gesture), including: mask)
    }
}
