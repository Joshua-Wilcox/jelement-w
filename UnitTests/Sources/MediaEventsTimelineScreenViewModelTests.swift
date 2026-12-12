//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import MatrixRustSDK
import Testing

struct MediaEventsTimelineScreenViewModelTests {
    @Test("Changing the screen mode switches between the media and files timelines")
    func screenMode() {
        let mediaTimelineViewModel = makeTimelineViewModel(timelineController: makeTimelineController(allowedGalleryItemTypes: [.image, .video]))
        let filesTimelineViewModel = makeTimelineViewModel(timelineController: makeTimelineController(allowedGalleryItemTypes: [.file, .audio]))
        
        let viewModel = MediaEventsTimelineScreenViewModel(mediaTimelineViewModel: mediaTimelineViewModel,
                                                           filesTimelineViewModel: filesTimelineViewModel,
                                                           mediaProvider: MediaProviderMock(.init()),
                                                           userIndicatorController: UserIndicatorControllerMock(),
                                                           appMediator: AppMediatorMock(.init()))
        let context = viewModel.context
        
        mediaTimelineViewModel.state.hideTimelineMedia = true
        filesTimelineViewModel.state.hideTimelineMedia = false
        #expect(context.viewState.hideTimelineMedia)
        
        // Initially the media timeline is active, showing only images and videos.
        #expect(context.viewState.screenMode == .media)
        #expect(context.viewState.activeTimelineContext === mediaTimelineViewModel.context)
        #expect(allItemsMatchScreenMode(.media, groups: context.viewState.groups))
        
        // When switching the mode, the files timeline becomes active,
        // showing only files, audio and voice messages.
        context.send(viewAction: .changeScreenMode(.files))
        
        #expect(!context.viewState.hideTimelineMedia)
        #expect(context.viewState.screenMode == .files)
        #expect(context.viewState.activeTimelineContext === filesTimelineViewModel.context)
        #expect(allItemsMatchScreenMode(.files, groups: context.viewState.groups))
        
        filesTimelineViewModel.state.hideTimelineMedia = true
        #expect(context.viewState.hideTimelineMedia)
        mediaTimelineViewModel.state.hideTimelineMedia = false
        #expect(context.viewState.hideTimelineMedia)
        
        // And switching back restores the media timeline.
        context.send(viewAction: .changeScreenMode(.media))
        #expect(!context.viewState.hideTimelineMedia)
        
        #expect(context.viewState.screenMode == .media)
        #expect(context.viewState.activeTimelineContext === mediaTimelineViewModel.context)
        #expect(allItemsMatchScreenMode(.media, groups: context.viewState.groups))
    }
    
    @Test("The loading indicator stays visible until the start of the timeline is reached")
    func backPaginationIndicator() async throws {
        let timelineController = makeTimelineController(allowedGalleryItemTypes: [.image, .video])
        let mediaTimelineViewModel = makeTimelineViewModel(timelineController: timelineController)
        let filesTimelineViewModel = makeTimelineViewModel(timelineController: makeTimelineController(allowedGalleryItemTypes: [.file, .audio]))
        
        let viewModel = MediaEventsTimelineScreenViewModel(mediaTimelineViewModel: mediaTimelineViewModel,
                                                           filesTimelineViewModel: filesTimelineViewModel,
                                                           mediaProvider: MediaProviderMock(.init()),
                                                           userIndicatorController: UserIndicatorControllerMock(),
                                                           appMediator: AppMediatorMock(.init()))
        let context = viewModel.context
        
        // Given a timeline that is loading a page of older items.
        try await updateBackwardPaginationState(.paginating, of: timelineController, observedBy: mediaTimelineViewModel)
        #expect(context.viewState.canBackPaginate)
        
        // When the page has loaded but there are still older items to load.
        try await updateBackwardPaginationState(.idle, of: timelineController, observedBy: mediaTimelineViewModel)
        
        // Then the loading indicator should remain visible.
        #expect(context.viewState.canBackPaginate)
        
        // When the start of the timeline is reached.
        try await updateBackwardPaginationState(.endReached, of: timelineController, observedBy: mediaTimelineViewModel)
        
        // Then the loading indicator should be hidden.
        #expect(!context.viewState.canBackPaginate)
    }
    
    @Test("Private-only media follows room visibility changes while the gallery is open")
    func privateOnly() async throws {
        let room = JoinedRoomProxyMock(.init(joinRule: .public))
        let info = CurrentValueSubject<RoomInfoProxyProtocol, Never>(room.infoPublisher.value)
        room.infoPublisher = info.asCurrentValuePublisher()
        let client = ClientProxyMock(.init(timelineMediaVisibility: .privateOnly))
        let timeline = TimelineViewModel(roomProxy: room,
                                         timelineController: makeTimelineController(allowedGalleryItemTypes: [.video]),
                                         userSession: UserSessionMock(.init(clientProxy: client)),
                                         mediaPlayerProvider: MediaPlayerProviderMock(),
                                         userIndicatorController: UserIndicatorControllerMock(),
                                         appMediator: AppMediatorMock(.init()),
                                         analyticsService: AnalyticsServiceMock(.init()),
                                         emojiProvider: EmojiProvider(userSettings: .mock()),
                                         linkMetadataProvider: LinkMetadataProvider(),
                                         timelineControllerFactory: TimelineControllerFactoryMock(.init()))
        let viewModel = MediaEventsTimelineScreenViewModel(mediaTimelineViewModel: timeline,
                                                           filesTimelineViewModel: makeTimelineViewModel(timelineController: makeTimelineController(allowedGalleryItemTypes: [.file])),
                                                           mediaProvider: MediaProviderMock(.init()),
                                                           userIndicatorController: UserIndicatorControllerMock(),
                                                           appMediator: AppMediatorMock(.init()))
        let context = viewModel.context
        #expect(context.viewState.hideTimelineMedia)
        let revealed = deferFulfillment(context.observe(\.viewState.hideTimelineMedia)) { !$0 }
        info.send(RoomInfoProxyMock(.init(id: room.id, joinRule: .invite)))
        try await revealed.fulfill()
        #expect(!context.viewState.hideTimelineMedia)
    }
    
    @Test("Grouped videos retain separate sources and durations in shared media")
    func groupedVideos() {
        let first = VideoRoomTimelineItemContent(filename: "a.mp4", videoInfo: .mockVideo(duration: 4), thumbnailInfo: nil)
        let second = VideoRoomTimelineItemContent(filename: "b.mp4",
                                                  videoInfo: .init(source: ImageInfoProxy.mockImage.source.underlyingSource, duration: 12,
                                                                   width: nil, height: nil, mimeType: "video/mp4", fileSize: nil),
                                                  thumbnailInfo: .mockThumbnail)
        let gallery = VideoPosterSmokeFixture.gallery(first, second)
        let controller = TimelineControllerMock(.init(timelineKind: .media(.mediaFilesScreen),
                                                      timelineItems: [TimelineFixtures.separator, gallery],
                                                      allowedGalleryItemTypes: [.video]))
        let viewModel = MediaEventsTimelineScreenViewModel(mediaTimelineViewModel: makeTimelineViewModel(timelineController: controller),
                                                           filesTimelineViewModel: makeTimelineViewModel(timelineController: makeTimelineController(allowedGalleryItemTypes: [.file])),
                                                           mediaProvider: MediaProviderMock(.init()),
                                                           userIndicatorController: UserIndicatorControllerMock(),
                                                           appMediator: AppMediatorMock(.init()))
        let videos = viewModel.context.viewState.groups.flatMap(\.items).compactMap { item -> VideoRoomTimelineItem? in
            guard case .video(let video) = item.type else { return nil }
            return video
        }
        #expect(Set(videos.map(\.id)).count == 2)
        #expect(Set(videos.map(\.content)) == [first, second])
    }
    
    // MARK: - Helpers
    
    // Both timelines are given the same mixed chunk of items, filtered as they are in the app, so that
    // the filtering of the items is what's under test.
    private func makeTimelineController(allowedGalleryItemTypes: [TimelineAllowedGalleryItemType]) -> TimelineControllerMock {
        TimelineControllerMock(.init(timelineKind: .media(.mediaFilesScreen),
                                     timelineItems: [TimelineFixtures.separator] + TimelineFixtures.mediaChunk,
                                     allowedGalleryItemTypes: allowedGalleryItemTypes))
    }
    
    private func makeTimelineViewModel(timelineController: TimelineControllerMock) -> TimelineViewModel {
        TimelineViewModel.mock(timelineKind: .media(.mediaFilesScreen), timelineController: timelineController)
    }
    
    private func updateBackwardPaginationState(_ backward: PaginationState,
                                               of timelineController: TimelineControllerMock,
                                               observedBy timelineViewModel: TimelineViewModel) async throws {
        let deferred = deferFulfillment(timelineViewModel.context.$viewState) { $0.timelineState.paginationState.backward == backward }
        timelineController.update(paginationState: .init(backward: backward, forward: .endReached))
        try await deferred.fulfill()
    }
    
    private func allItemsMatchScreenMode(_ screenMode: MediaEventsTimelineScreenMode, groups: [MediaEventsTimelineGroup]) -> Bool {
        let items = groups.flatMap(\.items)
        guard !items.isEmpty else { return false }
        
        return items.allSatisfy { item in
            switch item.type {
            case .image, .video: screenMode == .media
            case .audio, .file, .voice: screenMode == .files
            default: false
            }
        }
    }
}
