// A look-alike of Foundation's UUID: Xcode's says that it can already be compared, and iOS 16's cannot.
public struct UUID: Equatable {
    public static func == (first: UUID, second: UUID) -> Bool { fatalError() }
}
