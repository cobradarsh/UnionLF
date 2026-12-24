// A long press that comes before a button: Button(…).highPriorityGesture(LongPressGesture().onEnded { … })
//
// A button of iOS 16 gives up as soon as a gesture that comes before it is under way, and a long press is under way from the first touch on.
// So a short tap does nothing there; later versions press the button. Here a long press doesn't say that it is under way, only that it has
// ended or failed: the button goes on until the press was long enough.
//
// iOS 16's own function is needed too, so apps get this one under another name (link_names.BESIDE, kRenamed in patcher/rewrite.cpp).
import SwiftUI

private protocol LongPress {}
extension LongPressGesture: LongPress {}
extension _EndedGesture: LongPress where Content: LongPress {}
extension _ChangedGesture: LongPress where Content: LongPress {}
extension _MapGesture: LongPress where Content: LongPress {}
extension GestureStateGesture: LongPress where Base: LongPress {}

/// SwiftUI's own GesturePhase, which apps don't get to see: the same cases in the same order.
private enum Phase<Value> { case possible(Value?), active(Value), ended(Value), failed }

/// What is in a _MapGesture on iOS 16: a gesture, and what is to be made of each of its phases. gesture.map { … } changes only the values.
private struct Mapped<Content: Gesture> {
    let content: Content
    let change: (Phase<Content.Value>) -> Phase<Content.Value>
}
private func waiting<T: Gesture>(_ gesture: T) -> _MapGesture<T, T.Value>? {
    typealias Whole = _MapGesture<T, T.Value>
    guard gesture is LongPress, MemoryLayout<Mapped<T>>.size == MemoryLayout<Whole>.size else { return nil }
    let mapped = Mapped(content: gesture) { phase in
        if case .active(let value) = phase { return .possible(value) }
        return phase
    }
    return withUnsafeBytes(of: mapped) { $0.baseAddress!.assumingMemoryBound(to: Whole.self).pointee }
}

extension View {
    @ViewBuilder nonisolated public func encoreHighPriorityGesture<T>(_ gesture: T, including mask: GestureMask = .all) -> some View where T: Gesture {
        if let gesture = waiting(gesture) { highPriorityGesture(gesture, including: mask) } else { highPriorityGesture(gesture, including: mask) }
    }
}
