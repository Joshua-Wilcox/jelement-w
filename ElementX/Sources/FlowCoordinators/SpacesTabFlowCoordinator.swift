//
// Copyright 2025 Element Creations Ltd.
// Copyright 2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import SwiftState

enum SpacesTabFlowCoordinatorAction {
    case showInbox(InboxDestination)
    case label(InboxLabelRequest)
    case showSettings
    case verifyUser(userID: String)
}

class SpacesTabFlowCoordinator: FlowCoordinatorProtocol {
    private let userSession: UserSessionProtocol
    
    private var flowParameters: CommonFlowParameters
    private let navigationSplitCoordinator: NavigationSplitCoordinator
    private let sidebarNavigationStackCoordinator: NavigationStackCoordinator
    private let detailNavigationStackCoordinator: NavigationStackCoordinator
    
    // periphery:ignore - retaining purpose
    private var spaceSubscription: AnyCancellable?
    private var spaceFlowCoordinator: SpaceFlowCoordinator?
    // periphery:ignore - retaining purpose
    private var startChatFlowCoordinator: StartChatFlowCoordinator?
    
    enum State: StateType {
        /// The state machine hasn't started.
        case initial
        /// The root screen for this flow.
        case menu
        case spacesScreen(selectedSpaceID: String?)
        /// The create space flow is currently being presented
        case createSpaceFlow
    }
    
    enum Event: EventType {
        /// The flow is being started.
        case start
        case openSpaces
        case dismissedSpaces
        /// Request presentation for a particular space.
        ///
        /// The space's `SpaceRoomListProxyProtocol` must be provided in the `userInfo`.
        case selectSpace
        /// The space screen has been dismissed.
        case deselectSpace
        /// Start the create a new space flow
        case startCreateSpaceFlow
        /// Create space has finished
        case dismissedCreateSpaceFlow
    }
    
    private let stateMachine: StateMachine<State, Event>
    private var cancellables: Set<AnyCancellable> = []
    
    private let inboxSelectionPublisher: CurrentValuePublisher<SavedInboxFilters?, Never>
    private let selectedSpaceSubject = CurrentValueSubject<String?, Never>(nil)
    
    private let actionsSubject: PassthroughSubject<SpacesTabFlowCoordinatorAction, Never> = .init()
    var actionsPublisher: AnyPublisher<SpacesTabFlowCoordinatorAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(navigationSplitCoordinator: NavigationSplitCoordinator,
         inboxSelectionPublisher: CurrentValuePublisher<SavedInboxFilters?, Never>,
         flowParameters: CommonFlowParameters) {
        self.inboxSelectionPublisher = inboxSelectionPublisher
        userSession = flowParameters.userSession
        self.navigationSplitCoordinator = navigationSplitCoordinator
        self.flowParameters = flowParameters
        
        sidebarNavigationStackCoordinator = NavigationStackCoordinator(navigationSplitCoordinator: navigationSplitCoordinator)
        detailNavigationStackCoordinator = NavigationStackCoordinator(navigationSplitCoordinator: navigationSplitCoordinator)
        
        navigationSplitCoordinator.setSidebarCoordinator(sidebarNavigationStackCoordinator)
        
        stateMachine = .init(state: .initial)
        configureStateMachine()
    }
    
    func start(animated: Bool) {
        stateMachine.tryEvent(.start)
    }
    
    func handleAppRoute(_ appRoute: AppRoute, animated: Bool) {
        // There aren't any routes to this screen yet, so clear the stacks.
        clearRoute(animated: animated)
    }
    
    func clearRoute(animated: Bool) {
        switch stateMachine.state {
        case .initial, .menu, .spacesScreen:
            break
        case .createSpaceFlow:
            navigationSplitCoordinator.setSheetCoordinator(nil)
            clearRoute(animated: animated)
        }
    }
    
    // MARK: - Private
    
    private func configureStateMachine() {
        configureMenuRoutes()
        
        stateMachine.addRouteMapping { event, fromState, userInfo in
            guard event == .selectSpace, case .spacesScreen = fromState else { return nil }
            guard let spaceRoomListProxy = userInfo as? SpaceRoomListProxyProtocol else { fatalError("A space proxy must be provided.") }
            return .spacesScreen(selectedSpaceID: spaceRoomListProxy.id)
        } handler: { [weak self] context in
            guard let self, let spaceRoomListProxy = context.userInfo as? SpaceRoomListProxyProtocol else { return }
            startSpaceFlow(spaceRoomListProxy: spaceRoomListProxy)
        }
        
        stateMachine.addRouteMapping { event, fromState, _ in
            guard event == .deselectSpace, case .spacesScreen(.some) = fromState else { return nil }
            return .spacesScreen(selectedSpaceID: nil)
        } handler: { [weak self] _ in
            guard let self else { return }
            clearSpace()
        }
        
        stateMachine.addRouteMapping { event, fromState, _ in
            guard event == .startCreateSpaceFlow, case .spacesScreen = fromState else { return nil }
            return .createSpaceFlow
        } handler: { [weak self] _ in
            self?.startCreateSpaceFlow()
        }
        
        stateMachine.addRouteMapping { event, fromState, userInfo in
            guard event == .dismissedCreateSpaceFlow, case .createSpaceFlow = fromState else { return nil }
            return .spacesScreen(selectedSpaceID: (userInfo as? SpaceRoomListProxyProtocol)?.id)
        } handler: { [weak self] context in
            guard let self else { return }
            startChatFlowCoordinator = nil
            if let spaceRoomListProxy = context.userInfo as? SpaceRoomListProxyProtocol {
                startSpaceFlow(spaceRoomListProxy: spaceRoomListProxy)
            }
        }
        
        stateMachine.addErrorHandler { context in
            fatalError("Unexpected transition: \(context)")
        }
    }
    
    private func configureMenuRoutes() {
        stateMachine.addRoutes(event: .start, transitions: [.initial => .menu]) { [weak self] _ in
            self?.presentMenu()
        }
        stateMachine.addRouteMapping { event, fromState, _ in
            guard event == .dismissedSpaces, case .spacesScreen = fromState else { return nil }
            return .menu
        } handler: { [weak self] _ in
            guard let self else { return }
            clearSpace()
        }
        stateMachine.addRoutes(event: .openSpaces, transitions: [.menu => .spacesScreen(selectedSpaceID: nil)]) { [weak self] _ in
            self?.presentSpacesScreen()
        }
    }
    
    private func presentMenu() {
        let coordinator = InboxMenuScreenCoordinator(parameters: .init(labels: userSession.inboxLabels,
                                                                       supportsArchive: userSession.clientProxy.beeperInbox != nil,
                                                                       appSettings: userSession.userSettings.app,
                                                                       networks: userSession.inboxNetworks,
                                                                       selectionPublisher: inboxSelectionPublisher))
        coordinator.actionsPublisher.sink { [weak self] action in
            guard let self else { return }
            switch action {
            case .label(let request): actionsSubject.send(.label(request))
            case .show(let destination): actionsSubject.send(.showInbox(destination))
            case .settings: actionsSubject.send(.showSettings)
            case .spaces: stateMachine.tryEvent(.openSpaces)
            }
        }
        .store(in: &cancellables)
        sidebarNavigationStackCoordinator.setRootCoordinator(coordinator)
    }
    
    private func presentSpacesScreen() {
        let parameters = SpacesScreenCoordinatorParameters(userSession: userSession,
                                                           selectedSpacePublisher: selectedSpaceSubject.asCurrentValuePublisher(),
                                                           userIndicatorController: flowParameters.userIndicatorController)
        let coordinator = SpacesScreenCoordinator(parameters: parameters)
        coordinator.actionsPublisher
            .sink { [weak self] action in
                guard let self else { return }
                switch action {
                case .selectSpace(let spaceRoomListProxy):
                    stateMachine.tryEvent(.selectSpace, userInfo: spaceRoomListProxy)
                case .showSettings:
                    actionsSubject.send(.showSettings)
                case .showCreateSpace:
                    stateMachine.tryEvent(.startCreateSpaceFlow)
                }
            }
            .store(in: &cancellables)
        
        sidebarNavigationStackCoordinator.push(coordinator) { [weak self] in
            self?.stateMachine.tryEvent(.dismissedSpaces)
        }
    }
    
    private func clearSpace() {
        // Clearing detail synchronously finishes its root. Disconnect before that callback can re-enter the state machine.
        spaceSubscription = nil
        spaceFlowCoordinator = nil
        navigationSplitCoordinator.setDetailCoordinator(nil)
        selectedSpaceSubject.send(nil)
    }
    
    private func startSpaceFlow(spaceRoomListProxy: SpaceRoomListProxyProtocol) {
        let coordinator = SpaceFlowCoordinator(entryPoint: .space(spaceRoomListProxy),
                                               spaceServiceProxy: userSession.clientProxy.spaceService,
                                               isChildFlow: false,
                                               navigationStackCoordinator: detailNavigationStackCoordinator,
                                               flowParameters: flowParameters)
        
        spaceSubscription = coordinator.actionsPublisher
            .sink { [weak self] action in
                guard let self else { return }
                
                switch action {
                case .verifyUser(let userID):
                    actionsSubject.send(.verifyUser(userID: userID))
                case .finished:
                    stateMachine.tryEvent(.deselectSpace)
                }
            }
        
        spaceFlowCoordinator = coordinator
        
        if navigationSplitCoordinator.detailCoordinator !== detailNavigationStackCoordinator {
            navigationSplitCoordinator.setDetailCoordinator(detailNavigationStackCoordinator)
        }
        
        coordinator.start()
        selectedSpaceSubject.send(spaceRoomListProxy.id)
    }
    
    private func startCreateSpaceFlow() {
        let coordinator = NavigationStackCoordinator()
        let flowCoordinator = StartChatFlowCoordinator(entryPoint: .createSpace,
                                                       userDiscoveryService: UserDiscoveryService(clientProxy: flowParameters.userSession.clientProxy),
                                                       navigationStackCoordinator: coordinator,
                                                       flowParameters: flowParameters)
        
        var spaceRoomListProxy: SpaceRoomListProxyProtocol?
        flowCoordinator.actionsPublisher
            .sink { [weak self] action in
                guard let self else { return }
                switch action {
                case .finished(let result):
                    switch result {
                    case .space(let value):
                        spaceRoomListProxy = value
                    case .room, .cancelled:
                        break
                    }
                    navigationSplitCoordinator.setSheetCoordinator(nil)
                case .showRoomDirectory:
                    fatalError("Not handled here")
                }
            }
            .store(in: &cancellables)
        
        navigationSplitCoordinator.setSheetCoordinator(coordinator) { [weak self] in
            self?.stateMachine.tryEvent(.dismissedCreateSpaceFlow, userInfo: spaceRoomListProxy)
        }
        
        flowCoordinator.start(animated: true)
        startChatFlowCoordinator = flowCoordinator
    }
}
