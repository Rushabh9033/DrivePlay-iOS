import AVFoundation
import UIKit

/// The video output the player draws into while the phone shows no picture.
///
/// A video-only `AVPlayerItem` never renders without an output: CoreMedia logs
/// *"video-only item is waiting for video output"*, `timeControlStatus` stays
/// `.waiting` and the playhead never leaves zero — while the stream itself is
/// perfectly fine. On the car the phone shows no player at all (the docked
/// player only exists in the `.docked` mode), so without this output the item
/// never starts and the car's display stays black.
///
/// The view lives in a window of its own: it has to outlive the docked player
/// and the phone being minimised.
final class VideoOutputHost {

    private var window: UIWindow?
    private var view: PlayerUIView?

    /// True while the player has an output of the app's own.
    var isAttached: Bool { view != nil }

    /// The phone's own scene — never the car's.
    ///
    /// The CarPlay scene and the external-display scene are `UIWindowScene`s as
    /// well, and `connectedScenes` is an unordered set. A window on the car's
    /// scene is never drawn — CarPlay renders templates only — so the player's
    /// output would be invisible and the picture would stay black. The scene
    /// role is what tells them apart.
    private static func phoneScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let phone = scenes.filter { $0.session.role == .windowApplication }
        return phone.first(where: { $0.activationState == .foregroundActive }) ?? phone.first
    }

    /// Gives the player an output. Doing it twice with the same player is a
    /// no-op, so the player can be handed over without a flicker.
    func attach(to player: AVPlayer) {
        if let view, view.playerLayer.player === player { return }
        detach()

        let rect = CGRect(x: 0, y: 0, width: 160, height: 90)
        let view = PlayerUIView(frame: rect)
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        self.view = view

        guard let scene = Self.phoneScene() else {
            carPlaybackLog.error("VideoOutputHost.attach: NO phoneScene available among \(UIApplication.shared.connectedScenes.count) scenes!")
            return
        }
        let window = UIWindow(windowScene: scene)
        window.frame = rect
        window.windowLevel = UIWindow.Level(UIWindow.Level.normal.rawValue - 1)
        window.alpha = 0.05
        let vc = UIViewController()
        vc.view = view
        window.rootViewController = vc
        window.isHidden = false
        self.window = window
        carPlaybackLog.info("VideoOutputHost.attach: successfully attached output window to scene \(scene.session.role.rawValue)")
    }

    func detach() {
        view?.playerLayer.player = nil
        view?.removeFromSuperview()
        view = nil
        window?.rootViewController = nil
        window?.isHidden = true
        window = nil
    }
}
