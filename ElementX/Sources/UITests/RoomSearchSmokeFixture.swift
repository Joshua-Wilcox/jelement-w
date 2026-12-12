// Copyright 2026 Element Creations Ltd.
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.

import Combine
import Foundation

enum RoomSearchSmokeFixture {
    static var items: [RoomTimelineItemProtocol] {
        results(roomID: "smoke-inbox-theatre").reversed().map { result in
            guard case .message(.text(let text)) = result.content else { preconditionFailure() }
            return TextRoomTimelineItem(id: .event(uniqueID: .init(result.eventID), eventOrTransactionID: .eventID(result.eventID)),
                                        timestamp: result.timestamp,
                                        isOutgoing: false,
                                        isEditable: false,
                                        canBeRepliedTo: true,
                                        sender: result.sender,
                                        content: text,
                                        properties: .init())
        }
    }
    
    static func service(roomID: String) -> SearchServiceProxyMock {
        let search = SearchServiceProxyMock()
        let resultsSubject = CurrentValueSubject<[SearchServiceResult], Never>([])
        let pagination = CurrentValueSubject<SearchServicePaginationState, Never>(.idle(endReached: true))
        let matches = results(roomID: roomID)
        search.underlyingResultsPublisher = resultsSubject.asCurrentValuePublisher()
        search.underlyingPaginationStatePublisher = pagination.asCurrentValuePublisher()
        search.setQueryClosure = { @MainActor query in
            let found = query.caseInsensitiveCompare("tickets") == .orderedSame
            resultsSubject.send(found ? Array(matches.prefix(1)) : [])
            pagination.send(.idle(endReached: !found))
            return .success(())
        }
        search.paginateWithResultClosure = { @MainActor in
            resultsSubject.send(matches)
            pagination.send(.idle(endReached: true))
            return .success(())
        }
        return search
    }
    
    private static func results(roomID: String) -> [SearchServiceResult] {
        [SearchServiceResult(roomID: roomID, eventID: "$doors",
                             sender: .init(id: "@omar:example.org", displayName: "Omar"),
                             content: .message(.text(.init(body: "Tickets are ready at the box office."))),
                             timestamp: .mock),
         SearchServiceResult(roomID: roomID, eventID: "$balcony",
                             sender: .init(id: "@sam:example.org", displayName: "Sam"),
                             content: .message(.text(.init(body: "Could you save two balcony tickets for Friday?"))),
                             timestamp: Date.mock.addingTimeInterval(-5400))]
    }
}
