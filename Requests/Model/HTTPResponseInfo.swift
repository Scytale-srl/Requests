//
//  HTTPResponseInfo.swift
//  Requests
//

import Foundation

/// The parts of an HTTP response that a caller may need besides the decoded
/// body: the status code, the headers and the raw body bytes.
///
/// Header lookup is case-insensitive, as HTTP field names are
/// ([RFC 9110 §5.1](https://www.rfc-editor.org/rfc/rfc9110#section-5.1)).
public struct HTTPResponseInfo: Sendable {

    /// The HTTP status code of the response.
    public let statusCode: Int

    /// The response header fields, as received. Use `value(forHeader:)` for a
    /// case-insensitive lookup.
    public let headers: [String: String]

    /// The raw response body, when one was received. It is `nil` for downloads,
    /// whose body is written to disk.
    public let body: Data?

    /// The URL of the response, after any redirect.
    public let url: URL?

    public init(statusCode: Int,
                headers: [String: String] = [:],
                body: Data? = nil,
                url: URL? = nil) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.url = url
    }

    init(_ response: HTTPURLResponse, body: Data?) {
        var headers: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            guard let name = key as? String else { continue }
            headers[name] = (value as? String) ?? String(describing: value)
        }
        self.init(statusCode: response.statusCode,
                  headers: headers,
                  body: body,
                  url: response.url)
    }

    /// Returns the value of the header field named `name`, ignoring case.
    public func value(forHeader name: String) -> String? {
        if let exact = headers[name] {
            return exact
        }
        return headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// The parsed `Retry-After` header, if present and well-formed.
    ///
    /// Servers send it with `429 Too Many Requests` and `503 Service Unavailable`
    /// to say how long the client should wait before trying again.
    public var retryAfter: RetryAfter? {
        value(forHeader: "Retry-After").flatMap(RetryAfter.init(headerValue:))
    }
}

/// The value of a `Retry-After` header
/// ([RFC 9110 §10.2.3](https://www.rfc-editor.org/rfc/rfc9110#section-10.2.3)):
/// either a number of seconds or an HTTP date.
public enum RetryAfter: Equatable, Sendable {

    /// A delay, in seconds, counted from when the response was received.
    case seconds(TimeInterval)

    /// The date after which the request may be retried.
    case date(Date)

    /// Parses a `Retry-After` header value. Returns `nil` when the value is
    /// neither a non-negative integer nor a valid HTTP date.
    public init?(headerValue: String) {
        let value = headerValue.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }

        if value.allSatisfy({ $0.isASCII && $0.isNumber }) {
            guard let seconds = Double(value) else { return nil }
            self = .seconds(seconds)
            return
        }

        guard let date = Self.parseHTTPDate(value) else { return nil }
        self = .date(date)
    }

    /// How long to wait, in seconds, from `now`. Never negative: a date in the
    /// past means the request may be retried immediately.
    public func delay(from now: Date = Date()) -> TimeInterval {
        switch self {
        case .seconds(let seconds):
            return max(0, seconds)
        case .date(let date):
            return max(0, date.timeIntervalSince(now))
        }
    }

    /// Parsers for the HTTP-date formats a recipient must accept
    /// ([RFC 9110 §5.6.7](https://www.rfc-editor.org/rfc/rfc9110#section-5.6.7)):
    /// IMF-fixdate, then the obsolete RFC 850 and asctime formats.
    /// Built once and never mutated afterwards, so sharing them across threads
    /// is safe.
    private static let httpDateFormatters: [DateFormatter] = [
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "EEEE, dd-MMM-yy HH:mm:ss zzz",
        "EEE MMM d HH:mm:ss yyyy",
    ].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = format
        return formatter
    }

    private static func parseHTTPDate(_ value: String) -> Date? {
        for formatter in httpDateFormatters {
            if let date = formatter.date(from: value) {
                return date
            }
        }
        return nil
    }
}

/// A successfully decoded resource together with the HTTP response it came from.
public struct ResourceResponse<Output> {

    /// The decoded resource.
    public let output: Output

    /// The status code, headers and raw body of the response.
    public let response: HTTPResponseInfo

    public init(output: Output, response: HTTPResponseInfo) {
        self.output = output
        self.response = response
    }
}

/// Thrown by `requestWithResponse(using:)` when the server answers with a
/// non-2xx status code. It wraps the same `ResourceError` that
/// `request(using:)` would have thrown and adds the HTTP response, so callers
/// can read headers such as `Retry-After`.
public struct ResourceResponseError: Error, LocalizedError {

    /// The error `request(using:)` throws for the same response:
    /// `.apiError` when the body decodes as the resource's `OutputError`,
    /// `.badResponse` otherwise.
    public let resourceError: ResourceError

    /// The status code, headers and raw body of the failed response.
    public let response: HTTPResponseInfo

    public init(resourceError: ResourceError, response: HTTPResponseInfo) {
        self.resourceError = resourceError
        self.response = response
    }

    /// The HTTP status code of the failed response.
    public var statusCode: Int { response.statusCode }

    /// The parsed `Retry-After` header of the failed response, if any.
    public var retryAfter: RetryAfter? { response.retryAfter }

    public var errorDescription: String? {
        resourceError.errorDescription
    }
}

extension ResourceResponse: Sendable where Output: Sendable {}
