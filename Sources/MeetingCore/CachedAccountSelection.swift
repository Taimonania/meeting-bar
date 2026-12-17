import Foundation

/// Account metadata only. Tokens remain in the identity provider's secure cache.
public struct CachedAccountSelection: Codable, Hashable, Sendable {
    public let accountID: String
    public let tenantID: UUID

    public init(accountID: String, tenantID: UUID) {
        self.accountID = accountID
        self.tenantID = tenantID
    }

    public static func recover(_ candidates: [Self], disabled: Bool) -> Self? {
        guard !disabled else { return nil }
        let unique = Set(candidates)
        return unique.count == 1 ? unique.first : nil
    }
}
