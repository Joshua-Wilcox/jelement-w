//
// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDK

nonisolated enum BeeperInboxError: Error, Equatable {
    case unavailable, busy, permissionDenied, unauthenticated, unsupported, notFound, incomplete, unconfirmed, cancelled
    case rateLimited(until: Date)
    indirect case unreadApplied(restoreError: BeeperInboxError)
}

enum BeeperInboxAction { case archive, restore, markUnreadAndRestore }

final class BeeperInboxTransport {
    enum SyncError: Error { case rejectedCursor(String) }
    
    enum Endpoint {
        case inbox(String), marker(String), unread(String), history(String), sync
        
        func segments(userID: String) -> [String] {
            switch self {
            case .inbox(let id): ["unstable", "com.beeper.inbox", "user", userID, "rooms", id, "inbox_state"]
            case .marker(let id): ["v3", "user", userID, "rooms", id, "account_data", "com.beeper.inbox.done"]
            case .unread(let id): ["v3", "user", userID, "rooms", id, "account_data", "m.marked_unread"]
            case .history(let id): ["v3", "rooms", id, "messages"]
            case .sync: ["v3", "sync"]
            }
        }
    }
    
    struct Scope: Codable, Equatable {
        let homeserver: String
        let userID: String
        let deviceID: String
    }
    
    typealias Send = (URLRequest) async throws -> (Data, URLResponse)
    
    let scope: Scope
    private let credentials: () throws -> String
    private let send: Send
    private let now: () -> Date
    private var retryAfter: Date?
    private var networkSession: URLSession?
    
    deinit { networkSession?.invalidateAndCancel() }
    
    init(scope: Scope, credentials: @escaping () throws -> String, now: @escaping () -> Date = Date.init, send: @escaping Send) {
        self.scope = scope
        self.credentials = credentials
        self.now = now
        self.send = send
    }
    
    convenience init(client: ClientProtocol, scope: Scope) {
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        self.init(scope: scope) {
            let current = try client.session()
            guard current.userId == scope.userID, current.deviceId == scope.deviceID,
                  Self.beeperOrigin(current.homeserverUrl) != nil, client.homeserver() == scope.homeserver else {
                throw BeeperInboxError.unauthenticated
            }
            return current.accessToken
        } send: { request in
            try await session.data(for: request)
        }
        networkSession = session
    }
    
    func archive(_ id: String, order: Int64?) async throws {
        let positive = order.flatMap { $0 > 0 ? $0 : nil }
        let done = positive.map { ["at_order": $0] } ?? [:]
        _ = try await request(.inbox(id), body: ["done": done])
    }
    
    func archiveWithAccountData(_ id: String, order: Int64) async throws -> BeeperArchiveMarker {
        guard order > 0 else { throw BeeperInboxError.incomplete }
        let milliseconds = Int64(now().timeIntervalSince1970 * 1000)
        let marker = BeeperArchiveMarker(updated: milliseconds, timestamp: milliseconds, order: order)
        _ = try await request(.marker(id), body: ["updated_ts": milliseconds, "at_ts": milliseconds, "at_order": order])
        return marker
    }
    
    func marker(_ id: String) async throws -> BeeperMarkerUpdate {
        do {
            return try await JSONDecoder().decode(BeeperMarkerUpdate.self, from: request(.marker(id)))
        } catch BeeperInboxError.notFound {
            return .clear
        }
    }
    
    func request(_ endpoint: Endpoint, body: [String: Any]? = nil, query: [URLQueryItem] = []) async throws -> Data {
        if let retryAfter, retryAfter > now() { throw BeeperInboxError.rateLimited(until: retryAfter) }
        guard var url = Self.beeperOrigin(scope.homeserver) else { throw BeeperInboxError.unavailable }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let segments = try endpoint.segments(userID: scope.userID).map { segment in
            guard !segment.isEmpty, segment != ".", segment != "..",
                  let value = segment.addingPercentEncoding(withAllowedCharacters: allowed) else { throw BeeperInboxError.unavailable }
            return value
        }
        url.percentEncodedPath = "/_matrix/client/" + segments.joined(separator: "/")
        url.queryItems = query.isEmpty ? nil : query
        guard let address = url.url else { throw BeeperInboxError.unavailable }
        var request = URLRequest(url: address)
        if let body {
            request.httpMethod = "PUT"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let token: String
        do { token = try credentials() } catch { throw BeeperInboxError.unauthenticated }
        guard !token.isEmpty else { throw BeeperInboxError.unauthenticated }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        try Task.checkCancellation()
        let (data, response) = try await send(request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw BeeperInboxError.unconfirmed }
        if (200..<300).contains(http.statusCode) { return data }
        let error = try? JSONDecoder().decode(MatrixErrorBody.self, from: data)
        if case .sync = endpoint, let since = query.first(where: { $0.name == "since" })?.value, http.statusCode == 400,
           error?.error == "Invalid stream token" || error?.errcode == "M_UNKNOWN_POS" {
            throw SyncError.rejectedCursor(since)
        }
        switch http.statusCode {
        case 401: throw BeeperInboxError.unauthenticated
        case 403: throw BeeperInboxError.permissionDenied
        case 429:
            let received = now()
            let seconds = Self.retryInterval(http.value(forHTTPHeaderField: "Retry-After"), received: received)
            let until = received.addingTimeInterval(max(1, seconds, Double(error?.retryAfterMilliseconds ?? 0) / 1000))
            retryAfter = until
            throw BeeperInboxError.rateLimited(until: until)
        case 400...405 where [400, 404, 405].contains(http.statusCode) && error?.errcode == "M_UNRECOGNIZED": throw BeeperInboxError.unsupported
        case 404 where error?.errcode == "M_NOT_FOUND": throw BeeperInboxError.notFound
        case 500...599: throw BeeperInboxError.unconfirmed
        default: throw BeeperInboxError.unavailable
        }
    }
    
    private static func retryInterval(_ header: String?, received: Date) -> TimeInterval {
        guard let header else { return 0 }
        if let seconds = Double(header), seconds.isFinite { return seconds }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        return formatter.date(from: header)?.timeIntervalSince(received) ?? 0
    }
    
    private static func beeperOrigin(_ string: String) -> URLComponents? {
        guard let components = URLComponents(string: string), components.scheme == "https", components.host == "matrix.beeper.com",
              components.port == nil || components.port == 443, components.user == nil, components.password == nil,
              components.path.isEmpty || components.path == "/", components.query == nil, components.fragment == nil else { return nil }
        return components
    }
    
    private struct MatrixErrorBody: Decodable {
        let errcode: String?
        let error: String?
        let retryAfterMilliseconds: Int64?
        enum CodingKeys: String, CodingKey {
            case errcode, error
            case retryAfterMilliseconds = "retry_after_ms"
        }
    }
    
    private final nonisolated class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
