import Foundation

// MARK: - Decoding with a configuration

/// iOS 16 can give a configuration to values inside of others only. A decoder that is asked for this value passes it on from the thread.
private struct Configured<Value: DecodableWithConfiguration>: Decodable {
    static var key: String { "dev.encore.configuration" }
    let value: Value
    init(from decoder: any Decoder) throws {
        value = try Value(from: decoder, configuration: Thread.current.threadDictionary[Self.key] as! Value.DecodingConfiguration)
    }
}
extension JSONDecoder {
    public func decode<T: DecodableWithConfiguration>(_ type: T.Type, from data: Data, configuration: T.DecodingConfiguration) throws -> T {
        let values = Thread.current.threadDictionary, key = Configured<T>.key, outer = values[key]
        values[key] = configuration
        defer { values[key] = outer }
        return try decode(Configured<T>.self, from: data).value
    }
}

// MARK: - Text with attributes

extension AttributedString.UnicodeScalarView {
    public func _index(_ i: AttributedString.Index, offsetBy distance: Int, limitedBy limit: AttributedString.Index) -> AttributedString.Index? {
        var i = i
        for _ in 0..<abs(distance) {
            if i == limit { return nil }
            i = distance > 0 ? index(after: i) : index(before: i)
        }
        return i
    }
    public func _distance(from start: AttributedString.Index, to end: AttributedString.Index) -> Int {
        var i = start, distance = 0
        while i < end { i = index(after: i); distance += 1 }
        while i > end { i = index(before: i); distance -= 1 }
        return distance
    }
}

// MARK: - Formats

extension Date.FormatStyle {
    @dynamicMemberLookup public struct EncoreAttributed: FormatStyle, Sendable {
        var style: Date.FormatStyle
        public subscript<T>(dynamicMember key: KeyPath<Date.FormatStyle, T>) -> T { style[keyPath: key] }
        public subscript<T>(dynamicMember key: WritableKeyPath<Date.FormatStyle, T>) -> T { get { style[keyPath: key] } set { style[keyPath: key] = newValue } }
        public func format(_ value: Date) -> AttributedString { style.attributed.format(value) }
        public func locale(_ locale: Locale) -> EncoreAttributed { EncoreAttributed(style: style.locale(locale)) }
    }
    public var attributedStyle: EncoreAttributed { EncoreAttributed(style: self) }
}
extension Date.VerbatimFormatStyle {
    @dynamicMemberLookup public struct EncoreAttributed: FormatStyle, Sendable {
        var style: Date.VerbatimFormatStyle
        public subscript<T>(dynamicMember key: KeyPath<Date.VerbatimFormatStyle, T>) -> T { style[keyPath: key] }
        public subscript<T>(dynamicMember key: WritableKeyPath<Date.VerbatimFormatStyle, T>) -> T { get { style[keyPath: key] } set { style[keyPath: key] = newValue } }
        public func format(_ value: Date) -> AttributedString { style.attributed.format(value) }
        public func locale(_ locale: Locale) -> EncoreAttributed { EncoreAttributed(style: style.locale(locale)) }
    }
    public var attributedStyle: EncoreAttributed { EncoreAttributed(style: self) }
}
extension FloatingPointFormatStyle.Currency {
    /// iOS 16 writes amounts in full.
    public func notation(_ notation: NumberFormatStyleConfiguration.Notation) -> FloatingPointFormatStyle<Value>.Currency { self }
}
extension IntegerFormatStyle.Currency {
    public func notation(_ notation: NumberFormatStyleConfiguration.Notation) -> IntegerFormatStyle<Value>.Currency { self }
}
