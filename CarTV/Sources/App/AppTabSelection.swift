import Combine

/// The tabs of the app.
public enum MainTab: Int, Hashable, CaseIterable {
    case home = 0
    case vault = 1
    case cockpit = 2
    case settings = 3
}

/// The tab the app shows.
@MainActor
public final class AppTabSelection: ObservableObject {
    public static let shared = AppTabSelection()

    /// The tab the app shows.
    @Published public var tab: MainTab = .home

    private init() {}
}
