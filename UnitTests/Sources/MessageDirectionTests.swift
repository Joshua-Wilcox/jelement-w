//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import MatrixRustSDK
import Testing

struct MessageDirectionTests {
    typealias Direction = RoomSummary.MessageDirection
    
    @Test("Remote messages use the SDK's own-sender flag and ignore service members")
    func remote() {
        let event = LatestEventValue.remote(timestamp: 1, sender: "peer", isOwn: false, profile: .unavailable, content: message())
        #expect(Direction(event) == .incoming(senderID: "peer"))
        #expect(Direction(event, serviceMembers: ["peer"]) == nil)
        #expect(Direction(.remote(timestamp: 1, sender: "me", isOwn: true, profile: .unavailable, content: message())) == .outgoing)
    }
    
    @Test("Only a confirmed local send establishes outgoing direction")
    func local() {
        func direction(_ state: LatestEventValueLocalState) -> Direction? {
            Direction(.local(timestamp: 1, sender: "me", profile: .unavailable, content: message(), state: state))
        }
        #expect(direction(.isSending) == nil)
        #expect(direction(.cannotBeSent) == nil)
        #expect(direction(.hasBeenSent) == .outgoing)
    }
    
    @Test("Voice and image messages can be incoming")
    func media() throws {
        let source = try MediaSource.fromUrl(url: "mxc://example.org/media")
        let voice = MessageType.audio(content: .init(filename: "voice", caption: nil, formattedCaption: nil, source: source, info: nil, audio: nil, voice: .init()))
        let image = MessageType.image(content: .init(filename: "image", caption: nil, formattedCaption: nil, source: source, info: nil))
        for type in [voice, image] {
            #expect(Direction(.remote(timestamp: 1, sender: "peer", isOwn: false, profile: .unavailable, content: message(type))) == .incoming(senderID: "peer"))
        }
    }
    
    @Test("Edits, notices, state changes and unsupported content have unknown direction")
    func unknown() {
        #expect(Direction(.none) == nil)
        for content in [message(edited: true), message(.notice(content: .init(body: "", formatted: nil))),
                        .roomMembership(userId: "peer", userDisplayName: nil, change: nil, reason: nil),
                        .failedToParseMessageLike(eventType: "m.room.encrypted", error: "")] {
            #expect(Direction(.remote(timestamp: 1, sender: "peer", isOwn: false, profile: .unavailable, content: content)) == nil)
        }
    }
    
    private func message(_ type: MessageType = .text(content: .init(body: "", formatted: nil)), edited: Bool = false) -> TimelineItemContent {
        let content = MessageContent(msgType: type, body: "", isEdited: edited, mentions: nil)
        return .msgLike(content: .init(kind: .message(content: content), inReplyTo: nil, threadRoot: nil, threadSummary: nil))
    }
}
