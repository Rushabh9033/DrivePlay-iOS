import SwiftUI

/// The minimised YouTube-style player bar at the bottom of the screen.
///
/// Sits docked above the tab bar and keeps the active channel or video visible
/// (including live playback started from CarPlay without touching the phone)
/// with a 16:9 mini video preview, quick transport controls, and tap/swipe-up
/// to expand into the docked player.
public struct MiniPlayerBar: View {
    @ObservedObject var playbackManager = PlaybackManager.shared
    @ObservedObject var playlistStore = PlaylistStore.shared

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                // 16:9 compact video thumbnail + title/status tap target -> expand
                HStack(spacing: 10) {
                    thumbnail
                    titleAndStatus
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .onTapGesture { playbackManager.expandFromMiniBar() }

                Button(action: { playbackManager.togglePlayPause() }) {
                    Image(systemName: playbackManager.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(CarTVTheme.textPrimary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(playbackManager.isPlaying ? "Pause" : "Play")

                Button(action: { playbackManager.playNextChannel(in: siblings) }) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(siblings.count > 1 ? CarTVTheme.textPrimary : CarTVTheme.textTertiary)
                        .frame(width: 32, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(siblings.count <= 1)
                .accessibilityLabel("Next channel")

                Button(action: { playbackManager.closePlayer() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(CarTVTheme.textSecondary)
                        .frame(width: 30, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            progressStrip
        }
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)
        }
        .gesture(
            DragGesture(minimumDistance: 20)
                .onEnded { value in
                    if value.translation.height < -40 && abs(value.translation.height) > abs(value.translation.width) {
                        playbackManager.expandFromMiniBar()
                    } else if MiniPlayerSwipe.shouldMinimize(translation: value.translation) {
                        playbackManager.closePlayer()
                    }
                }
        )
        .accessibilityIdentifier("miniPlayerBar")
    }

    /// The channels of the current channel's own group — the list "next"
    /// walks.
    private var siblings: [Channel] {
        guard let channel = playbackManager.currentChannel else { return [] }
        return playlistStore.channels(inGroupOf: channel)
    }

    private var titleAndStatus: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(playbackManager.currentChannel?.name ?? "")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(CarTVTheme.textPrimary)
                .lineLimit(1)

            HStack(spacing: 5) {
                if playbackManager.isPlayingOnCar {
                    Circle()
                        .fill(CarTVTheme.accent)
                        .frame(width: 6, height: 6)
                    Text("Playing on CarPlay")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(CarTVTheme.accent)
                } else if playbackManager.isLiveStream {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 6, height: 6)
                    Text("LIVE")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.red)
                    if let group = playbackManager.currentChannel?.groupTitle, !group.isEmpty {
                        Text("· \(group)")
                            .font(.system(size: 11))
                            .foregroundColor(CarTVTheme.textSecondary)
                            .lineLimit(1)
                    }
                } else if playbackManager.duration > 0 {
                    Text("\(formatTime(playbackManager.currentTime)) / \(formatTime(playbackManager.duration))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(CarTVTheme.textSecondary)
                } else if let group = playbackManager.currentChannel?.groupTitle, !group.isEmpty {
                    Text(group)
                        .font(.system(size: 11))
                        .foregroundColor(CarTVTheme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.black)

            if let logoURL = playbackManager.currentChannel?.logoURL {
                AsyncImage(url: logoURL) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(4)
                    } else {
                        placeholderIcon
                    }
                }
            } else {
                placeholderIcon
            }

            // Live 16:9 video preview when playing locally (not taken by external CarPlay sink)
            if let player = playbackManager.player,
               !playbackManager.isPlayingOnCar {
                VideoPlayerView(player: player, showsPlaybackControls: false)
                    .allowsHitTesting(false)
            }

            if playbackManager.isBuffering && playbackManager.player?.timeControlStatus != .playing {
                Color.black.opacity(0.35)
                ProgressView()
                    .controlSize(.mini)
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if playbackManager.isPlayingOnCar {
                HStack(spacing: 3) {
                    Image(systemName: "car.fill")
                        .font(.system(size: 8, weight: .bold))
                    Text("CAR")
                        .font(.system(size: 8, weight: .heavy))
                }
                .foregroundColor(.black)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(CarTVTheme.accent)
                .cornerRadius(4)
                .padding(4)
            } else if playbackManager.isLiveStream {
                Text("LIVE")
                    .font(.system(size: 7.5, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(Color.red.opacity(0.9))
                    .cornerRadius(3)
                    .padding(4)
            }
        }
        .frame(width: 84, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
        )
    }

    private var placeholderIcon: some View {
        Image(systemName: "tv.fill")
            .font(.system(size: 16))
            .foregroundColor(CarTVTheme.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var progressStrip: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                if playbackManager.isLiveStream {
                    Rectangle()
                        .fill(playbackManager.isPlayingOnCar ? CarTVTheme.accent : Color.red)
                        .frame(width: geo.size.width)
                } else if playbackManager.duration > 0 {
                    let ratio = min(max(playbackManager.currentTime / playbackManager.duration, 0), 1)
                    Rectangle()
                        .fill(CarTVTheme.accent)
                        .frame(width: geo.size.width * ratio)
                }
            }
        }
        .frame(height: 2)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}

/// The gesture that puts the player away — YouTube's swipe down.
///
/// One rule for both the docked player (a SwiftUI drag) and the landscape
/// fullscreen (a UIKit swipe): a drag that goes **down** minimises, a drag
/// that goes sideways does not.
public enum MiniPlayerSwipe {
    /// How far the finger has to travel downwards before the player goes.
    public static let threshold: CGFloat = 60

    /// A drag that goes down (and not sideways) puts the player away.
    public static func shouldMinimize(translation: CGSize) -> Bool {
        translation.height > threshold && translation.height > abs(translation.width)
    }
}
