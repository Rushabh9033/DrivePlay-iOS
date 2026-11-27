import SwiftUI
import AVKit
import ReplayKit

public struct CastToCarView: View {
    public init() {}
    
    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Hero Card: Car Screen Mirroring
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.08, green: 0.12, blue: 0.20), Color(red: 0.02, green: 0.04, blue: 0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("AirPlay · Screen Broadcast", systemImage: "airplayvideo")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(CarTVTheme.accent)
                            Spacer()
                            Image(systemName: "car.fill")
                                .font(.system(size: 20))
                                .foregroundColor(.white.opacity(0.8))
                        }

                        Text("Mirror iPhone to Car Display")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)

                        Text("Broadcast your entire iPhone screen live to your car head unit, CarPlay display, or AirPlay receiver.")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.75))
                            .lineSpacing(3)
                    }
                    .padding(20)
                }
                .padding(.horizontal, 16)

                // Option 1: System-Wide Screen Broadcast (DrivePlay Screen Relay)
                VStack(alignment: .leading, spacing: 12) {
                    Text("iPhone Screen Broadcast")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(CarTVTheme.textPrimary)

                    ScreenShareCard()
                }
                .padding(.horizontal, 16)

                // Option 2: Native AirPlay Video Route Picker (Entire Card Works As Button)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Wireless AirPlay Display")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(CarTVTheme.textPrimary)

                    ZStack {
                        HStack(spacing: 14) {
                            Image(systemName: "airplayvideo")
                                .font(.system(size: 26))
                                .foregroundColor(CarTVTheme.accent)
                                .frame(width: 36)

                            VStack(alignment: .leading, spacing: 3) {
                                Text("Select AirPlay Display")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(CarTVTheme.textPrimary)
                                Text("Tap anywhere on this card to pick your car display, Apple TV, or wireless receiver.")
                                    .font(.system(size: 12))
                                    .foregroundColor(CarTVTheme.textSecondary)
                                    .multilineTextAlignment(.leading)
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(UIColor.secondarySystemGroupedBackground))
                        .cornerRadius(12)

                        FullCardRoutePickerOverlay()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.horizontal, 16)

                // Hardware Cable Note
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "cable.connector")
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                        Text("Wired HDMI / Lightning / USB-C Direct Connection")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    Text("Connect a Lightning or USB-C to HDMI adapter directly to your car head unit for zero-latency 1080p 60fps mirror playback.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
            }
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .navigationTitle("Screen Mirroring")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Full Card AirPlay Route Picker Overlay (Direct HitTest Redirection)

public final class FullCardRoutePickerUIView: UIView, AVRoutePickerViewDelegate {
    public let pickerView = AVRoutePickerView()

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }
    
    private func setup() {
        backgroundColor = .clear
        isUserInteractionEnabled = true
        pickerView.prioritizesVideoDevices = true
        pickerView.tintColor = .clear
        pickerView.isUserInteractionEnabled = true
        pickerView.delegate = self
        addSubview(pickerView)
    }

    /// The user is about to pick a route. A player that took the picture back
    /// from the car is no longer allowed to leave the phone, so it has to be
    /// allowed to again — otherwise the route is picked and nothing happens.
    public func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        PlaybackManager.shared.prepareForCar()
    }
    
    public override func layoutSubviews() {
        super.layoutSubviews()
        pickerView.frame = bounds
        for subview in pickerView.subviews {
            if let button = subview as? UIButton {
                button.frame = bounds
                button.tintColor = .clear
            }
        }
    }
    
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard bounds.contains(point) else { return nil }
        for subview in pickerView.subviews {
            if let button = subview as? UIButton {
                return button
            }
        }
        return pickerView.hitTest(point, with: event) ?? pickerView
    }
}

public struct FullCardRoutePickerOverlay: UIViewRepresentable {
    public init() {}
    
    public func makeUIView(context: Context) -> FullCardRoutePickerUIView {
        FullCardRoutePickerUIView()
    }
    
    public func updateUIView(_ uiView: FullCardRoutePickerUIView, context: Context) {}
}

// MARK: - Full-Card Broadcast Picker Overlay

/// Presents iOS's system Broadcast Upload extension picker when tapped anywhere
/// on the card, starting `ScreenRelay` (`com.rushabh.cartvv.ScreenRelay`).
final class FullCardBroadcastPickerUIView: UIView {
    let pickerView = RPSystemBroadcastPickerView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        backgroundColor = .clear
        isUserInteractionEnabled = true
        pickerView.preferredExtension = ScreenShareService.broadcastExtensionIdentifier
        pickerView.showsMicrophoneButton = false
        pickerView.tintColor = .clear
        pickerView.isUserInteractionEnabled = true
        addSubview(pickerView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pickerView.frame = bounds
        for subview in pickerView.subviews {
            if let button = subview as? UIButton {
                button.frame = bounds
                button.tintColor = .clear
                button.setImage(nil, for: .normal)
            }
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard bounds.contains(point) else { return nil }
        for subview in pickerView.subviews {
            if let button = subview as? UIButton {
                return button
            }
        }
        return pickerView.hitTest(point, with: event) ?? pickerView
    }
}

struct FullCardBroadcastPickerOverlay: UIViewRepresentable {
    func makeUIView(context: Context) -> FullCardBroadcastPickerUIView {
        FullCardBroadcastPickerUIView()
    }

    func updateUIView(_ uiView: FullCardBroadcastPickerUIView, context: Context) {}
}

// MARK: - Screen Share Card

/// Real system-wide Broadcast Screen Mirroring (via DrivePlay Screen Relay),
/// with live status, shareable LAN URL, and clean Stop controls.
struct ScreenShareCard: View {
    @StateObject private var share = ScreenShareService.shared
    @State private var copiedURL = false

    var body: some View {
        if share.state == .sharing {
            sharing
        } else if case .failed(let message) = share.state {
            failure(message)
        } else {
            startButton
        }
    }

    private var startButton: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Primary full-card Broadcast trigger: works system-wide across all apps & CarPlay.
            ZStack {
                HStack(spacing: 14) {
                    Image(systemName: "record.circle.fill")
                        .font(.system(size: 26))
                        .foregroundColor(.red)
                        .frame(width: 36)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Broadcast Full iPhone Screen")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(CarTVTheme.textPrimary)
                        Text("Tap anywhere, choose DrivePlay Screen Relay, and tap Start Broadcast. Works across Home Screen, apps, and CarPlay.")
                            .font(.system(size: 12))
                            .foregroundColor(CarTVTheme.textSecondary)
                            .multilineTextAlignment(.leading)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(UIColor.secondarySystemGroupedBackground))
                .cornerRadius(12)

                FullCardBroadcastPickerOverlay()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            if share.isWaitingForBroadcast {
                Label(
                    "Relay ready — waiting for DrivePlay Screen Relay broadcast",
                    systemImage: "dot.radiowaves.left.and.right"
                )
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(CarTVTheme.accent)
                .fixedSize(horizontal: false, vertical: true)
            }

            #if targetEnvironment(simulator)
            Button {
                share.startDemo()
            } label: {
                Label("Simulator test stream — no screen capture", systemImage: "play.rectangle.on.rectangle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(CarTVTheme.accent)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(share.state == .starting)
            #endif
        }
        .onAppear {
            share.startRelay()
        }
    }

    private var sharing: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 10, height: 10)
                Text(share.isDemo ? "Simulator test pattern active" : "Live Screen Broadcast Active")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
            }

            Text(share.isDemo
                 ? "The test pattern is streaming to connected displays:"
                 : "Your iPhone screen is mirroring live to the car display. You can also open this stream URL on another screen:")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)

            if let url = share.networkPlaylistURL ?? share.playlistURL {
                HStack(spacing: 8) {
                    Text(url.absoluteString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white)
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Spacer()
                    Button(copiedURL ? "Copied" : "Copy") {
                        UIPasteboard.general.string = url.absoluteString
                        copiedURL = true
                    }
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.18))
                    .foregroundColor(.white)
                    .cornerRadius(6)
                }
            }

            if share.isRelayActive {
                Text("To stop broadcasting system-wide, tap the red broadcast indicator at the top of your screen or open Control Center.")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                share.stop()
            } label: {
                Text("Stop Mirroring")
                    .font(.system(size: 14, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.red)
                    .foregroundColor(.white)
                    .cornerRadius(10)
            }
            .buttonStyle(PlainButtonStyle())
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.22))
        .cornerRadius(12)
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Screen mirroring stopped", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.orange)

            Text(message)
                .font(.system(size: 12))
                .foregroundColor(CarTVTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Dismiss") {
                share.startRelay()
            }
            .font(.system(size: 14, weight: .bold))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .cornerRadius(12)
    }
}
