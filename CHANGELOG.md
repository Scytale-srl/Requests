# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.4.0] - 2026-12-15

### Added

- `Resource.requestWithResponse(using:userAgent:urlConfiguration:)`, for plain and authenticated resources: returns a `ResourceResponse<Output>` carrying the decoded output and an `HTTPResponseInfo` (status code, headers with case-insensitive `value(forHeader:)`, raw body, URL). On a non-2xx response it throws `ResourceResponseError`, which wraps the same `ResourceError` that `request(using:)` throws and exposes the response, its `statusCode` and the parsed `retryAfter`.
- `RetryAfter`, the parsed `Retry-After` header: `.seconds` (delta-seconds) or `.date` (any of the three HTTP-date formats of RFC 9110), with `delay(from:)` returning a non-negative wait.
- `ResourceError.statusCode`, the HTTP status code carried by `.badResponse` and `.apiError` (`nil` otherwise).
- `HttpMethod.query`, the QUERY method standardised in [RFC 10008](https://www.rfc-editor.org/rfc/rfc10008.html). It carries the query in the request body like a `POST` while keeping the safe and idempotent semantics of a `GET`, and needs no new API: a `Resource` conformance returns `.query` from `httpMethod` and sets `httpBody` in `urlRequest(using:)` as usual.

### Changed

- Minimum iOS deployment target raised from 13.0 (11.0 in the Xcode project) to 15.0, in both `Package.swift` and the Xcode project. Current Xcode toolchains no longer build for earlier versions, so nothing changes for existing apps.
- `ARAuthenticator` no longer falls back to requesting a brand-new token when the refresh is rejected with `429 Too Many Requests`: the error is thrown to the caller instead, so the token endpoint is not hit again against the same rate limit. Every other refresh failure still falls back to a new token, as before.

### Fixed

- `AppAttestFlow.swift` is now part of the Xcode framework target, so the xcframework built by `xcframework.sh` includes `AppAttestFlow` (it was missing since 1.3.0; SPM source builds were not affected).

### Notes

- Existing API is source-compatible: `ResourceError` keeps its cases and associated values, and `request(using:)` and the completion-based APIs still throw/return plain `ResourceError`. Response headers are only available through `requestWithResponse(using:)`.
- Known limitation: when the token endpoint fails while an `AuthenticatedResource` obtains its token (for example a `429` from the token endpoint or an App Attest BFF), the error is the plain `ResourceError` the authenticator reports, without response headers, even when calling `requestWithResponse(using:)`. Use `ResourceError.statusCode` to recognise it.
- `URLSession` has no first-class support for QUERY, but it forwards unknown methods untouched, so the verb, the body, and `Content-Length` all reach the wire correctly (verified over both HTTP/1.1 and HTTP/2). Two caveats worth knowing: `URLCache` does **not** store responses to a QUERY even when the server marks them cacheable, so the caching benefit of the method has to be rebuilt on top with a key that includes the body; and `URLRequest` only uppercases the methods it knows, which is why `HttpMethod.query` spells its raw value `"QUERY"` — HTTP methods are case-sensitive.

## [1.3.0] - 2026-04-29

### Added

- `AppAttestFlow`, an `OAuthFlow` conformance that carries an Apple App Attest assertion (key id, CBOR-encoded blob, server-issued nonce) for clients exchanging the assertion for a session token at a Backend-For-Frontend.
- `OAuthFlow.contentType` (default `.formEncoded` via protocol extension) so flows can opt into a different request body content-type. `AppAttestFlow` overrides to `.applicationJson`. `ClientCredentials`, `CodeFlow`, and `RefreshToken` continue to send `application/x-www-form-urlencoded` with no source change.
- `ARAuthenticator.setFreshFlowProvider(_:)`, an async closure invoked whenever the authenticator needs a brand-new flow value before hitting the token endpoint. Designed for single-use payloads such as attestation flows whose nonce can't be replayed; existing OAuth flows keep working without any provider configured.
- `docs/bff-attestation-plan.md` capturing the architecture and breakdown of the BFF + attestation work for consumer apps.

## [1.2.0] - 2026-02-26

### Changed

- **BREAKING**: `ResourceError.apiError` now carries the HTTP status code as a second associated value: `apiError(resultError: any DebuggableError, statusCode: Int)`. Consumers that pattern-match on `.apiError` must update to include the new `statusCode` parameter.
- `validateResponse()` passes `response.statusCode` into `.apiError` so the HTTP status code is no longer lost when the response body decodes as `OutputError`.
- `localizedDescription` for `.apiError` now prefixes the status code: `"[statusCode] errorCode message"`.

## [1.1.3] - 2025-06-19

### Added

- Binary target support for Swift Package Manager distribution via CI/CD release workflow.

## [1.1.2] - 2025-03-07

### Fixed

- Token fetch requests now respect custom `userAgent` set on `AuthenticationEndpoint`.

### Added

- MIT License.

## [1.1.1] - 2024-12-05

### Added

- Swift Package Manager support.
- README documentation.

## [1.1.0] - 2024-01-30

### Added

- Closure-based request methods alongside async/await variants.
- `Resource.inject(session:)` for mocking `URLSession` in tests.
- `DebuggableError` protocol and `apiError` case in `ResourceError` for structured API error handling.
- Configurable HTTP request/response debug logging via `RequestConfiguration`.
- Download support (`Resource where Output == URL`).
- xcframework build script with dSYM symbols.

### Fixed

- URL encoding bug in request building.
