import UIKit

extension InCarAutomotiveController {
    // MARK: - Actions & Presentation

    public func openCockpitHome() {
        self.view.isHidden = false
        if let win = self.view.window {
            win.bringSubviewToFront(self.view)
        } else if let sup = self.view.superview {
            sup.bringSubviewToFront(self.view)
        }
        self.videoContainer.isHidden = true
        self.mirrorContainer.isHidden = true
        self.searchOverlay.isHidden = true
        switchTab(.home)
    }

    public func showVideo(channel: Channel) {
        self.view.isHidden = false
        self.videoContainer.isHidden = false

        if let win = self.view.window {
            win.bringSubviewToFront(self.view)
        } else if let sup = self.view.superview {
            sup.bringSubviewToFront(self.view)
        }
        self.view.bringSubviewToFront(videoContainer)
        self.videoContainer.bringSubviewToFront(playerVC.view)
        self.videoContainer.bringSubviewToFront(videoOverlay)
        self.videoOverlay.alpha = 1.0

        videoTitleLabel.text = channel.name
        videoSubtitleLabel.text = channel.groupTitle.isEmpty ? "Live Stream" : channel.groupTitle

        if let p = PlaybackManager.shared.player {
            self.playerVC.player = p
            self.playerLayer?.player = p
            let videoSize = p.currentItem?.presentationSize ?? .zero
            let gravity = VideoGravityPolicy.gravity(for: videoSize)
            self.playerVC.videoGravity = gravity
            self.playerLayer?.videoGravity = gravity
            p.play()
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.videoContainer.frame = self.view.bounds
        self.playerVC.view.frame = self.videoContainer.bounds
        self.playerLayer?.frame = self.videoContainer.bounds
        CATransaction.commit()

        self.view.setNeedsLayout()
        self.view.layoutIfNeeded()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self = self else { return }
            self.view.window?.bringSubviewToFront(self.view)
            self.view.bringSubviewToFront(self.videoContainer)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self else { return }
            self.view.window?.bringSubviewToFront(self.view)
            self.view.bringSubviewToFront(self.videoContainer)
        }
    }

    @objc func handleVideoClose() {
        videoContainer.isHidden = true
        playerVC.player = nil
        PlaybackManager.shared.closePlayer()
        if let win = self.view.window {
            win.bringSubviewToFront(self.view)
        }
    }

    @objc func toggleVideoHUD() {
        UIView.animate(withDuration: 0.25) {
            self.videoOverlay.alpha = (self.videoOverlay.alpha > 0.1) ? 0.0 : 1.0
        }
    }

    // MARK: - Screen Mirror (CADisplayLink + drawHierarchy)
    //
    // ReplayKit's startCapture returns -5813 (RPRecordingErrorCarPlay) whenever
    // the CarPlay session is active. We bypass it entirely by drawing the main
    // window into a UIImage at ~30 fps via CADisplayLink and showing the result
    // in mirrorLiveView on the external-display scene. No special entitlement
    // needed; it only captures the app's own windows.

    public func showMirror() {
        self.view.isHidden = false
        if let win = self.view.window {
            win.bringSubviewToFront(self.view)
        } else if let sup = self.view.superview {
            sup.bringSubviewToFront(self.view)
        }
        mirrorContainer.isHidden = false
        view.bringSubviewToFront(mirrorContainer)
        mirrorLiveView.frame = mirrorContainer.bounds

        guard !isMirroringActive else { return }
        isMirroringActive = true

        // Hide the waiting card — first frame will appear in mirrorLiveView
        mirrorContainer.viewWithTag(9901)?.isHidden = true
        mirrorLiveView.isHidden = false

        // CADisplayLink fires on the main run-loop at the display refresh rate.
        // preferredFrameRateRange caps it at 30 fps so we don't burn CPU.
        let link = CADisplayLink(target: self, selector: #selector(captureMainScreenTick))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        } else {
            link.preferredFramesPerSecond = 30
        }
        link.add(to: .main, forMode: .common)
        mirrorDisplayLink = link
        NSLog("DRIVEPLAY mirror started via CADisplayLink")
    }

    /// CADisplayLink tick — captures the main app window and displays it in
    /// mirrorLiveView on the external display (car screen).
    @objc func captureMainScreenTick() {
        // Find the main UIWindowScene (the phone's own screen, not the external display).
        let mainWindow: UIWindow? = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.session.role == .windowApplication }?
            .windows
            .first { $0.windowLevel == .normal && !$0.isHidden }

        guard let window = mainWindow else { return }
        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        // drawHierarchy at scale 1.0 for performance (car screen resolution is
        // lower than the phone's native resolution anyway).
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let img = renderer.image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
        mirrorLiveView.image = img
        // Keep the live view filling the container even if bounds changed
        if mirrorLiveView.frame != mirrorContainer.bounds {
            mirrorLiveView.frame = mirrorContainer.bounds
        }
    }

    @objc func handleMirrorClose() {
        stopMirroring()
    }

    /// Stops the CADisplayLink capture loop and resets the mirroring surface.
    ///
    /// Also called from ExternalDisplaySceneDelegate.teardown() when the car
    /// disconnects — leaving the loop running drains the battery.
    public func stopMirroring() {
        isMirroringActive = false
        mirrorDisplayLink?.invalidate()
        mirrorDisplayLink = nil
        NSLog("DRIVEPLAY mirror stopped")
        resetMirrorSurface()
    }

    /// Hides the mirroring surface and restores the waiting-card state.
    private func resetMirrorSurface() {
        mirrorLiveView.isHidden = true
        mirrorLiveView.image = nil
        mirrorContainer.isHidden = true
        mirrorContainer.viewWithTag(9901)?.isHidden = false
        mirrorTitleLabel.text = "Screen Mirroring"
        mirrorSubtitleLabel.text = "Starting mirror…"
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}
