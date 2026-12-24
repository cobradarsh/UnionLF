import PassKit

extension PKPaymentRequest {
    public enum EncoreApplePayLaterAvailability: Hashable, Sendable {
        public enum Reason: Hashable, Sendable { case itemIneligible, recurringTransaction }
        case available, unavailable(Reason)
    }
    /// Whether what is bought may be paid later (iOS 17). iOS 16 does not offer that.
    public var applePayLaterAvailability: EncoreApplePayLaterAvailability { get { .available } set {} }
}
