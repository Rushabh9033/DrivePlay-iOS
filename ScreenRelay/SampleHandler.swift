import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import Network
import ReplayKit
import os
#if canImport(Shared)
import Shared
#endif

private let relayLog = Logger(subsystem: "com.rushabh.cartvv.ScreenRelay", category: "sample-handler")

/// The broadcast upload extension: the phone's screen, as a live HLS stream.
///
/// This is the capture that works **while CarPlay is connected**. ReplayKit
/// refuses to record the screen while the car is active
/// (`RPRecordingErrorCarPlay`), so the car's own "Screen Mirroring" row can
/// never record anything. A broadcast — the same mechanism WhatsApp uses for a
/// screen share — is started by the user and keeps working.
///
/// The extension encodes the frames and serves the stream, then tells the app
/// where the stream is. The app plays it, and a car screen shows what the app
/// plays — that is what puts the phone's screen on the car's display.
public class SampleHandler: RPBroadcastSampleHandler {

    private let queue = DispatchQueue(label: "com.rushabh.cartvv.screenrelay")
    private let scaleLock = NSLock()
    private var lastScaleHostTime: CMTime = .invalid
    private static let minFrameIntervalSeconds: Double = 1.0 / 30.0
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var writer: LiveScreenWriter?
    private var server: ScreenStreamServer?
    private var port: UInt16?
    private var announced = false
    private var isStreamReady = false
    private var isFinished = false

    private var heartbeatTimer: DispatchSourceTimer?
    private var lastScaledBuffer: CVPixelBuffer?
    private var lastAppendedPTS: CMTime = .invalid
    private var lastAppendedHostTime: CMTime = .invalid

    public override func broadcastStarted(withSetupInfo setupInfo: [String : NSObject]?) {
        relayLog.info("DRIVEPLAY [handoff 1/5] broadcastStarted")
        NSLog("DRIVEPLAY [handoff 1/5] broadcastStarted")

        // A second broadcast in the same process has to be announced again —
        // the latch of the first one would keep the app from ever hearing it.
        queue.async { [weak self] in
            self?.announced = false
            self?.isStreamReady = false
            self?.isFinished = false
            self?.port = nil
            self?.lastScaledBuffer = nil
            self?.lastAppendedPTS = .invalid
            self?.lastAppendedHostTime = .invalid
        }

        guard let writer = LiveScreenWriter.make() else {
            finishBroadcastWithError(NSError(
                domain: "com.rushabh.cartvv.screenrelay",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The video encoder could not start."]
            ))
            return
        }
        self.writer = writer

        // Announce ONLY after `writer.onReady` confirms init.mp4 and initial
        // fragments exist — announcing when the server binds would make
        // AVPlayer hit HTTP 503 and permanently fail the player item.
        writer.onReady = { [weak self] in
            self?.queue.async { [weak self] in
                self?.isStreamReady = true
                self?.announceNow()
            }
        }

        let server = ScreenStreamServer(writer: writer)
        self.server = server
        do {
            try server.start { [weak self] boundPort in
                guard let self else { return }
                self.queue.async {
                    self.port = boundPort
                    self.announceNow()
                }
            }
        } catch {
            finishBroadcastWithError(NSError(
                domain: "com.rushabh.cartvv.screenrelay",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "The stream server could not start: \(error.localizedDescription)"]
            ))
            return
        }

        startHeartbeat()
    }

    public override func broadcastPaused() {}

    public override func broadcastResumed() {}

    public override func broadcastFinished() {
        relayLog.info("DRIVEPLAY [handoff] broadcastFinished")
        NSLog("DRIVEPLAY [handoff] broadcastFinished")

        let currentToken = server?.token
        let currentWriter = writer
        let currentServer = server

        queue.async { [weak self] in
            self?.isFinished = true
            self?.isStreamReady = false
            self?.port = nil
            self?.announced = false
            self?.heartbeatTimer?.cancel()
            self?.heartbeatTimer = nil
            self?.lastScaledBuffer = nil
            self?.lastAppendedPTS = .invalid
            self?.lastAppendedHostTime = .invalid
        }
        scaleLock.lock()
        lastScaleHostTime = .invalid
        scaleLock.unlock()

        if let currentToken {
            sendStop(token: currentToken)
        }
        currentWriter?.finish()
        writer = nil
        currentServer?.stop()
        server = nil
    }

    public override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid, rawPTS.isNumeric else { return }

        let hostNow = CMClockGetTime(CMClockGetHostTimeClock())
        scaleLock.lock()
        let shouldThrottle = lastScaleHostTime.isValid
            && CMTimeSubtract(hostNow, lastScaleHostTime).seconds < Self.minFrameIntervalSeconds
        if !shouldThrottle {
            lastScaleHostTime = hostNow
        }
        scaleLock.unlock()
        guard !shouldThrottle else { return }

        autoreleasepool {
            guard let source = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let orientation = Self.sampleOrientation(from: sampleBuffer)
            guard let scaled = ScreenFrameScaler.scale(source, orientation: orientation, context: context) else { return }

            queue.async { [weak self] in
                guard let self, !self.isFinished, let writer = self.writer else { return }
                let minPTS = self.lastAppendedPTS.isValid
                    ? CMTimeAdd(self.lastAppendedPTS, CMTime(value: 1, timescale: 600))
                    : rawPTS
                let effectivePTS = CMTimeMaximum(rawPTS, minPTS)
                self.lastScaledBuffer = scaled
                self.lastAppendedPTS = effectivePTS
                self.lastAppendedHostTime = hostNow
                writer.append(pixelBuffer: scaled, presentationTime: effectivePTS)
            }
        }
    }

    // MARK: - Orientation & Keep-Alive Heartbeat

    private static func sampleOrientation(from sampleBuffer: CMSampleBuffer) -> CGImagePropertyOrientation {
        guard let rawValue = CMGetAttachment(
            sampleBuffer,
            key: RPVideoSampleOrientationKey as CFString,
            attachmentModeOut: nil
        ) as? NSNumber else {
            return .up
        }
        return CGImagePropertyOrientation(rawValue: rawValue.uint32Value) ?? .up
    }

    /// Re-feeds the latest scaled frame when the screen stays static so
    /// AVAssetWriter keeps sealing HLS segments instead of stalling.
    private func startHeartbeat() {
        queue.async { [weak self] in
            guard let self else { return }
            self.heartbeatTimer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + .milliseconds(65), repeating: .milliseconds(50))
            timer.setEventHandler { [weak self] in
                guard let self,
                      !self.isFinished,
                      let writer = self.writer,
                      let buffer = self.lastScaledBuffer,
                      self.lastAppendedPTS.isValid,
                      self.lastAppendedHostTime.isValid else { return }
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                let elapsed = CMTimeSubtract(now, self.lastAppendedHostTime)
                guard elapsed.seconds >= 0.065 else { return }
                let step = CMTimeMaximum(elapsed, CMTime(value: 1, timescale: 30))
                let nextPTS = CMTimeAdd(self.lastAppendedPTS, step)
                self.lastAppendedPTS = nextPTS
                self.lastAppendedHostTime = now
                writer.append(pixelBuffer: buffer, presentationTime: nextPTS)
            }
            self.heartbeatTimer = timer
            timer.resume()
        }
    }

    // MARK: - Telling the app where the stream is

    private func announceNow() {
        guard !announced, !isFinished, isStreamReady, let port, let token = server?.token else { return }
        announced = true
        relayLog.info("DRIVEPLAY [handoff 2/5] HLS server ready at http://127.0.0.1:\(port)/\(token, privacy: .public)/live.m3u8")
        NSLog("DRIVEPLAY [handoff 2/5] HLS server ready on port %u", port)
        send(port: port, token: token, attempt: 0)
    }

    private func send(port: UInt16, token: String, attempt: Int) {
        guard !isFinished else { return }
        guard let controlPort = NWEndpoint.Port(rawValue: ScreenRelayEndpoint.port) else { return }
        let connection = NWConnection(host: .ipv4(.loopback), port: controlPort, using: .tcp)
        let line = ScreenRelayEndpoint.announcement(port: port, token: token)

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                connection.send(content: Data(line.utf8), completion: .contentProcessed { error in
                    if let error {
                        relayLog.error("DRIVEPLAY screen relay: announcement failed: \(error.localizedDescription, privacy: .public)")
                        connection.cancel()
                        self?.retry(port: port, token: token, attempt: attempt)
                    } else {
                        connection.cancel()
                    }
                })
            case .failed(let error):
                relayLog.info("DRIVEPLAY screen relay: app not listening yet: \(error.localizedDescription, privacy: .public)")
                connection.cancel()
                self?.retry(port: port, token: token, attempt: attempt)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func sendStop(token: String) {
        guard let controlPort = NWEndpoint.Port(rawValue: ScreenRelayEndpoint.port) else { return }
        let connection = NWConnection(host: .ipv4(.loopback), port: controlPort, using: .tcp)
        let line = ScreenRelayEndpoint.stopAnnouncement(token: token)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(content: Data(line.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
            case .failed:
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    /// The app starts listening when launched or when the share is requested,
    /// so retry cleanly until accepted or stopped.
    private func retry(port: UInt16, token: String, attempt: Int) {
        guard !isFinished else { return }
        let limit = 150
        guard attempt < limit else {
            relayLog.error("DRIVEPLAY screen relay: no app took the announcement")
            return
        }
        let delay: TimeInterval = attempt < 5 ? 0.5 : 1.5
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.send(port: port, token: token, attempt: attempt + 1)
        }
    }
}
