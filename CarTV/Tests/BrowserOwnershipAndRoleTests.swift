import XCTest
import UIKit
import CarPlay
@testable import CarTV

final class BrowserOwnershipAndRoleTests: XCTestCase {

    @MainActor
    func test_carplay_actions_preserve_handset_tab_selection() {
        let handsetTabs = AppTabSelection.shared
        handsetTabs.tab = .home

        // Verify CarPlay actions do not modify handset tab selection
        let sceneDelegate = CarPlaySceneDelegate()
        sceneDelegate.togglePlayback()
        XCTAssertEqual(handsetTabs.tab, .home, "CarPlay playback toggle must not alter handset active tab")

        sceneDelegate.togglePicture()
        XCTAssertEqual(handsetTabs.tab, .home, "CarPlay picture toggle must not alter handset active tab")

        handsetTabs.tab = .vault
        let missing = URL(fileURLWithPath: "/tmp/driveplay-no-such-stream.m3u8")
        let channel = Channel(name: "Test", streamURL: missing, groupTitle: "News")
        sceneDelegate.play(channel: channel)
        XCTAssertEqual(handsetTabs.tab, .vault, "CarPlay video stream playback must not alter handset active tab")
    }

    @MainActor
    func test_screen_relay_car_requested_page_does_not_start_relay() {
        let share = ScreenShareService(relay: ScreenRelayListener(port: 47515))
        defer { share.stopRelay() }

        share.carRequestedPage("https://duckduckgo.com")
        XCTAssertEqual(share.pendingCarPage, "https://duckduckgo.com")
        XCTAssertFalse(share.isWaitingForBroadcast, "Car page request must not start screen relay listener")
    }

    func test_carplay_tabs_honest_naming_and_icons() {
        let tabs = CarPlayTab.allCases
        XCTAssertEqual(tabs.map(\.rawValue), ["Home", "Favorites", "Cast"])
        XCTAssertEqual(CarPlayTab.home.symbol, "house.fill")
        XCTAssertEqual(CarPlayTab.favorites.symbol, "heart.fill")
        XCTAssertEqual(CarPlayTab.cast.symbol, "airplayvideo")
    }

    func test_handset_tabs_have_no_browser() {
        XCTAssertEqual(MainTab.allCases, [.home, .vault, .cockpit, .settings])
    }
}
