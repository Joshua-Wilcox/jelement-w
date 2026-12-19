//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct BeeperInboxTransportTests {
    @Test("Archive encodes each path segment and sends only the positive covered order")
    func coveredOrder() async throws {
        let server = InboxServerFixture([.init(200)])
        let transport = server.transport
        #expect(server.requests.isEmpty)
        let order: Int64 = 9_007_199_254_740_993
        try await transport.archive("!r/#?:test", order: order)
        let request = try #require(server.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://matrix.beeper.com/_matrix/client/unstable/com.beeper.inbox/user/%40me%3Atest/rooms/%21r%2F%23%3F%3Atest/inbox_state")
        let body = try JSONDecoder().decode([String: [String: Int64]].self, from: #require(request.httpBody))
        #expect(body == ["done": ["at_order": order]])
    }
    
    @Test("A definitive unsupported route falls back with a single millisecond clock sample and covered order")
    func genericFallback() async throws {
        let server = InboxServerFixture([.init(200)])
        #expect(server.requests.isEmpty)
        let marker = try await server.transport.archiveWithAccountData("!a", order: 17)
        #expect(marker == .init(updated: 1_234_500, timestamp: 1_234_500, order: 17))
        let request = try #require(server.requests.last)
        #expect(request.url?.lastPathComponent == "com.beeper.inbox.done")
        #expect(try JSONDecoder().decode(BeeperArchiveMarker.self, from: #require(request.httpBody)) == marker)
    }
    
    @Test("An unsupported route without a positive covered order cannot manufacture an archive marker")
    func uncertainOrder() async throws {
        let server = InboxServerFixture([.init(404, #"{"errcode":"M_UNRECOGNIZED"}"#)])
        #expect(server.requests.isEmpty)
        await #expect(throws: BeeperInboxError.unsupported) { try await server.transport.archive("!a", order: nil) }
        await #expect(throws: BeeperInboxError.incomplete) { try await server.transport.archiveWithAccountData("!a", order: 0) }
        #expect(server.requests.count == 1)
        let data = try #require(server.requests.first?.httpBody)
        #expect(try JSONDecoder().decode([String: [String: Int64]].self, from: data) == ["done": [:]])
    }
    
    @Test("Rate limiting blocks subsequent requests until the advertised time")
    func rateLimit() async {
        let server = InboxServerFixture([.init(429, #"{"errcode":"M_LIMIT_EXCEEDED","retry_after_ms":2500}"#)])
        let transport = server.transport
        let error = BeeperInboxError.rateLimited(until: Date(timeIntervalSince1970: 1237))
        #expect(server.requests.isEmpty)
        await #expect(throws: error) { try await transport.archive("!a", order: 10) }
        await #expect(throws: error) { try await transport.marker("!a") }
        #expect(server.requests.count == 1)
    }
    
    @Test("Only a type-specific missing record or empty content clears the stored marker")
    func missingRecord() async throws {
        let server = InboxServerFixture([.init(404, #"{"errcode":"M_NOT_FOUND"}"#), .init(200, "{}"), .init(404), .init(403)])
        let transport = server.transport
        #expect(server.requests.isEmpty)
        #expect(try await transport.marker("!a") == .clear)
        #expect(try await transport.marker("!a") == .clear)
        await #expect(throws: BeeperInboxError.unavailable) { try await transport.marker("!a") }
        await #expect(throws: BeeperInboxError.permissionDenied) { try await transport.archive("!a", order: 5) }
        #expect(server.requests.count == 4)
    }
}

final class InboxServerFixture {
    struct Reply {
        let status: Int
        let body: String
        
        init(_ status: Int, _ body: String = "{}") {
            self.status = status
            self.body = body
        }
    }
    
    var replies: [Reply]
    private(set) var requests: [URLRequest] = []
    var respond: ((URLRequest) throws -> Reply)?
    var beforeReply: ((URLRequest) async throws -> Void)?
    let scope: BeeperInboxTransport.Scope
    var transport: BeeperInboxTransport {
        BeeperInboxTransport(scope: scope, credentials: { "fixture" }, now: { Date(timeIntervalSince1970: 1234.5) }, send: send)
    }
    
    init(_ replies: [Reply], deviceID: String = "fixture") {
        self.replies = replies
        scope = .init(homeserver: "https://matrix.beeper.com", userID: "@me:test", deviceID: deviceID)
    }
    
    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        let reply: Reply
        if let respond {
            reply = try respond(request)
        } else {
            guard !replies.isEmpty else { throw BeeperInboxError.unavailable }
            reply = replies.removeFirst()
        }
        try await beforeReply?(request)
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil))
        return (Data(reply.body.utf8), response)
    }
}
