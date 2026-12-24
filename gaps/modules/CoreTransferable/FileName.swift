import CoreTransferable

extension TransferRepresentation {
    /// iOS 16 only knows one name for all items, so what is shared gets iOS's own name.
    public func suggestedFileName(_ fileName: @escaping @Sendable (Self.Item) -> String?) -> some TransferRepresentation<Self.Item> { self }
}
