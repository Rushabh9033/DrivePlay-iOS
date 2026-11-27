import SwiftUI

public struct AudioSubtitlePickerSheet: View {
    @ObservedObject var playbackManager = PlaybackManager.shared
    @Environment(\.dismiss) var dismiss

    public init() {}
    
    public var body: some View {
        NavigationStack {
            List {
                Section(header: Text("Audio Tracks")) {
                    if playbackManager.audioTracks.isEmpty {
                        Text("Default audio track")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(playbackManager.audioTracks, id: \.self) { track in
                            HStack {
                                Text(track)
                                Spacer()
                                if playbackManager.selectedAudioTrack == track {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(CarTVTheme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                playbackManager.selectAudioTrack(named: track)
                            }
                        }
                    }
                }
                
                Section(header: Text("Subtitles")) {
                    if playbackManager.subtitleTracks.isEmpty {
                        Text("No subtitles available")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(playbackManager.subtitleTracks, id: \.self) { track in
                            HStack {
                                Text(track)
                                Spacer()
                                if playbackManager.selectedSubtitleTrack == track {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(CarTVTheme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                playbackManager.selectSubtitleTrack(named: track)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Audio & Subtitles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
