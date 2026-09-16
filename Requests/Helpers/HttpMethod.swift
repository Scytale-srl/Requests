//
//  HttpMethod.swift
//  Requests
//
//  Created by Francesco Bianco on 29/01/24.
//

import Foundation

public enum HttpMethod: String {
    case `get` = "GET"
    case post = "POST"
    case delete = "DELETE"
    case head = "HEAD"
    case put = "PUT"
    case patch = "PATCH"
    /**
     The QUERY method, standardised in RFC 10008.

     Carries the query in the request body like a `POST`, while keeping the
     safe and idempotent semantics of a `GET`. Note that `URLCache` does not
     store responses to a `QUERY`, even when the server marks them cacheable.
     */
    case query = "QUERY"
}
