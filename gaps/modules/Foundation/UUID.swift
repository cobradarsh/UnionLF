import FoundationStub

extension FoundationStub.UUID: Comparable {
    public static func < (first: Self, second: Self) -> Bool {
        withUnsafeBytes(of: first) { first in withUnsafeBytes(of: second) { second in first.lexicographicallyPrecedes(second) } }
    }
}
