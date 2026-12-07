import Foundation
import LogseqModel
import Security

enum CognitoAuthProviderError: Error, LocalizedError {
    case invalidConfiguration
    case invalidResponse
    case missingIDToken
    case missingRefreshToken
    case secureStorage(Int32)
    case service(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration: "Cognito authentication is not configured."
        case .invalidResponse: "The authentication service returned an invalid response."
        case .missingIDToken: "Cognito did not return an ID token."
        case .missingRefreshToken: "Cognito did not return a refresh token."
        case .secureStorage: "Could not access the saved authentication session."
        case .service(let code): "Authentication request failed: \(code)"
        }
    }
}

struct CognitoTokenStore: Sendable {
    // Keychain calls perform synchronous IPC. Serialize the complete storage operations off the main thread.
    private static let keychainQueue = DispatchQueue(label: "com.logseq.cognito.keychain", qos: .userInitiated)
    private let service: String
    private let updateItem: @Sendable (CFDictionary, CFDictionary) -> OSStatus

    init(
        service: String = "com.logseq.logseq.cognito.tokens",
        updateItem: @escaping @Sendable (CFDictionary, CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) }
    ) {
        self.service = service
        self.updateItem = updateItem
    }

    private let account = "current-session"

    func load() async throws -> CognitoStoredTokens? {
        try await withKeychain { try read() }
    }

    func save(_ tokens: CognitoStoredTokens) async throws {
        try await withKeychain { try write(tokens) }
    }

    // Refresh suspends for a network request. Only change the session it started with.
    func replace(_ expected: CognitoStoredTokens, with tokens: CognitoStoredTokens?) async throws -> CognitoStoredTokens? {
        try await withKeychain {
            let current = try read()
            guard current == expected else { return current }
            if let tokens { try write(tokens) }
            else { try delete() }
            return tokens
        }
    }

    func remove() async throws -> CognitoStoredTokens? {
        try await withKeychain {
            let tokens = try read()
            try delete()
            return tokens
        }
    }

    private func withKeychain<Value: Sendable>(_ action: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            Self.keychainQueue.async {
                continuation.resume(with: Result(catching: action))
            }
        }
    }

    private func read() throws -> CognitoStoredTokens? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw CognitoAuthProviderError.secureStorage(status)
        }
        return try JSONDecoder().decode(CognitoStoredTokens.self, from: data)
    }

    private func write(_ tokens: CognitoStoredTokens) throws {
        let data = try JSONEncoder().encode(tokens)
        var query = baseQuery
        let status = updateItem(
            query as CFDictionary,
            [kSecValueData: data] as CFDictionary
        )
        if status == errSecItemNotFound {
            query[kSecValueData] = data
            query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw CognitoAuthProviderError.secureStorage(addStatus)
            }
        } else if status != errSecSuccess {
            throw CognitoAuthProviderError.secureStorage(status)
        }
    }

    private func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CognitoAuthProviderError.secureStorage(status)
        }
    }

    private var baseQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecUseDataProtectionKeychain: true,
        ]
    }
}

@MainActor final class CognitoAuthProvider: LogseqCognitoProviding {
    private let clientID: String
    private let tokenStore: CognitoTokenStore
    private let urlSession: URLSession
    private let endpoint: URL
    private var pendingRefreshes: [CognitoStoredTokens: Task<CognitoStoredTokens?, Error>] = [:]

    init(region: String, userPoolId: String, appClientId: String,
         tokenStore: CognitoTokenStore = CognitoTokenStore(), urlSession: URLSession = .shared,
         endpoint: URL? = nil) {
        self.clientID = appClientId
        self.tokenStore = tokenStore
        self.urlSession = urlSession
        self.endpoint = endpoint ?? URL(string: "https://cognito-idp.\(region).amazonaws.com/")!
    }

    func apiToken() async throws -> String? { try await sessionTokens()?.idToken }

    private func sessionTokens(refresh: Bool = false, needsAccess: Bool = false) async throws -> CognitoStoredTokens? {
        guard let tokens = try await tokenStore.load() else { return nil }
        guard !tokens.refreshToken.isEmpty else { return try await tokenStore.replace(tokens, with: nil) }
        guard refresh || tokens.requiresRefresh(at: Date()) || (needsAccess && tokens.accessToken == nil) else { return tokens }
        return try await refreshSession(tokens)
    }

    private func refreshSession(_ tokens: CognitoStoredTokens) async throws -> CognitoStoredTokens? {
        try Task.checkCancellation()
        let task: Task<CognitoStoredTokens?, Error>
        if let pending = pendingRefreshes[tokens] {
            task = pending
        } else {
            task = Task {
                defer { pendingRefreshes.removeValue(forKey: tokens) }
                // A suspended Keychain read can deliver a snapshot after an earlier refresh has committed.
                let current = try await tokenStore.load()
                guard current == tokens else { return current }
                return try await refreshTokens(tokens)
            }
            pendingRefreshes[tokens] = task
        }

        let result = try await task.value
        try Task.checkCancellation()
        return result
    }

    private func refreshTokens(_ tokens: CognitoStoredTokens) async throws -> CognitoStoredTokens? {
        do {
            let response = try await post("GetTokensFromRefreshToken", ["RefreshToken": tokens.refreshToken])
            try checkServiceError(response)
            let refreshed = try storedTokens(response, previousRefreshToken: tokens.refreshToken)
            return try await tokenStore.replace(tokens, with: refreshed)
        } catch CognitoAuthProviderError.service(let code)
            where code == "NotAuthorizedException" || code == "RefreshTokenReuseException" {
            return try await tokenStore.replace(tokens, with: nil)
        }
    }

    func readProfile() async throws -> LogseqAccountProfile {
        do { return try await fetchProfile() }
        catch {
            guard !Task.isCancelled else { throw error }
            guard let token = try? await tokenStore.load()?.idToken, !Task.isCancelled,
                  let payload = token.split(separator: ".").dropFirst().first else { throw error }
            let encoded = payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            let padded = encoded + String(repeating: "=", count: (4 - encoded.count % 4) % 4)
            guard let data = Data(base64Encoded: padded),
                  let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw error }
            return LogseqAccountProfile(fullName: claims["name"] as? String ?? "",
                                       photo: (claims["picture"] as? String).flatMap(URL.init(string:)))
        }
    }

    private func fetchProfile() async throws -> LogseqAccountProfile {
        guard let access = try await sessionTokens(needsAccess: true)?.accessToken else { throw LogseqAuthenticationError.notSignedIn }
        let response = try await post("GetUser", ["AccessToken": access])
        try checkServiceError(response)
        let attributes = response["UserAttributes"] as? [[String: String]] ?? []
        func attribute(_ name: String) -> String? { attributes.first { $0["Name"] == name }?["Value"] }
        return LogseqAccountProfile(fullName: attribute("name") ?? "", photo: attribute("picture").flatMap(URL.init(string:)))
    }

    func updateProfile(fullName: String, photo: Data?) async throws -> String? {
        guard let tokens = try await sessionTokens(needsAccess: true), let id = tokens.idToken,
              let access = tokens.accessToken else { throw LogseqAuthenticationError.notSignedIn }
        var attributes = [["Name": "name", "Value": fullName]]
        if let photo {
            let url = try await uploadProfilePhoto(photo, idToken: id)
            attributes.append(["Name": "picture", "Value": url.absoluteString])
        }
        let response = try await post("UpdateUserAttributes", ["AccessToken": access, "UserAttributes": attributes])
        try checkServiceError(response)
        return try await sessionTokens(refresh: true)?.idToken
    }

    private func uploadProfilePhoto(_ photo: Data, idToken: String) async throws -> URL {
        guard !photo.isEmpty, photo.count <= 128 * 1024 else { throw CognitoAuthProviderError.invalidResponse }
        let endpoint = URL(string: "https://api.logseq.com/logseq/get_presigned_user_avatar_put_url")!
        var authorize = URLRequest(url: endpoint)
        authorize.httpMethod = "POST"
        authorize.setValue("Bearer " + idToken, forHTTPHeaderField: "Authorization")
        let (body, response) = try await urlSession.data(for: authorize)
        let payload = try JSONSerialization.jsonObject(with: body) as? [String: String]
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let signed = payload?["presigned-url"].flatMap(URL.init(string:)),
              signed.scheme == "https", signed.host.map(LGProfileAvatarCache.isProfileBucketHost) == true,
              var publicURL = URLComponents(url: signed, resolvingAgainstBaseURL: false) else { throw CognitoAuthProviderError.invalidResponse }
        var upload = URLRequest(url: signed)
        upload.httpMethod = "PUT"
        upload.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        upload.setValue("public, max-age=0", forHTTPHeaderField: "Cache-Control")
        let (_, stored) = try await urlSession.upload(for: upload, from: photo)
        guard (stored as? HTTPURLResponse)?.statusCode == 200 else { throw CognitoAuthProviderError.invalidResponse }
        publicURL.query = nil
        guard let url = publicURL.url else { throw CognitoAuthProviderError.invalidResponse }
        LGProfileAvatarCache.store(photo, for: url)
        return url
    }

    // OCaml owns form state and the Cognito challenge protocol. The adapter only
    // sends requests and commits complete sessions to Keychain before publishing success.
    func authenticate(_ encoded: String) async throws -> String {
        guard let request = try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Any],
              let operation = request["operation"] as? String,
              let body = request["body"] as? [String: Any],
              Self.interactiveOperations.contains(operation)
        else { throw CognitoAuthProviderError.invalidResponse }
        let response = try await post(operation, body)
        if response["AuthenticationResult"] != nil {
            guard operation == "InitiateAuth" || operation == "RespondToAuthChallenge" else {
                throw CognitoAuthProviderError.invalidResponse
            }
            let tokens = try storedTokens(response, previousRefreshToken: nil)
            try await tokenStore.save(tokens)
            return "{\"signedIn\":true}"
        }
        // Never forward raw service messages or tokens into the UI model/logs.
        let allowed = Set(["__type", "ChallengeName", "ChallengeParameters", "Session",
                           "UserConfirmed", "CodeDeliveryDetails", "SecretCode", "Status"])
        let sanitized = response.filter { allowed.contains($0.key) }
        return String(decoding: try JSONSerialization.data(withJSONObject: sanitized), as: UTF8.self)
    }

    func signOut() async throws {
        let refreshToken = try await tokenStore.remove()?.refreshToken
        guard let refreshToken, !refreshToken.isEmpty else { return }
        _ = try? await post("RevokeToken", ["Token": refreshToken])
    }

    private static let interactiveOperations: Set<String> = [
        "InitiateAuth", "RespondToAuthChallenge", "SignUp", "ConfirmSignUp",
        "ResendConfirmationCode", "ForgotPassword", "ConfirmForgotPassword",
        "AssociateSoftwareToken", "VerifySoftwareToken",
    ]

    private func post(_ operation: String, _ body: [String: Any]) async throws -> [String: Any] {
        guard !clientID.isEmpty else { throw CognitoAuthProviderError.invalidConfiguration }
        var body = body
        if !["AssociateSoftwareToken", "VerifySoftwareToken", "GetUser", "UpdateUserAttributes"].contains(operation) {
            body["ClientId"] = clientID
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-amz-json-1.1", forHTTPHeaderField: "Content-Type")
        request.setValue("AWSCognitoIdentityProviderService." + operation, forHTTPHeaderField: "X-Amz-Target")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CognitoAuthProviderError.invalidResponse
        }
        if !(200..<300).contains(http.statusCode), json["__type"] == nil {
            throw CognitoAuthProviderError.service("HTTP \(http.statusCode)")
        }
        return json
    }

    private func checkServiceError(_ response: [String: Any]) throws {
        if let value = response["__type"] as? String {
            throw CognitoAuthProviderError.service(String(value.split(separator: "#").last ?? "Unknown"))
        }
    }

    private func storedTokens(_ response: [String: Any], previousRefreshToken: String?) throws -> CognitoStoredTokens {
        guard let result = response["AuthenticationResult"] as? [String: Any],
              let idToken = result["IdToken"] as? String, !idToken.isEmpty else {
            throw CognitoAuthProviderError.missingIDToken
        }
        let refreshToken = result["RefreshToken"] as? String ?? previousRefreshToken ?? ""
        guard !refreshToken.isEmpty else { throw CognitoAuthProviderError.missingRefreshToken }
        guard let expiresIn = result["ExpiresIn"] as? Double, expiresIn > 0 else {
            throw CognitoAuthProviderError.invalidResponse
        }
        return CognitoStoredTokens(idToken: idToken, accessToken: result["AccessToken"] as? String, refreshToken: refreshToken,
                                  expiresAt: Date().addingTimeInterval(expiresIn))
    }
}
