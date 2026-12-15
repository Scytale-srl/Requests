//
//  ARAuthenticatorRateLimitTests.swift
//  RequestsTests
//

import XCTest
@testable import Requests

/// Answers every token request with `statusCode` and records the grant type
/// of each call, so the tests can count how often the token endpoint is hit.
private final class TokenEndpointStubProtocol: URLProtocol {

    static var statusCode = 200
    static var grantTypes: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.grantTypes.append(Self.grantType(of: request))

        let response = HTTPURLResponse(url: request.url!,
                                       statusCode: Self.statusCode,
                                       httpVersion: "HTTP/1.1",
                                       headerFields: ["Retry-After": "30"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"errorCode":1}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func grantType(of request: URLRequest) -> String {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1_024)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            body = data
        }
        let text = body.map { String(decoding: $0, as: UTF8.self) } ?? ""
        return text.contains("refresh_token") ? "refresh_token" : "new_token"
    }
}

@available(iOS 13.0, *)
final class ARAuthenticatorRateLimitTests: XCTestCase {

    private let credentials = ClientCredentials(clientID: "id", clientSecret: "secret", scope: ["read"])

    override func setUp() {
        super.setUp()
        TokenEndpointStubProtocol.statusCode = 200
        TokenEndpointStubProtocol.grantTypes = []

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TokenEndpointStubProtocol.self]
        AuthenticationEndpoint.inject(session: URLSession(configuration: configuration))
    }

    override func tearDown() {
        AuthenticationEndpoint.inject(session: nil)
        super.tearDown()
    }

    /// Builds an authenticator holding an expired token that has a refresh
    /// token, so `validToken()` starts with a refresh.
    private func authenticatorWithExpiredToken() async -> ARAuthenticator {
        let store = ARTokenManager(keychain: InMemoryTokenStore(), prefix: credentials.clientID)
        let expired = OAuth2Token(access_token: "old", refresh_token: "refresh", expires_in: 0, token_type: "Bearer")
        XCTAssertTrue(store.saveToken(token: expired))

        let endpoint = AuthenticationEndpoint(baseEndpoint: URL(string: "https://example.com")!, path: "/oauth/token")
        let authenticator = ARAuthenticator(tokenStore: store, baseEndpoint: endpoint)
        await authenticator.configure(with: credentials)
        return authenticator
    }

    func test_refreshRateLimited_propagatesTheErrorWithoutRequestingANewToken() async {
        TokenEndpointStubProtocol.statusCode = 429
        let authenticator = await authenticatorWithExpiredToken()

        do {
            _ = try await authenticator.validToken()
            XCTFail("Expected the 429 to be thrown")
        } catch let error as ResourceError {
            XCTAssertEqual(error.statusCode, 429)
        } catch {
            XCTFail("Expected a ResourceError, got \(error)")
        }

        XCTAssertEqual(TokenEndpointStubProtocol.grantTypes, ["refresh_token"],
                       "A rate-limited refresh must not be followed by a new-token request")
    }

    func test_refreshFailingForOtherReasons_stillFallsBackToANewToken() async {
        TokenEndpointStubProtocol.statusCode = 401
        let authenticator = await authenticatorWithExpiredToken()

        _ = try? await authenticator.validToken()

        XCTAssertEqual(TokenEndpointStubProtocol.grantTypes, ["refresh_token", "new_token"])
    }
}

private final class InMemoryTokenStore: TokenStore {
    private var storage: [String: Data] = [:]

    func object<T>(_ type: T.Type, with key: String, usingDecoder decoder: JSONDecoder) -> T? where T: Decodable, T: Encodable {
        guard let data = storage[key] else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    func set<T>(object: T?, forKey key: String, usingEncoder encoder: JSONEncoder) -> Bool where T: Decodable, T: Encodable {
        if let object {
            guard let data = try? encoder.encode(object) else { return false }
            storage[key] = data
        } else {
            storage.removeValue(forKey: key)
        }
        return true
    }

    @discardableResult
    func delete(_ key: String) -> Bool {
        storage.removeValue(forKey: key)
        return true
    }
}
