import Foundation
import os
import Security
@testable import Logseq

private final class RefreshResponse: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "cognito-refresh-test.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard request.value(forHTTPHeaderField: "X-Amz-Target") ==
                "AWSCognitoIdentityProviderService.GetTokensFromRefreshToken",
              let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body = #"{"AuthenticationResult":{"IdToken":"fixture-renewed","RefreshToken":"fixture-rotated","ExpiresIn":3600}}"#
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct CognitoKeychainRefresh {
    enum Failure: Error { case mainThreadStalled, refreshedTokensNotPersisted, staleRefreshChangedSession }

    @MainActor static func main() async throws {
        let service = "com.logseq.test.keychain-refresh." + UUID().uuidString
        let seed = CognitoTokenStore(service: service)
        let expired = CognitoStoredTokens(idToken: "fixture-expired", refreshToken: "fixture-refresh",
                                          expiresAt: .distantPast)
        try await seed.save(expired)
        let mainQueueRan = OSAllocatedUnfairLock(initialState: false)
        let store = CognitoTokenStore(service: service) { query, attributes in
            let ping = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { ping.signal() }
            let wasResponsive = ping.wait(timeout: .now() + 2) == .success
            mainQueueRan.withLock { $0 = wasResponsive }
            return SecItemUpdate(query, attributes)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefreshResponse.self]
        let urlSession = URLSession(configuration: configuration)
        defer { urlSession.invalidateAndCancel() }
        let provider = CognitoAuthProvider(
            region: "test", userPoolId: "test", appClientId: "test",
            tokenStore: store, urlSession: urlSession,
            endpoint: URL(string: "https://cognito-refresh-test.invalid/")!
        )

        let token = try await provider.apiToken()
        guard mainQueueRan.withLock({ $0 }) else { throw Failure.mainThreadStalled }
        guard token == "fixture-renewed", let saved = try await seed.load(),
              saved.refreshToken == "fixture-rotated" else {
            throw Failure.refreshedTokensNotPersisted
        }
        guard try await seed.replace(expired, with: nil) == saved,
              try await seed.remove() == saved,
              try await seed.replace(saved, with: expired) == nil,
              try await seed.load() == nil else {
            throw Failure.staleRefreshChangedSession
        }
        print("Cognito refresh persisted tokens while the main queue remained responsive")
    }
}
