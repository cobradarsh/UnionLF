// The accounts and cards in Wallet (iOS 17.4). iOS 16 shows them to no app, so an app is told that it may not see them.
public enum AuthorizationStatus: Codable, Hashable, Sendable { case notDetermined, denied, authorized }

public class FinanceStore: @unchecked Sendable {
    public enum DataType: Hashable, Sendable { case orders, financialData }
    public static let shared = FinanceStore()
    private init() {}
    public static func isDataAvailable(_ type: DataType) -> Bool { false }
    public func authorizationStatus() async throws -> AuthorizationStatus { .denied }
    public func requestAuthorization() async throws -> AuthorizationStatus { .denied }
}
