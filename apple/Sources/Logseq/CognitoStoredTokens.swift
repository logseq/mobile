import Foundation

struct CognitoStoredTokens: Codable, Equatable, Sendable {
    let idToken: String?
    var accessToken: String? = nil
    let refreshToken: String
    let expiresAt: Date

    func requiresRefresh(at date: Date) -> Bool {
        idToken?.isEmpty != false || expiresAt.timeIntervalSince(date) <= 60
    }
}
