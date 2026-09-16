//
//  HttpMethodQueryTests.swift
//  RequestsTests
//

import XCTest
@testable import Requests

/// Captures the requests that `Resource` hands to `URLSession`, so the tests can
/// assert on what actually leaves the library instead of on the `URLRequest`
/// the resource built.
final class RequestCapturingProtocol: URLProtocol {

    /// `URLProtocol` hands the body over as a stream, never as `httpBody`, so the
    /// captured request is stored alongside the drained body bytes.
    struct Capture {
        let method: String?
        let body: Data?
    }

    static var captured: [Capture] = []

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.captured.append(Capture(method: request.httpMethod,
                                     body: request.drainedHttpBody))

        let response = HTTPURLResponse(url: request.url!,
                                       statusCode: 200,
                                       httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: #"{"total":1}"#.data(using: .utf8)!)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private extension URLRequest {

    /// Reads the request body whether Foundation kept it as `httpBody` or turned
    /// it into a stream on its way to the protocol.
    var drainedHttpBody: Data? {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return nil }

        stream.open()
        defer { stream.close() }

        var data = Data()
        let bufferSize = 1_024
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

// MARK: - Resource under test

private struct SearchFilter: Codable {
    let status: String
    let limit: Int
}

private struct SearchResult: Codable {
    let total: Int
}

private struct SearchResource: Resource {

    typealias Input = SearchFilter
    typealias Output = SearchResult
    typealias OutputError = DefaultError

    var httpMethod: HttpMethod { .query }

    func urlRequest(using parameter: SearchFilter) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://example.com/search")!)
        request.httpBody = try JSONEncoder().encode(parameter)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }
}

// MARK: - Tests

final class HttpMethodQueryTests: XCTestCase {

    private let filter = SearchFilter(status: "active", limit: 10)

    override func setUpWithError() throws {
        RequestCapturingProtocol.captured = []

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RequestCapturingProtocol.self]
        SearchResource.inject(session: URLSession(configuration: configuration))
    }

    override func tearDownWithError() throws {
        SearchResource.inject(session: nil)
        RequestCapturingProtocol.captured = []
    }

    // MARK: Raw value

    /// HTTP methods are case-sensitive and `URLRequest` only normalises the ones
    /// it knows, so an unknown method reaches the wire exactly as spelled here.
    func test_queryRawValue_isUppercased() {
        XCTAssertEqual(HttpMethod.query.rawValue, "QUERY")
    }

    func test_queryIsDecodableFromItsRawValue() {
        XCTAssertEqual(HttpMethod(rawValue: "QUERY"), .query)
    }

    // MARK: End-to-end through Resource

    func test_queryResource_sendsQueryMethod() async throws {
        _ = try await SearchResource().request(using: filter)

        XCTAssertEqual(RequestCapturingProtocol.captured.count, 1)
        XCTAssertEqual(RequestCapturingProtocol.captured.first?.method, "QUERY")
    }

    func test_queryResource_sendsTheBodyAlongWithTheMethod() async throws {
        _ = try await SearchResource().request(using: filter)

        let body = try XCTUnwrap(RequestCapturingProtocol.captured.first?.body)
        let decoded = try JSONDecoder().decode(SearchFilter.self, from: body)

        XCTAssertEqual(decoded.status, "active")
        XCTAssertEqual(decoded.limit, 10)
    }

    /// `Resource` assigns `httpMethod` after the conformer has built the request;
    /// this guards against that assignment dropping the body.
    func test_settingQueryMethodAfterBody_doesNotDropTheBody() throws {
        var request = try SearchResource().urlRequest(using: filter)
        let bodyBeforeMethod = request.httpBody

        request.httpMethod = HttpMethod.query.rawValue

        XCTAssertNotNil(request.httpBody)
        XCTAssertEqual(request.httpBody, bodyBeforeMethod)
    }
}
