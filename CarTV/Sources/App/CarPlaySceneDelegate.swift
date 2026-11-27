import Foundation
import CarPlay
import UIKit
import Combine
import ReplayKit

/// Drives the CarPlay scene.
///
/// CarPlay renders **templates only**: no public header in `CarPlay.framework` exposes
/// `UIViewController`, so there is no supported way to put a custom view on the car
/// screen. The whole car UI is therefore built from `CPListTemplate`s, and playback is
/// driven through `PlaybackManager` plus the system now-playing template.
///
/// The car's screen is a tab bar with three tabs — Home, Favorites, and Cast.
/// The templates live in `CarPlayTemplates`; this delegate owns them, keeps them in
/// step with the app's state and carries out what a row asks for.
///
/// This delegate must never touch `CPWindow.rootViewController` — CarPlay owns that
/// window and its template stack.
public final class CarPlaySceneDelegate: UIResponder,
    CPTemplateApplicationSceneDelegate,
    CPTabBarTemplateDelegate,
    CPSearchTemplateDelegate,
    CPSessionConfigurationDelegate,
    CarPlayTabActions {

    public static private(set) var shared: CarPlaySceneDelegate?
    private var interfaceController: CPInterfaceController?
    public var carWindow: CPWindow?
    private var sessionConfiguration: CPSessionConfiguration?
    private var cancellables = Set<AnyCancellable>()

    private var tabBarTemplate: CPTabBarTemplate?
    private var homeTemplate: CPListTemplate?
    private var favoritesTemplate: CPListTemplate?
    private var castTemplate: CPListTemplate?
    private var mirrorTemplate: CPListTemplate?
    private var searchTemplate: CPSearchTemplate?
    private var lastObservedShareState: ScreenShareState = .idle

    // MARK: - Scene connection

    public func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController,
        to window: CPWindow
    ) {
        carPlaybackLog.info("DRIVEPLAY CarPlay templateApplicationScene didConnect (with window)")
        connect(interfaceController: interfaceController, window: window)
    }

    public func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        let win = templateApplicationScene.carWindow
        carPlaybackLog.info("DRIVEPLAY CarPlay templateApplicationScene didConnect (no window)")
        connect(interfaceController: interfaceController, window: win)
    }

    public func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController,
        from window: CPWindow
    ) {
        carPlaybackLog.info("DRIVEPLAY CarPlay templateApplicationScene didDisconnect (from window)")
        disconnect()
    }

    public func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        carPlaybackLog.info("DRIVEPLAY CarPlay templateApplicationScene didDisconnect")
        disconnect()
    }

    private func connect(interfaceController: CPInterfaceController, window: CPWindow?) {
        carPlaybackLog.info("DRIVEPLAY CarPlay scene connected successfully")
        NSLog("DRIVEPLAY CarPlay scene connected")
        Self.shared = self
        self.interfaceController = interfaceController
        self.carWindow = window
        window?.overrideUserInterfaceStyle = .dark

        // NOTE: CPWindow.rootViewController is ONLY available to navigation apps
        // (com.apple.developer.carplay-maps). With carplay-audio / carplay-video
        // the system calls the no-window didConnect variant; assigning
        // rootViewController here has no effect on a real device.
        // The correct pixel-rendering path for our entitlement is either:
        //   (a) CPNowPlayingTemplate + CPPlaybackConfiguration(.video) — HLS path
        //   (b) UIWindowSceneSessionRoleExternalDisplay → ExternalDisplaySceneDelegate
        // Both are preserved below; the HLS path remains the default.

        // The artwork has to be drawn for the **car's** screen — its scale is
        // not the phone's.
        CarPlayArtwork.displayScale = interfaceController.carTraitCollection.displayScale

        // Log CPSessionConfiguration.supportsVideoPlayback at CarPlay connect.
        let sessionConfig = CPSessionConfiguration(delegate: self)
        self.sessionConfiguration = sessionConfig
        if #available(iOS 26.4, *) {
            let videoSupported = sessionConfig.supportsVideoPlayback
            carPlaybackLog.info("DRIVEPLAY [CarPlay connect] CPSessionConfiguration.supportsVideoPlayback = \(videoSupported) (entitled=\(Self.isEntitledToVideo))")
            NSLog("DRIVEPLAY [CarPlay connect] CPSessionConfiguration.supportsVideoPlayback = %@ (entitled=%@)",
                  videoSupported ? "true" : "false",
                  Self.isEntitledToVideo ? "true" : "false")
        } else {
            carPlaybackLog.info("DRIVEPLAY [CarPlay connect] CPSessionConfiguration.supportsVideoPlayback = unavailable (iOS < 26.4)")
            NSLog("DRIVEPLAY [CarPlay connect] CPSessionConfiguration.supportsVideoPlayback = unavailable (iOS < 26.4)")
        }

        let store = PlaylistStore.shared
        let built = Date()
        let home = Self.makeTemplate(tab: .home,
                                     sections: CarPlayTemplates.homeSections(groups: store.allGroups,
                                                                          channels: store.channels,
                                                                          owner: self,
                                                                          prefersVideo: Self.isEntitledToVideo))
        let favorites = Self.makeTemplate(tab: .favorites,
                                          sections: CarPlayTemplates.favoritesSections(channels: store.favoriteChannels,
                                                                                     owner: self,
                                                                                     prefersVideo: Self.isEntitledToVideo))
        let cast = Self.makeTemplate(tab: .cast,
                                     sections: CarPlayTemplates.castSections(state: currentCastState(),
                                                                           owner: self,
                                                                           prefersVideo: Self.isEntitledToVideo))
        let mirror = Self.makeTemplate(tab: .mirror,
                                       sections: CarPlayTemplates.mirrorSections(state: currentCastState(),
                                                                                 owner: self,
                                                                                 prefersVideo: Self.isEntitledToVideo))
        NSLog("DRIVEPLAY car screen: scale %.2f, card %.0fx%.0f, row %.0fx%.0f, " +
              "car allows %d items in %d sections; built in %.0f ms",
              CarPlayArtwork.displayScale,
              CarPlayArtwork.cardSize.width, CarPlayArtwork.cardSize.height,
              CarPlayArtwork.rowSize.width, CarPlayArtwork.rowSize.height,
              CPListTemplate.maximumItemCount, CPListTemplate.maximumSectionCount,
              Date().timeIntervalSince(built) * 1000)

        home.leadingNavigationBarButtons = [
            CPBarButton(title: "Search", handler: { [weak self] _ in self?.pushChannelSearch() })
        ]
        if let magImage = UIImage(systemName: "magnifyingglass") {
            home.trailingNavigationBarButtons = [
                CPBarButton(image: magImage, handler: { [weak self] _ in self?.pushChannelSearch() })
            ]
        }
        home.emptyViewTitleVariants = ["No channels"]
        home.emptyViewSubtitleVariants = ["Add a playlist source in the DrivePlay app"]
        favorites.emptyViewTitleVariants = ["No favorites yet"]
        favorites.emptyViewSubtitleVariants = ["Add a favorite on the phone — it appears here at once"]

        mirror.emptyViewTitleVariants = ["Screen Mirroring Ready"]
        mirror.emptyViewSubtitleVariants = ["Start Broadcast from DrivePlay on iPhone"]

        self.homeTemplate = home
        self.favoritesTemplate = favorites
        self.castTemplate = cast
        self.mirrorTemplate = mirror

        let bar = Self.makeTabBar([home, favorites, cast, mirror])
        bar.delegate = self
        tabBarTemplate = bar

        interfaceController.setRootTemplate(bar, animated: false) { success, error in
            if !success {
                NSLog("DRIVEPLAY setRootTemplate failed: %@", String(describing: error))
            }
        }

        observeState()

        // A car is there. The picture can go to it — and the button on the
        // phone stops asking the user to pick a route, because there is
        // nothing left to pick.
        PlaybackManager.shared.isCarConnected = true

        // A picture that is **already on the car's display** stays there: the
        // phone stops drawing it, so it is not shown twice. A picture that is
        // still on the phone stays on the phone — it moves when the user says
        // so, not because the car happened to connect.
        if PlaybackManager.shared.isPlayingOnCar {
            PlaybackManager.shared.handOffToCar()
        }
    }

    private func disconnect() {
        NSLog("DRIVEPLAY CarPlay scene disconnected")
        if Self.shared === self { Self.shared = nil }
        cancellables.removeAll()
        sessionConfiguration = nil
        // There is no car any more: the picture cannot go there, so the button
        // on the phone falls back to the system's list of displays — and a
        // picture that was on the car's display comes back to the phone.
        PlaybackManager.shared.carDisconnected()
        // Nobody is left to watch the stream.
        ScreenShareService.shared.stop()
        ScreenShareService.shared.stopRelay()
        interfaceController = nil
        carWindow = nil
        tabBarTemplate = nil
        homeTemplate = nil
        favoritesTemplate = nil
        castTemplate = nil
        mirrorTemplate = nil
        searchTemplate = nil
        lastObservedShareState = .idle
    }

    // MARK: - The tabs

    /// A tab's template — the title and the icon the tab bar shows.
    static func makeTemplate(tab: CarPlayTab, sections: [CPListSection]) -> CPListTemplate {
        let template = CPListTemplate(title: tab.rawValue, sections: sections)
        template.tabTitle = tab.rawValue
        template.tabImage = tab.image
        return template
    }

    /// The tab bar — the four tabs, all of them **lists**.
    ///
    /// The parameter type is the pin: `CPTabBarTemplate(templates:)` raises an
    /// `NSException` when one of its templates is a search template (the
    /// browser's address bar used to be one, and the app died at every scene
    /// connect), so the tab bar takes lists only. The compiler refuses
    /// anything else.
    static func makeTabBar(_ templates: [CPListTemplate]) -> CPTabBarTemplate {
        CPTabBarTemplate(templates: templates)
    }

    private func observeState() {
        // The catalogue changes whenever a source is added or a favourite is toggled.
        PlaylistStore.shared.$channels
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshCatalogue() }
            .store(in: &cancellables)

        // The picture and the playback change on their own.
        PlaybackManager.shared.$isPlayingOnCar
            .combineLatest(PlaybackManager.shared.$isPlaying)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshCast() }
            .store(in: &cancellables)

        // A player that comes or goes changes what the Cast tab may offer:
        // the picture rows need one.
        PlaybackManager.shared.$player
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshCast() }
            .store(in: &cancellables)

        // The share has a state of its own: refresh Cast & Mirror templates and
        // automatically redirect CarPlay to the dedicated Mirror screen when active.
        ScreenShareService.shared.$state
            .combineLatest(ScreenShareService.shared.$playlistURL)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newState, _ in
                guard let self else { return }
                let previous = self.lastObservedShareState
                self.lastObservedShareState = newState
                self.refreshCast()
                self.refreshMirror()
                if Self.shouldRedirectToMirroring(from: previous, to: newState) {
                    self.redirectToMirroringScreen()
                } else if previous == .sharing && newState == .idle {
                    self.returnToMirrorTabIfAtNowPlaying()
                }
            }
            .store(in: &cancellables)
    }

    /// The catalogue and the favourites are one thing: they come from the same
    /// list, so both tabs are rebuilt together.
    private func refreshCatalogue() {
        // The search rows carry the names the catalogue had — a channel that
        // was renamed has to be found under its new name.
        searchRows.removeAll()
        searchRowOrder.removeAll()

        let store = PlaylistStore.shared
        homeTemplate?.updateSections(CarPlayTemplates.homeSections(groups: store.allGroups,
                                                                   channels: store.channels,
                                                                   owner: self,
                                                                   prefersVideo: Self.isEntitledToVideo))
        favoritesTemplate?.updateSections(CarPlayTemplates.favoritesSections(channels: store.favoriteChannels,
                                                                            owner: self,
                                                                            prefersVideo: Self.isEntitledToVideo))
    }

    private func refreshCast() {
        castTemplate?.updateSections(CarPlayTemplates.castSections(state: currentCastState(),
                                                                  owner: self,
                                                                  prefersVideo: Self.isEntitledToVideo))
    }

    private func refreshMirror() {
        mirrorTemplate?.updateSections(CarPlayTemplates.mirrorSections(state: currentCastState(),
                                                                      owner: self,
                                                                      prefersVideo: Self.isEntitledToVideo))
    }

    /// True when screen sharing just started and CarPlay should redirect
    /// automatically onto the dedicated Mirroring screen.
    static func shouldRedirectToMirroring(from previous: ScreenShareState, to current: ScreenShareState) -> Bool {
        previous != .sharing && current == .sharing
    }

    /// Automatically switches CarPlay onto the dedicated Mirror tab and pushes
    /// the CarPlay video/Now Playing surface as soon as mirroring begins.
    func redirectToMirroringScreen() {
        if let mirrorTemplate, let tabBarTemplate {
            if #available(iOS 17.0, *) {
                tabBarTemplate.select(mirrorTemplate)
            }
        }
        Self.prepareNowPlaying()
        guard let controller = interfaceController else { return }

        let pushNowPlaying: () -> Void = { [weak controller] in
            guard let controller else { return }
            let alreadyShowingNowPlaying = controller.templates.contains { $0 === CPNowPlayingTemplate.shared }
            guard !alreadyShowingNowPlaying else { return }
            controller.pushTemplate(CPNowPlayingTemplate.shared, animated: true) { success, error in
                if !success {
                    NSLog("DRIVEPLAY auto-push Mirror NowPlaying failed: %@", String(describing: error))
                }
            }
        }

        if controller.templates.count > 1 {
            controller.popToRootTemplate(animated: false) { _, error in
                if let error {
                    NSLog("DRIVEPLAY popToRoot for mirror redirect failed: %@", error.localizedDescription)
                }
                pushNowPlaying()
            }
        } else {
            pushNowPlaying()
        }
    }

    private func returnToMirrorTabIfAtNowPlaying() {
        guard let controller = interfaceController else { return }
        if controller.topTemplate === CPNowPlayingTemplate.shared, controller.templates.count > 1 {
            controller.popToRootTemplate(animated: true) { _, error in
                if let error {
                    NSLog("DRIVEPLAY pop from ended mirror failed: %@", error.localizedDescription)
                }
            }
        }
    }

    /// The state the Cast tab shows — read from the app, not guessed.
    private func currentCastState() -> CarPlayCastState {
        let playback = PlaybackManager.shared
        let share = ScreenShareService.shared
        return CarPlayCastState(
            pictureOnCar: playback.isPlayingOnCar,
            isPlaying: playback.isPlaying,
            hasPlayer: playback.player != nil,
            share: share.state,
            shareURL: share.networkPlaylistURL?.absoluteString ?? share.playlistURL?.absoluteString
        )
    }

    /// The tab the user picked is brought up to date.
    public func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        if selectedTemplate === homeTemplate {
            refreshCatalogue()
        } else if selectedTemplate === favoritesTemplate {
            refreshCatalogue()
        } else if selectedTemplate === castTemplate {
            refreshCast()
        } else if selectedTemplate === mirrorTemplate {
            refreshMirror()
        }
    }

    // MARK: - What a row asks for

    func play(channel: Channel) {
        // `.hidden`: the car owns the UI, so the handset shows no player chrome.
        PlaybackManager.shared.play(channel: channel, presentation: .hidden)
        Self.prepareNowPlaying()
    }

    func pushChannels(title: String, channels: [Channel]) {
        let template = CarPlayTemplates.channelList(title: title,
                                                   channels: channels,
                                                   owner: self,
                                                   prefersVideo: Self.isEntitledToVideo)
        // Every template call carries a completion handler: CarPlay throws an
        // `NSException` when a template call fails and no handler was given, and an
        // uncaught ObjC exception takes the app down.
        interfaceController?.pushTemplate(template, animated: true) { success, error in
            if !success {
                NSLog("DRIVEPLAY push channel list failed: %@", String(describing: error))
            }
        }
    }

    /// The categories the Home tab had no room for — the rest of the
    /// catalogue, with the count each of them really has.
    func pushCategories(title: String, categories: [ChannelGroup]) {
        let template = CarPlayTemplates.categoryList(title: title, categories: categories, owner: self)
        interfaceController?.pushTemplate(template, animated: true) { success, error in
            if !success {
                NSLog("DRIVEPLAY push category list failed: %@", String(describing: error))
            }
        }
    }

    /// The Home tab's search — a search for a channel.
    ///
    /// It used to be **presented**, and that could never work: `presentTemplate`
    /// accepts an action sheet, an alert and voice control — nothing else — so
    /// the presentation failed every time and the Search button did nothing
    /// at all. A search template is **pushed** onto the stack instead, the
    /// same way the browser's address bar is.
    func pushChannelSearch() {
        guard let controller = interfaceController else { return }
        let template = CPSearchTemplate()
        template.delegate = self
        searchTemplate = template
        controller.pushTemplate(template, animated: true) { success, error in
            if !success {
                NSLog("DRIVEPLAY push the channel search failed: %@", String(describing: error))
            }
        }
    }

    // MARK: - Navigation

    /// Goes back one template.
    ///
    /// A search template carries no navigation bar button of its own — it does
    /// not conform to `CPBarButtonProviding` — so the way back is a row of
    /// its own list, or this call.
    private func popTopTemplate(_ what: String = "the template") {
        interfaceController?.popTemplate(animated: true) { success, error in
            if !success {
                NSLog("DRIVEPLAY pop %@ failed: %@", what, String(describing: error))
            }
        }
    }

    /// The picture moves between the phone and the car.
    func togglePicture() {
        if PlaybackManager.shared.isPlayingOnCar {
            PlaybackManager.shared.castToPhone()
        } else {
            PlaybackManager.shared.handOffToCar()
        }
        refreshCast()
    }

    func togglePlayback() {
        PlaybackManager.shared.togglePlayPause()
        refreshCast()
    }

    func startScreenShare() {
        ScreenShareService.shared.startForTheCar()
        Self.prepareNowPlaying()
        refreshCast()
        refreshMirror()
        if ScreenShareService.shared.state == .sharing {
            redirectToMirroringScreen()
        } else if let mirrorTemplate, let tabBarTemplate {
            if #available(iOS 17.0, *) {
                tabBarTemplate.select(mirrorTemplate)
            }
        }
        // Pop the system broadcast picker on the phone so the user just taps
        // "Start Broadcast" — no manual Control Center trip needed.
        CarPlaySceneDelegate.triggerBroadcastPicker()
    }

    /// Programmatically presses the hidden RPSystemBroadcastPickerView button
    /// that is embedded in the Cast screen. Because CarPlay runs in a separate
    /// process, the picker must be shown on the main UIWindowScene, not on the
    /// CPWindow. This is the same mechanism the Cast tab uses when the user
    /// taps the big green "Broadcast iPhone Screen" card on the phone.
    static func triggerBroadcastPicker() {
        DispatchQueue.main.async {
            // Find or create a tiny invisible picker pinned to the key window.
            let tag = 88_421
            let keyWindow = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.session.role == .windowApplication }?
                .windows.first { $0.isKeyWindow }
            guard let window = keyWindow else { return }

            let picker: RPSystemBroadcastPickerView
            if let existing = window.viewWithTag(tag) as? RPSystemBroadcastPickerView {
                picker = existing
            } else {
                picker = RPSystemBroadcastPickerView(frame: CGRect(x: -200, y: -200, width: 1, height: 1))
                picker.tag = tag
                picker.preferredExtension = ScreenShareService.broadcastExtensionIdentifier
                picker.showsMicrophoneButton = false
                picker.alpha = 0.011          // invisible but hittable
                window.addSubview(picker)
            }

            // Simulate a tap on the hidden button — same technique as FullCardBroadcastPickerUIView.
            for sub in picker.subviews {
                if let btn = sub as? UIButton {
                    btn.sendActions(for: .touchUpInside)
                    break
                }
            }
        }
    }

    func stopScreenShare() {
        // The row is the only stop control on the car, so it has to end the
        // picture — stopping the listener alone leaves the share running and
        // the car showing it.
        ScreenShareService.shared.stop()
        ScreenShareService.shared.stopRelay()
        refreshCast()
        refreshMirror()
    }

    // MARK: - Playback signal

    /// The playback signal a row carries.
    ///
    /// `.video` means "present video if available, otherwise show now playing" —
    /// but the system refuses the playback when the app does not carry the
    /// `com.apple.developer.carplay-video` entitlement ("presentation is video
    /// but app does not have the video entitlement"), so the app only asks for
    /// video when this build can have it.
    @available(iOS 26.4, *)
    static func playbackConfiguration(prefersVideo: Bool) -> CPPlaybackConfiguration {
        let presentation: CPPlaybackConfiguration.Presentation = prefersVideo ? .video : .audio
        carPlaybackLog.info("DRIVEPLAY [handoff 4/5] CPPlaybackConfiguration offered: preferredPresentation=\(prefersVideo ? "video" : "audio"), action=play")
        return CPPlaybackConfiguration(
            preferredPresentation: presentation,
            playbackAction: .play,
            elapsedTime: .zero,
            duration: .zero
        )
    }

    // MARK: - CPSessionConfigurationDelegate

    public func sessionConfiguration(_ sessionConfiguration: CPSessionConfiguration,
                                     limitedUserInterfacesChanged limitedUserInterfaces: CPLimitableUserInterface) {
        carPlaybackLog.info("DRIVEPLAY CarPlay limitedUserInterfaces changed: \(limitedUserInterfaces.rawValue)")
    }

    public func sessionConfiguration(_ sessionConfiguration: CPSessionConfiguration,
                                     contentStyleChanged contentStyle: CPContentStyle) {
        carPlaybackLog.info("DRIVEPLAY CarPlay contentStyle changed: \(contentStyle.rawValue)")
    }

    /// True when this build carries the CarPlay video entitlement.
    ///
    /// The capability is Apple-granted and it lives on the app id, so a build
    /// is either signed with it or not — and a build that asks for it cannot be
    /// signed without it. The build says which, through the Info.plist.
    public static var isEntitledToVideo: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "CarPlayCategory") as? String) == "video"
    }

    /// Prepares the now-playing screen — **the system presents it, not the app**.
    ///
    /// The rows carry a `playbackConfiguration`, and CarPlay shows the media
    /// presentation itself when the item is selected ("the style of media
    /// presentation shown after selecting the item"), presenting the shared
    /// now-playing template on the app's behalf. That is also where the video
    /// surface is drawn, so the app must not put a template of its own there.
    ///
    /// Presenting the now-playing template from here was the crash: `presentTemplate`
    /// accepts only action sheets, alerts and voice control, so the presentation
    /// failed — and CarPlay **throws an `NSException` when a template call fails and
    /// no completion handler was given**, which took the app down on every row tap.
    static func prepareNowPlaying() {
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([])
    }

    // MARK: - Channel picker

    /// The channel picker is a **list**, not a grid.
    ///
    /// Only `CPListItem` carries a `playbackConfiguration`, and that is how CarPlay is
    /// told a selection is video. `CPGridButton` has no such property, so a grid of
    /// channels could never ask the system for the video surface.
    static func makeChannelTemplate(group: ChannelGroup,
                                     owner: CarPlayTabActions?,
                                     prefersVideo: Bool = isEntitledToVideo) -> CPListTemplate {
        CarPlayTemplates.channelList(title: group.name,
                                     channels: group.channels,
                                     owner: owner,
                                     prefersVideo: prefersVideo)
    }

    // MARK: - Search

    /// The channel each result of the last search stands for.
    ///
    /// A search result is **not** a list row: CarPlay hands the selection to
    /// `searchTemplate(_:selectedResult:completionHandler:)` and never calls the
    /// row's own handler, so the app has to know what the result was. The row
    /// only carries the channel's name — two channels can share one — so the
    /// result is remembered by the item itself.
    private var searchResults: [ObjectIdentifier: Channel] = [:]

    /// The rows the channel search offers — built **once** and kept.
    ///
    /// The search template is handed a fresh list on **every keystroke**, and a
    /// row that is built again is a row the car has to be given again — with
    /// its picture, drawn at the car's scale. Thirty of those per keystroke
    /// is what took the CarPlay session down.
    ///
    /// The cache is **bounded**: every row holds a picture, and the whole
    /// catalogue would be a hundred megabytes of them.
    private var searchRows: [UUID: CPListItem] = [:]
    /// The rows in the order they were built — the oldest one goes first.
    private var searchRowOrder: [UUID] = []
    /// How many rows the search keeps.
    private static let searchRowCapacity = 60
    /// How many channels the search offers.
    private static let searchResultLimit = 30

    /// The row that takes the user back to the list the search was pushed
    /// from.
    ///
    /// A `CPSearchTemplate` does not conform to `CPBarButtonProviding` — it
    /// cannot carry a navigation bar button — so the way back has to be a row
    /// of the search's own list.
    private var searchBackRow: CPListItem?

    public func searchTemplate(_ searchTemplate: CPSearchTemplate,
                               updatedSearchText searchText: String,
                               completionHandler: @escaping ([CPListItem]) -> Void) {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let channels = PlaylistStore.shared.channels
        let filtered = query.isEmpty ? channels : channels.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.groupTitle.localizedCaseInsensitiveContains(query) ||
            ($0.tvgId?.localizedCaseInsensitiveContains(query) ?? false)
        }

        var results: [ObjectIdentifier: Channel] = [:]
        var items: [CPListItem] = []

        // The way back — the first row, **always**: a search the user cannot
        // get out of is a dead end, and typing must not take the way out
        // away.
        let back = searchBackRow ?? CPListItem(text: "Back to channels",
                                                detailText: nil,
                                                image: UIImage(systemName: "chevron.backward"))
        searchBackRow = back
        items.append(back)

        for channel in filtered.prefix(Self.searchResultLimit) {
            let item = searchRow(for: channel)
            results[ObjectIdentifier(item)] = channel
            items.append(item)
        }
        searchResults = results
        completionHandler(items)
    }

    public func searchTemplate(_ searchTemplate: CPSearchTemplate,
                               selectedResult item: CPListItem,
                               completionHandler: @escaping () -> Void) {
        if let back = searchBackRow, item === back {
            popTopTemplate()
            completionHandler()
            return
        }
        if let channel = searchResults[ObjectIdentifier(item)] {
            play(channel: channel)
        } else {
            NSLog("DRIVEPLAY the selected search result stands for no channel")
        }
        completionHandler()
    }

    @objc public func searchTemplateSearchButtonPressed(_ searchTemplate: CPSearchTemplate) {
        if let firstChannel = searchResults.values.first {
            play(channel: firstChannel)
            popTopTemplate()
        }
    }

    /// The row for a channel — built the first time it is asked for and kept
    /// until the cache is full.
    private func searchRow(for channel: Channel) -> CPListItem {
        if let item = searchRows[channel.id] { return item }
        let item = CarPlayTemplates.channelItem(channel, owner: self, prefersVideo: Self.isEntitledToVideo)
        searchRows[channel.id] = item
        searchRowOrder.append(channel.id)
        if searchRowOrder.count > Self.searchRowCapacity {
            searchRows[searchRowOrder.removeFirst()] = nil
        }
        return item
    }
}
