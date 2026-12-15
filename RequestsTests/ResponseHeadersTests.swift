//
//  ResponseHeadersTests.swift
//  RequestsTests
//

import XCTest
@testable import Requests

/// Answers every request with the status code, headers and body configured in
/// `stub`, and records the `Authorization` header it received.
private final class StubResponseProtocol: URLProtocol {

    struct Stub {
        var statusCode: Int
        var headers: [String: String]
        var body: Data
    }

    static var stub = Stub(statusCode: 200, headers: [:], body: Data())
    static var receivedAuthorization: String?

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.receivedAuthorization = request.value(forHTTPHeaderField: "Authorization")
        let response = HTTPURLResponse(url: request.url!,
                                       statusCode: Self.stub.statusCode,
                                       httpVersion: "HTTP/1.1",
                                       headerFields: Self.stub.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Resources under test

private struct Greeting: Codable, Equatable {
    let message: String
}

private struct GreetingResource: Resource {

    typealias Input = Void
    typealias Output = Greeting
    typealias OutputError = DefaultError

    var httpMethod: HttpMethod { .get }

    func urlRequest(using parameter: Void) throws -> URLRequest {
        URLRequest(url: URL(string: "https://example.com/greeting")!)
    }
}

private final class StubAuthenticator: Authenticator {

    typealias AuthFlow = OAuthFlow

    let token = OAuth2Token(access_token: "abc", refresh_token: nil, expires_in: 3600, token_type: "Bearer")

    func tokenStore() async -> ARTokenManager { fatalError("unused") }
    func tokenStore(completion: @escaping (ARTokenManager) -> Void) { fatalError("unused") }
    func configure(with parameter: OAuthFlow) async {}
    func configure(with flow: OAuthFlow, completion: @escaping () -> Void) { completion() }
    func authenticationFlow() async -> OAuthFlow? { nil }
    func authenticationFlow(_ completion: @escaping (OAuthFlow?) -> Void) { completion(nil) }
    func validToken() async throws -> OAuth2Token { token }
    func validToken(_ completion: @escaping TokenRequest) { completion(.success(token)) }
}

private struct AuthenticatedGreetingResource: Resource, AuthenticatedResource {

    typealias Input = Void
    typealias Output = Greeting
    typealias OutputError = DefaultError

    let authenticator: any Authenticator = StubAuthenticator()
    var authHeader: String? { nil }

    var httpMethod: HttpMethod { .get }

    func urlRequest(using parameter: Void) throws -> URLRequest {
        URLRequest(url: URL(string: "https://example.com/me")!)
    }
}

// MARK: - Tests

final class ResponseHeadersTests: XCTestCase {

    private let apiErrorBody = Data(#"{"errorCode":4290,"rawMessage":"rate limited"}"#.utf8)

    override func setUpWithError() throws {
        StubResponseProtocol.stub = .init(statusCode: 200, headers: [:], body: Data())
        StubResponseProtocol.receivedAuthorization = nil

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubResponseProtocol.self]
        GreetingResource.inject(session: URLSession(configuration: configuration))
    }

    override func tearDownWithError() throws {
        GreetingResource.inject(session: nil)
    }

    // MARK: requestWithResponse — failures

    func test_rateLimited_throwsResponseErrorWithRetryAfterAndApiError() async throws {
        StubResponseProtocol.stub = .init(statusCode: 429,
                                          headers: ["Retry-After": "30", "Content-Type": "application/json"],
                                          body: apiErrorBody)

        do {
            _ = try await GreetingResource().requestWithResponse(using: ())
            XCTFail("Expected a ResourceResponseError")
        } catch let error as ResourceResponseError {
            XCTAssertEqual(error.statusCode, 429)
            XCTAssertEqual(error.retryAfter, .seconds(30))
            XCTAssertEqual(error.response.value(forHeader: "retry-after"), "30")
            XCTAssertEqual(error.response.body, apiErrorBody)
            guard case let .apiError(resultError, statusCode) = error.resourceError else {
                return XCTFail("Expected .apiError, got \(error.resourceError)")
            }
            XCTAssertEqual(statusCode, 429)
            XCTAssertEqual(resultError.errorCode, 4290)
            XCTAssertEqual(error.errorDescription, error.resourceError.errorDescription)
        }
    }

    func test_unparsableErrorBody_wrapsBadResponseAndKeepsTheBody() async throws {
        let body = Data("Service Unavailable".utf8)
        StubResponseProtocol.stub = .init(statusCode: 503,
                                          headers: ["Retry-After": "Wed, 21 Oct 2015 07:28:00 GMT"],
                                          body: body)

        do {
            _ = try await GreetingResource().requestWithResponse(using: ())
            XCTFail("Expected a ResourceResponseError")
        } catch let error as ResourceResponseError {
            guard case let .badResponse(responseCode, _) = error.resourceError else {
                return XCTFail("Expected .badResponse, got \(error.resourceError)")
            }
            XCTAssertEqual(responseCode, 503)
            XCTAssertEqual(error.response.body, body)
            XCTAssertEqual(error.retryAfter, .date(Date(timeIntervalSince1970: 1_445_412_480)))
        }
    }

    func test_missingRetryAfter_isNil() async throws {
        StubResponseProtocol.stub = .init(statusCode: 429, headers: [:], body: apiErrorBody)

        do {
            _ = try await GreetingResource().requestWithResponse(using: ())
            XCTFail("Expected a ResourceResponseError")
        } catch let error as ResourceResponseError {
            XCTAssertNil(error.retryAfter)
        }
    }

    // MARK: requestWithResponse — success

    func test_success_returnsOutputAndHeaders() async throws {
        StubResponseProtocol.stub = .init(statusCode: 200,
                                          headers: ["X-Request-Id": "req-1", "Content-Type": "application/json"],
                                          body: Data(#"{"message":"hi"}"#.utf8))

        let result = try await GreetingResource().requestWithResponse(using: ())

        XCTAssertEqual(result.output, Greeting(message: "hi"))
        XCTAssertEqual(result.response.statusCode, 200)
        XCTAssertEqual(result.response.value(forHeader: "x-request-id"), "req-1")
        XCTAssertEqual(result.response.url?.absoluteString, "https://example.com/greeting")
    }

    func test_authenticatedResource_usesTheBearerAndReturnsTheResponse() async throws {
        StubResponseProtocol.stub = .init(statusCode: 429,
                                          headers: ["Retry-After": "5"],
                                          body: apiErrorBody)

        do {
            _ = try await AuthenticatedGreetingResource().requestWithResponse(using: ())
            XCTFail("Expected a ResourceResponseError")
        } catch let error as ResourceResponseError {
            XCTAssertEqual(error.retryAfter, .seconds(5))
        }
        XCTAssertEqual(StubResponseProtocol.receivedAuthorization, "Bearer abc")
    }

    // MARK: Source compatibility of the existing API

    func test_request_stillThrowsPlainResourceError() async throws {
        StubResponseProtocol.stub = .init(statusCode: 429,
                                          headers: ["Retry-After": "30"],
                                          body: apiErrorBody)

        do {
            _ = try await GreetingResource().request(using: ())
            XCTFail("Expected a ResourceError")
        } catch let error as ResourceError {
            guard case let .apiError(_, statusCode) = error else {
                return XCTFail("Expected .apiError, got \(error)")
            }
            XCTAssertEqual(statusCode, 429)
            XCTAssertEqual(error.statusCode, 429)
        }
    }

    func test_authenticatedRequest_stillThrowsPlainResourceError() async throws {
        StubResponseProtocol.stub = .init(statusCode: 500, headers: [:], body: Data("oops".utf8))

        do {
            _ = try await AuthenticatedGreetingResource().request(using: ())
            XCTFail("Expected a ResourceError")
        } catch let error as ResourceError {
            guard case .badResponse(500, _) = error else {
                return XCTFail("Expected .badResponse(500), got \(error)")
            }
        }
    }

    func test_completionRequest_stillFailsWithResourceError() {
        StubResponseProtocol.stub = .init(statusCode: 429, headers: [:], body: apiErrorBody)
        let done = expectation(description: "completion")

        GreetingResource().request(using: ()) { result in
            if case let .failure(error) = result {
                XCTAssertEqual(error.statusCode, 429)
            } else {
                XCTFail("Expected a failure")
            }
            done.fulfill()
        }

        wait(for: [done], timeout: 5)
    }

    func test_resourceErrorStatusCode() {
        XCTAssertEqual(ResourceError.badResponse(responseCode: 404, message: nil).statusCode, 404)
        XCTAssertEqual(ResourceError.apiError(resultError: DefaultError.empty, statusCode: 409).statusCode, 409)
        XCTAssertNil(ResourceError.notHttpResponse.statusCode)
        XCTAssertNil(ResourceError.unexpectedError(message: "x").statusCode)
    }
}

// MARK: - Header and Retry-After parsing

final class HTTPResponseInfoTests: XCTestCase {

    private let referenceDate = Date(timeIntervalSince1970: 1_445_412_480) // Wed, 21 Oct 2015 07:28:00 GMT

    func test_headerLookup_isCaseInsensitive() {
        let info = HTTPResponseInfo(statusCode: 429, headers: ["Retry-After": "10"])
        XCTAssertEqual(info.value(forHeader: "Retry-After"), "10")
        XCTAssertEqual(info.value(forHeader: "RETRY-AFTER"), "10")
        XCTAssertNil(info.value(forHeader: "X-Missing"))
    }

    func test_retryAfter_deltaSeconds() {
        XCTAssertEqual(RetryAfter(headerValue: "120"), .seconds(120))
        XCTAssertEqual(RetryAfter(headerValue: " 0 "), .seconds(0))
    }

    func test_retryAfter_httpDateFormats() {
        XCTAssertEqual(RetryAfter(headerValue: "Wed, 21 Oct 2015 07:28:00 GMT"), .date(referenceDate))
        XCTAssertEqual(RetryAfter(headerValue: "Wednesday, 21-Oct-15 07:28:00 GMT"), .date(referenceDate))
        XCTAssertEqual(RetryAfter(headerValue: "Wed Oct 21 07:28:00 2015"), .date(referenceDate))
    }

    func test_retryAfter_rejectsMalformedValues() {
        XCTAssertNil(RetryAfter(headerValue: ""))
        XCTAssertNil(RetryAfter(headerValue: "-5"))
        XCTAssertNil(RetryAfter(headerValue: "1.5"))
        XCTAssertNil(RetryAfter(headerValue: "soon"))
        XCTAssertNil(RetryAfter(headerValue: "١٢"), "Non-ASCII digits are not delta-seconds")
    }

    func test_retryAfter_delay() {
        XCTAssertEqual(RetryAfter.seconds(30).delay(from: referenceDate), 30)
        XCTAssertEqual(RetryAfter.date(referenceDate.addingTimeInterval(45)).delay(from: referenceDate), 45)
        XCTAssertEqual(RetryAfter.date(referenceDate.addingTimeInterval(-45)).delay(from: referenceDate), 0,
                       "A date in the past means retry now")
    }
}
