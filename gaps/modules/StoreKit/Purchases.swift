// What iOS 17 and 18 added to purchases. The App Store tells iOS 16 the same things about a purchase, except for offers to win back customers.
import Foundation
import StoreKit
import UIKit

// iOS 16.4 has it, but only for StoreKit itself.
@_silgen_name("$s8StoreKit7ProductV18SubscriptionPeriodV4unit5valueA2E4UnitO_SitcfC")
private func period(_ unit: __owned Product.SubscriptionPeriod.Unit, _ value: Int) -> Product.SubscriptionPeriod

extension Product.SubscriptionPeriod {
    public static var weekly: Product.SubscriptionPeriod { period(.week, 1) }
    public static var monthly: Product.SubscriptionPeriod { period(.month, 1) }
    public static var yearly: Product.SubscriptionPeriod { period(.year, 1) }
    public static var everyThreeDays: Product.SubscriptionPeriod { period(.day, 3) }
    public static var everyTwoWeeks: Product.SubscriptionPeriod { period(.week, 2) }
    public static var everyTwoMonths: Product.SubscriptionPeriod { period(.month, 2) }
    public static var everyThreeMonths: Product.SubscriptionPeriod { period(.month, 3) }
    public static var everySixMonths: Product.SubscriptionPeriod { period(.month, 6) }
}

extension Product {
    /// iOS 16 finds the screen for the question itself.
    @MainActor public func purchase(confirmIn scene: some UIScene, options: Set<Product.PurchaseOption> = []) async throws -> Product.PurchaseResult {
        try await purchase(options: options)
    }
}

// Offers for customers who left. No product has one on iOS 16.
extension Product.SubscriptionOffer.OfferType { public static var winBack: Product.SubscriptionOffer.OfferType { .init(rawValue: "winBack") } }
extension Product.PurchaseOption {
    /// Changes nothing: one is what is bought anyway.
    public static func winBackOffer(_ offer: Product.SubscriptionOffer) -> Product.PurchaseOption { .quantity(1) }
}
extension PurchaseIntent { public var offer: Product.SubscriptionOffer? { nil } }
extension Message.Reason { public static var winBackOffer: Message.Reason { .init(rawValue: 3) } }

extension Product.SubscriptionInfo.Status {
    /// Asks about each group of subscriptions that something was bought from.
    public static var all: AsyncStream<(groupID: String, statuses: [Product.SubscriptionInfo.Status])> {
        AsyncStream { stream in
            let search = Task {
                var seen = Set<String>()
                for await purchase in Transaction.all {
                    guard let group = purchase.unsafePayloadValue.subscriptionGroupID, seen.insert(group).inserted,
                          let statuses = try? await Product.SubscriptionInfo.status(for: group) else { continue }
                    stream.yield((groupID: group, statuses: statuses))
                }
                stream.finish()
            }
            stream.onTermination = { _ in search.cancel() }
        }
    }
}

@_silgen_name("uloc_getISO3Country") private func threeLetters(_ locale: UnsafePointer<CChar>) -> UnsafePointer<CChar>

extension Storefront {
    /// The storefront has the country's three letters, a Locale wants its two.
    public var currency: Locale.Currency? {
        let country = Locale.Region.isoRegions.first { String(cString: threeLetters("und_" + $0.identifier)) == countryCode }
        return country.flatMap { Locale(identifier: "und_" + $0.identifier).currency }
    }
}
extension Transaction {
    public var storefront: Storefront {
        let said = (try? JSONSerialization.jsonObject(with: jsonRepresentation)) as? [String: Any]
        // All that a Storefront is in iOS 16.
        return unsafeBitCast((said?["storefront"] as? String ?? "", said?["storefrontId"] as? String ?? ""), to: Storefront.self)
    }
}
