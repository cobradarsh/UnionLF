// TipKit is not on iOS 16. Here no tip is ever shown: an app hears of each that it waits, and what it draws for one is empty.
import Encore_Foundation
import Foundation
import Observation
import SwiftUI
import UIKit

@frozen public enum Tips: @unchecked Sendable {}

// MARK: - A tip

@_typeEraser(AnyTip) public protocol Tip: Identifiable, Sendable {
    var id: String { get }
    var title: Text { get }
    var message: Text? { get }
    var image: Image? { get }
    @Tips.ActionBuilder var actions: [Tips.Action] { get }
    @Tips.RuleBuilder var rules: [Tips.Rule] { get }
    @Tips.OptionsBuilder var options: [any TipOption] { get }
}
extension Tip {
    public var id: String { String(describing: Self.self) }
    public var message: Text? { nil }
    public var image: Image? { nil }
    public var actions: [Tips.Action] { [] }
    public var rules: [Tips.Rule] { [] }
    public var options: [any TipOption] { [] }

    public var status: Tips.Status { .pending }
    public var shouldDisplay: Bool { false }
    public var statusUpdates: AsyncStream<Tips.Status> { AsyncStream { $0.yield(.pending) } }
    public var shouldDisplayUpdates: AsyncMapSequence<AsyncStream<Tips.Status>, Bool> { statusUpdates.map { $0 == .available } }
    public func invalidate(reason: Tips.InvalidationReason) {}
}

public struct AnyTip: Tip {
    let tip: any Tip
    public init(_ tip: some Tip) { self.tip = tip }
    public init(erasing tip: some Tip) { self.tip = tip }
    public var id: String { tip.id }
    public var title: Text { tip.title }
    public var message: Text? { tip.message }
    public var image: Image? { tip.image }
    public var actions: [Tips.Action] { tip.actions }
    public var rules: [Tips.Rule] { tip.rules }
    public var options: [any TipOption] { tip.options }
}

extension Tips {
    public enum Status: Hashable, Sendable {
        case pending
        case available
        case invalidated(Tips.InvalidationReason)
    }
    public enum InvalidationReason: Hashable, Sendable { case actionPerformed, displayCountExceeded, displayDurationExceeded, tipClosed }

    public struct Action: Identifiable, @unchecked Sendable {
        public let id: String
        public let index: Int?
        public let handler: () -> Void
        public let label: @Sendable () -> Text
        init(id: String, index: Int?, handler: @escaping () -> Void, label: @escaping @Sendable () -> Text) { (self.id, self.index, self.handler, self.label) = (id, index, handler, label) }
        public init(id: String? = nil, perform handler: @escaping () -> Void = {}, _ label: @escaping @Sendable () -> Text) {
            self.init(id: id ?? UUID().uuidString, index: nil, handler: handler, label: label)
        }
        public init(id: String? = nil, title: some StringProtocol, perform handler: @escaping () -> Void = {}) {
            let title = String(title)
            self.init(id: id ?? UUID().uuidString, index: nil, handler: handler) { Text(title) }
        }
        @usableFromInline func with(index: Int) -> Tips.Action { Action(id: id, index: index, handler: handler, label: label) }
        @usableFromInline func with(index: Int, viewHandler: ((Tips.Action) -> Void)? = nil) -> Tips.Action { with(index: index) }
    }
    @resultBuilder public struct ActionBuilder: Sendable {
        @inlinable public static func buildExpression(_ element: Tips.Action) -> [Tips.Action] { [element] }
        @inlinable public static func buildExpression(_ component: [Tips.Action]) -> [Tips.Action] { component }
        @inlinable public static func buildPartialBlock(first: [Tips.Action]) -> [Tips.Action] { first }
        @inlinable public static func buildPartialBlock(accumulated: [Tips.Action], next: [Tips.Action]) -> [Tips.Action] { accumulated + next }
        @inlinable public static func buildArray(_ components: [[Tips.Action]]) -> [Tips.Action] { components.flatMap { $0 } }
        @inlinable public static func buildEither(first component: [Tips.Action]) -> [Tips.Action] { component }
        @inlinable public static func buildEither(second component: [Tips.Action]) -> [Tips.Action] { component }
        @inlinable public static func buildLimitedAvailability(_ component: [Tips.Action]) -> [Tips.Action] { component }
        @inlinable public static func buildOptional(_ component: [Tips.Action]?) -> [Tips.Action] { component ?? [] }
        @inlinable public static func buildFinalResult(_ component: [Tips.Action]) -> [Tips.Action] { component.enumerated().map { $1.with(index: $0) } }
    }
}

// MARK: - What decides about a tip

extension Tips {
    public struct EmptyDonation: Codable, Sendable {}
    public struct DonationTimeRange: Hashable, Codable, Sendable {
        let seconds: Int
        public static var minute: DonationTimeRange { minutes(1) }
        public static var hour: DonationTimeRange { hours(1) }
        public static var day: DonationTimeRange { days(1) }
        public static var week: DonationTimeRange { weeks(1) }
        public static func minutes(_ value: Int) -> DonationTimeRange { .init(seconds: value * 60) }
        public static func hours(_ value: Int) -> DonationTimeRange { .init(seconds: value * 3600) }
        public static func days(_ value: Int) -> DonationTimeRange { .init(seconds: value * 86400) }
        public static func weeks(_ value: Int) -> DonationTimeRange { .init(seconds: value * 604800) }
    }
    public struct Event<DonationInfo: Codable & Sendable>: Identifiable, Sendable {
        @dynamicMemberLookup public struct Donation: Codable, Sendable {
            public let date: Date
            let info: DonationInfo
            public subscript<Value>(dynamicMember keyPath: KeyPath<DonationInfo, Value>) -> Value { info[keyPath: keyPath] }
        }
        public let id: String
        public var donations: [Donation] { [] }
        public init(id: String) { self.id = id }
        public init(id: String) where DonationInfo == Tips.EmptyDonation { self.id = id }
        public func donate() async where DonationInfo == Tips.EmptyDonation {}
        public func donate(_ donation: DonationInfo) async {}
        public func sendDonation(_ completion: (@Sendable () -> Void)? = nil) where DonationInfo == Tips.EmptyDonation { completion?() }
        public func sendDonation(_ donation: DonationInfo, _ completion: (@Sendable () -> Void)? = nil) { completion?() }
    }

    public struct ParameterOption: Sendable {
        let kind: Int
        public static var transient: ParameterOption { ParameterOption(kind: 0) }
    }
    /// It is kept as long as the app runs.
    public struct Parameter<Value: Codable & Sendable>: Identifiable, Sendable {
        public let id: String
        public var wrappedValue: Value
        public init<T>(_ keyPath: KeyPath<T, Value>, _ initialValue: Value, _ options: Tips.ParameterOption...) { (id, wrappedValue) = (String(describing: keyPath), initialValue) }
        public init(_ enclosingInstance: (some Any).Type, _ name: String, _ initialValue: Value, _ options: Tips.ParameterOption...) {
            (id, wrappedValue) = ("\(enclosingInstance).\(name)", initialValue)
        }
    }

    public struct Rule: Sendable {
        let about: String
        public init<Value: Codable & Sendable>(_ parameter: Tips.Parameter<Value>, _ parameterBuilder: (Encore_Foundation.PredicateExpressions.Variable<Value>) -> any Encore_Foundation.StandardPredicateExpression<Bool>) { about = parameter.id }
    }
    @resultBuilder public struct RuleBuilder: Sendable {
        public static func buildBlock() -> [Tips.Rule] { [] }
        public static func buildExpression(_ child: Tips.Rule) -> [Tips.Rule] { [child] }
        @_disfavoredOverload public static func buildExpression(_ child: Tips.Rule?) -> [Tips.Rule] { child.map { [$0] } ?? [] }
        public static func buildExpression(_ child: [Tips.Rule]) -> [Tips.Rule] { child }
        @_disfavoredOverload public static func buildExpression(_ child: [Tips.Rule?]) -> [Tips.Rule] { child.compactMap { $0 } }
        public static func buildEither(first: [Tips.Rule]) -> [Tips.Rule] { first }
        public static func buildEither(second: [Tips.Rule]) -> [Tips.Rule] { second }
        public static func buildOptional(_ component: Tips.Rule?) -> [Tips.Rule] { component.map { [$0] } ?? [] }
        public static func buildOptional(_ component: [Tips.Rule?]) -> [Tips.Rule] { component.compactMap { $0 } }
        public static func buildPartialBlock(first: [Tips.Rule]) -> [Tips.Rule] { first }
        public static func buildPartialBlock(accumulated: [Tips.Rule], next: [Tips.Rule]) -> [Tips.Rule] { accumulated + next }
    }
}

// MARK: - Options

public protocol TipOption: Sendable {}
extension Tips {
    public struct IgnoresDisplayFrequency: TipOption { public init(_ ignoresDisplayFrequency: Bool) {} }
    public struct MaxDisplayCount: TipOption { public init(_ maxDisplayCount: Int) {} }
    public struct MaxDisplayDuration: TipOption { public init(_ maxDisplayDuration: TimeInterval) {} }

    struct Several: TipOption {
        let options: [any TipOption]
        init(_ options: [(any TipOption)?]) { self.options = options.flatMap { ($0 as? Several)?.options ?? $0.map { [$0] } ?? [] } }
    }
    @resultBuilder public struct OptionsBuilder: Sendable {
        public static func buildExpression(_ child: some TipOption) -> some TipOption { child }
        @_disfavoredOverload public static func buildExpression(_ child: (any TipOption)?) -> some TipOption { Several([child]) }
        public static func buildExpression(_ child: [some TipOption]) -> some TipOption { Several(child) }
        @_disfavoredOverload public static func buildExpression(_ child: [(any TipOption)?]) -> some TipOption { Several(child) }
        public static func buildEither(first: some TipOption) -> some TipOption { first }
        public static func buildEither(second: some TipOption) -> some TipOption { second }
        public static func buildOptional(_ component: (any TipOption)?) -> some TipOption { Several([component]) }
        public static func buildOptional(_ component: [(any TipOption)?]) -> some TipOption { Several(component) }
        public static func buildBlock() -> some TipOption { Several([]) }
        public static func buildPartialBlock(first: some TipOption) -> some TipOption { first }
        public static func buildPartialBlock(accumulated: some TipOption, next: some TipOption) -> some TipOption { Several([accumulated, next]) }
        public static func buildFinalResult(_ component: some TipOption) -> [any TipOption] { Several([component]).options }
    }
}

// MARK: - Groups

public final class TipGroup: Sendable, Observable {
    public enum Priority: Hashable, Sendable { case firstAvailable, ordered }
    public init(_ priority: Priority = .firstAvailable, @Tips.GroupBuilder _ builder: () -> [any Tip]) {}
    @MainActor public var currentTip: (any Tip)? { nil }
}
extension Tips {
    @resultBuilder public struct GroupBuilder: Sendable {
        public static func buildBlock() -> [any Tip] { [] }
        public static func buildBlock(_ components: any Tip...) -> [any Tip] { components }
        public static func buildPartialBlock(first: any Tip) -> [any Tip] { [first] }
        public static func buildPartialBlock(first: [any Tip]) -> [any Tip] { first }
        public static func buildPartialBlock(accumulated: [any Tip], next: any Tip) -> [any Tip] { accumulated + [next] }
        public static func buildPartialBlock(accumulated: [any Tip], next: [any Tip]) -> [any Tip] { accumulated + next }
        public static func buildPartialBlock(first: Void) -> [any Tip] { [] }
        public static func buildPartialBlock(first: Never) -> [any Tip] {}
        public static func buildIf(_ element: [any Tip]?) -> [any Tip] { element ?? [] }
        public static func buildEither(first: [any Tip]) -> [any Tip] { first }
        public static func buildEither(second: [any Tip]) -> [any Tip] { second }
        public static func buildArray(_ components: [[any Tip]]) -> [any Tip] { components.flatMap { $0 } }
    }
}

// MARK: - Settings

public struct TipKitError: LocalizedError, Hashable {
    public let description: String
    public var errorDescription: String? { description }
    public static let invalidPredicateValueType = TipKitError(description: "The value of a rule has the wrong type.")
    public static let missingGroupContainerEntitlements = TipKitError(description: "The app may not use this group container.")
    public static let tipsDatastoreAlreadyConfigured = TipKitError(description: "Tips are already configured.")
}
extension Tips {
    public static func configure(_ configuration: [Tips.ConfigurationOption] = []) throws {}
    public static func resetDatastore() throws {}
    public static func showAllTipsForTesting() {}
    public static func showTipsForTesting(_ tips: [any Tip.Type]) {}
    public static func hideAllTipsForTesting() {}
    public static func hideTipsForTesting(_ tips: [any Tip.Type]) {}

    public struct ConfigurationOption: Sendable {
        let kind: Int
        public struct CloudKitContainer: Equatable, Sendable {
            let name: String
            public static var automatic: CloudKitContainer { .init(name: "") }
            public static func named(_ containerName: String) -> CloudKitContainer { .init(name: containerName) }
        }
        public struct DisplayFrequency: Equatable, Sendable {
            let hours: Int
            public static var immediate: DisplayFrequency { .init(hours: 0) }
            public static var hourly: DisplayFrequency { .init(hours: 1) }
            public static var daily: DisplayFrequency { .init(hours: 24) }
            public static var weekly: DisplayFrequency { .init(hours: 168) }
            public static var monthly: DisplayFrequency { .init(hours: 720) }
        }
        public struct DatastoreLocation: Equatable, Sendable {
            let place: String
            public static var applicationDefault: DatastoreLocation { .init(place: "") }
            public static func groupContainer(identifier: String) throws -> DatastoreLocation { .init(place: identifier) }
            public static func url(_ url: URL) -> DatastoreLocation { .init(place: url.path) }
        }
        public static func cloudKitContainer(_ cloudKitContainer: CloudKitContainer?) -> ConfigurationOption { .init(kind: 0) }
        public static func displayFrequency(_ displayFrequency: DisplayFrequency) -> ConfigurationOption { .init(kind: 1) }
        public static func datastoreLocation(_ storeLocation: DatastoreLocation) -> ConfigurationOption { .init(kind: 2) }
    }
}
