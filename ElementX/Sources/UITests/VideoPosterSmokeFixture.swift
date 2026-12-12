//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import MatrixRustSDK
import MatrixRustSDKMocks
import SwiftUI

enum VideoPosterSmokeFixture {
    static func makeFixture(appSettings: AppSettings, analytics: AnalyticsServiceProtocol, hidden: Bool = false) -> FeatureSmokeFixture {
        let userID = RoomMemberProxyMock.mockMe.userID
        let userSettings = appSettings.userSettings(for: userID)
        let proxy = ClientProxyMock(.init(timelineMediaVisibility: hidden ? .never : .always))
        let userSession = UserSessionMock(.init(clientProxy: proxy, userSettings: userSettings))
        let client = ClientSDKMock()
        client.getCachedMediaContentMediaSourceReturnValue = nil
        let poster = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 90)).pngData { context in
            UIColor.systemIndigo.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
            UIColor.systemMint.setFill()
            context.fill(CGRect(x: 16, y: 16, width: 128, height: 58))
        }
        client.getVideoPosterThumbnailVideoSourceThumbnailSourceWidthHeightClosure = { @Sendable source, thumbnail, width, height in
            source.url() == URL.mockMXCImage.absoluteString && thumbnail == nil && width == 640 && height == 640 ? poster : Data()
        }
        client.getMediaContentMediaSourceReturnValue = Data()
        client.getMediaFileMediaSourceFilenameMimeTypeUseCacheTempDirThrowableError = MediaProviderError.failedRetrievingFile
        userSession.mediaProvider = MediaProvider(mediaLoader: MediaLoader(client: client),
                                                  imageCache: .onlyInMemory,
                                                  homeserverReachabilityPublisher: .init(.reachable))
        let roomProxy = JoinedRoomProxyMock(.init(id: "smoke-video", name: "Video posters", hasOngoingCall: false, ownUserID: userID))
        guard let brokenSource = try? MediaSource.fromUrl(url: "mxc://example.org/smoke-broken-thumbnail") else { fatalError("Invalid fixture source") }
        let brokenThumbnail = ImageInfoProxy(source: brokenSource, width: 160, height: 90, mimeType: "image/jpeg", fileSize: 32)
        let cached = item(id: "cached", source: .mockMXCVideo, thumbnail: nil)
        if !hidden, let provider = userSession.mediaProvider as? MediaProvider {
            Task {
                let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("mp4")
                do {
                    try movie.write(to: url, options: [.withoutOverwriting, .completeFileProtection])
                } catch {
                    assertionFailure("Could not prepare video fixture.")
                    return
                }
                defer { try? FileManager.default.removeItem(at: url) }
                await provider.videoPosters.load(cached.content.videoInfo.source, from: .unmanaged(url: url))
            }
        }
        let missing = item(id: "missing", source: .mockMXCFile, thumbnail: brokenThumbnail)
        let cold = item(id: "server", source: .mockMXCImage, thumbnail: brokenThumbnail, hasMetadata: false)
        let items: [RoomTimelineItemProtocol] = hidden ? [cold] : [cached, missing, gallery(cached.content, cold.content)]
        let timelineController = TimelineControllerMock(.init(roomProxy: roomProxy, timelineItems: items))
        let parameters = RoomScreenCoordinatorParameters(userSession: userSession,
                                                         roomProxy: roomProxy,
                                                         timelineController: timelineController,
                                                         mediaPlayerProvider: MediaPlayerProviderMock(),
                                                         emojiProvider: EmojiProvider(userSettings: userSettings),
                                                         linkMetadataProvider: LinkMetadataProvider(),
                                                         completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                                         appMediator: AppMediatorMock(.init()),
                                                         analytics: analytics,
                                                         composerDraftService: ComposerDraftServiceMock(.init()),
                                                         timelineControllerFactory: TimelineControllerFactoryMock(.init()),
                                                         userIndicatorController: UserIndicatorControllerMock())
        
        let navigationStackCoordinator = NavigationStackCoordinator()
        navigationStackCoordinator.setRootCoordinator(RoomScreenCoordinator(parameters: parameters))
        return FeatureSmokeFixture(coordinator: navigationStackCoordinator, retainedState: [client])
    }
    
    static func gallery(_ first: VideoRoomTimelineItemContent, _ second: VideoRoomTimelineItemContent) -> GalleryRoomTimelineItem {
        let id = TimelineItemIdentifier.event(uniqueID: .init("videos"), eventOrTransactionID: .eventID("$videos"))
        let items = [first, second].enumerated().map { index, content in
            GalleryItem.video(id: .init(timelineItemID: id, mediaIndex: index), content)
        }
        return GalleryRoomTimelineItem(id: id, timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                       sender: .init(id: "@alex:example.org"), content: .init(body: "Videos", items: items))
    }
    
    private static func item(id: String, source: URL, thumbnail: ImageInfoProxy?, hasMetadata: Bool = true) -> VideoRoomTimelineItem {
        guard let media = try? MediaSource.fromUrl(url: source.absoluteString) else { fatalError("Invalid fixture source") }
        let video = VideoInfoProxy(source: media, duration: 1, width: hasMetadata ? 160 : nil, height: hasMetadata ? 90 : nil,
                                   mimeType: "video/mp4", fileSize: hasMetadata ? UInt(movie.count) : nil)
        return VideoRoomTimelineItem(id: .event(uniqueID: .init(id), eventOrTransactionID: .eventID("$" + id)),
                                     timestamp: .mock,
                                     isOutgoing: false,
                                     isEditable: false,
                                     canBeRepliedTo: true,
                                     sender: .init(id: "@alex:example.org"),
                                     content: .init(filename: "sample.mp4", caption: id, videoInfo: video, thumbnailInfo: thumbnail))
    }
    
    // Original 160×90 H.264 clip, two frames of nested teal, mint and yellow rectangles.
    nonisolated static let movie: Data = {
        let encoded = """
        AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAAIZnJlZQAAAW9tZGF0AAABU2WIhAAU//7s2n4FNkmV57syP6IQC3K6mnpiZ2Lm+kpH
        AGGiFqnxQaqAG2IZWlnJU6mdnr4uSpOKx6EvWlT8HC8t3R+b/YBI/cKypcygZPGaE2yKWuGqWH/1d4ZBaVSyKQhR9t7h27N8Kuaoe1iPRR2D1Ha8
        8EBTiPI+jA0nXUD1d7T8sljs41gN7K7zNCgZQ9lIWlkQs72sgeSUljefAIM2XoL0NwOrbSWD1o61JrS9a6tzsFIWcN5P6j/Z6rQP+SNsvtoIz7tL
        WRFWgtkSYU4OUH1ULPATtGnpJDk9XeXfY0J7uiY4uK/FGCEe5+aIw5/0hiCZ3oVkbtfG5xdvHRwLanQzDb3AxD7+zvC04i6jIpGX1xFZ6f9CT0wq
        jlPs1/apms1zbiSdY4+4lHkr0HojaieBjzZK02BuhvqikCwgMKYIACcOsX8/kqtIiKtQAAhLIQAAAAxBmiFsQS/+tSqAHjAAAAMzbW9vdgAAAGxt
        dmhkAAAAAAAAAAAAAAAAAAAD6AAAA+gAAQAAAQAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAgAAAl10cmFrAAAAXHRraGQAAAADAAAAAAAAAAAAAAABAAAAAAAAA+gAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAA
        AAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAKAAAABaAAAAAAAkZWR0cwAAABxlbHN0AAAAAAAAAAEAAAPoAAAAAAABAAAAAAHVbWRpYQAAACBt
        ZGhkAAAAAAAAAAAAAAAAAABAAAAAQABVxAAAAAAALWhkbHIAAAAAAAAAAHZpZGUAAAAAAAAAAAAAAABWaWRlb0hhbmRsZXIAAAABgG1pbmYAAAAU
        dm1oZAAAAAEAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAAUBzdGJsAAAAwHN0c2QAAAAAAAAAAQAAALBhdmMx
        AAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAKAAWgBIAAAASAAAAAAAAAABFUxhdmM2My4yNC4xMDAgbGlieDI2NAAAAAAAAAAAAAAAGP//AAAANmF2
        Y0MBZAAK/+EAGWdkAAqs2UKN+TARAAADAAEAAAMABA8SJZYBAAZo6+PLIsD9+PgAAAAAEHBhc3AAAAABAAAAAQAAABRidHJ0AAAAAAAACzgAAAAA
        AAAAGHN0dHMAAAAAAAAAAQAAAAIAACAAAAAAFHN0c3MAAAAAAAAAAQAAAAEAAAAcc3RzYwAAAAAAAAABAAAAAQAAAAIAAAABAAAAHHN0c3oAAAAA
        AAAAAAAAAAIAAAFXAAAAEAAAABRzdGNvAAAAAAAAAAEAAAAwAAAAYnVkdGEAAABabWV0YQAAAAAAAAAhaGRscgAAAAAAAAAAbWRpcmFwcGwAAAAA
        AAAAAAAAAAAtaWxzdAAAACWpdG9vAAAAHWRhdGEAAAABAAAAAExhdmY2My4xNi4xMDA=
        """
        guard let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else { fatalError("Invalid fixture movie") }
        return data
    }()
}
