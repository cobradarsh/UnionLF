import SwiftStub

extension SwiftStub.Never: Encodable {
    public func encode(to encoder: any Encoder) throws {}
}
extension SwiftStub.Never: Decodable {
    public init(from decoder: any Decoder) throws {
        throw DecodingError.typeMismatch(Swift.Never.self, .init(codingPath: decoder.codingPath, debugDescription: "Unable to decode an instance of Never."))
    }
}
