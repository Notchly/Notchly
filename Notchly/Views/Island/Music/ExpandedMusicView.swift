//
//  ExpandedMusicView.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI
import AppKit

struct ExpandedMusicView: View {
    let musicManager: MusicManager
    let artwork: NSImage?
    let artworkTransitionKey: String
    let title: String
    let artist: String
    let sourceName: String
    let isPlaying: Bool
    let isShuffleEnabled: Bool
    let isShuffleControlAvailable: Bool
    let isLivestream: Bool
    let waveformColor: Color
    let playbackPositionText: String
    let durationText: String
    let progress: CGFloat
    let outputVolume: Double
    let isOutputMuted: Bool
    let isVolumeControlExpanded: Bool
    let size: CGSize
    let playPauseBounce: Bool

    let onPreviewSeek: (CGFloat) -> Void
    let onSeek: (CGFloat) -> Void
    let onVolumeChange: (Double) -> Void
    let onToggleMute: () -> Void
    let onToggleVolumeControl: () -> Void
    let onToggleShuffle: () -> Void
    let onPrevious: () -> Void
    let onTogglePlay: () -> Void
    let onNext: () -> Void
    let onOpenSourceApp: () -> Void

    private var displayVolume: Double {
        isOutputMuted ? 0 : min(max(outputVolume, 0), 1)
    }

    private var volumeIconName: String {
        switch displayVolume {
        case ...0.01:
            return "speaker.slash.fill"
        case ..<0.34:
            return "speaker.wave.1.fill"
        case ..<0.67:
            return "speaker.wave.2.fill"
        default:
            return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 6) {
                Button(action: onOpenSourceApp) {
                    HStack(alignment: .center, spacing: 10) {
                        ZStack {
                            if let artwork {
                                Image(nsImage: artwork)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 42, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .id(artworkTransitionKey)
                                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            } else {
                                Image(systemName: "music.note")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 42, height: 42)
                                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                                    .id("placeholder")
                                    .transition(.opacity)
                            }
                        }
                        .frame(width: 42, height: 42)
                        .animation(.easeInOut(duration: 0.28), value: artworkTransitionKey)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(title.isEmpty ? "Now Playing" : title)
                                .font(.title3.weight(.semibold))
                                .lineLimit(1)

                            Text(artist.isEmpty ? sourceName : artist)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if !artist.isEmpty && !sourceName.isEmpty && artist != sourceName {
                            Text(sourceName)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(SubtleHoverButtonStyle(
                    pressedScale: 0.98,
                    hoverScale: 1.01,
                    hoverBackgroundOpacity: 0.06,
                    cornerRadius: 13
                ))
                .help(sourceName.isEmpty ? "Open Player" : "Open \(sourceName)")
                if musicManager.currentSource == .spotify {
                    SpotifyLikeButton(musicManager: musicManager)
                }
            }

            VStack(spacing: 6) {
                if isLivestream {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 7, height: 7)

                        Text("Livestream")
                            .font(.callout.weight(.medium))

                        Spacer()
                    }
                    .frame(height: 20)
                    .padding(.horizontal, 2)
                } else {
                    MusicProgressView(
                        progress: progress,
                        waveformColor: waveformColor,
                        onPreviewSeek: onPreviewSeek,
                        onSeek: onSeek
                    )

                    HStack {
                        Text(playbackPositionText)

                        Spacer()

                        Text(durationText)
                    }
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()

                HStack(spacing: 16) {
                    Button(action: onToggleShuffle) {
                        Image(systemName: "shuffle")
                            .frame(width: 34, height: 34)
                            .foregroundStyle(isShuffleEnabled ? waveformColor : .secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .disabled(isLivestream || !isShuffleControlAvailable)
                    .buttonStyle(IslandControlButtonStyle())
                    .accessibilityLabel(isShuffleEnabled ? "Disable Shuffle" : "Enable Shuffle")
                    .accessibilityAddTraits(isShuffleEnabled ? .isSelected : [])

                    Button(action: onPrevious) {
                        Image(systemName: "backward.fill")
                            .frame(width: 34, height: 34)
                    }
                    .disabled(isLivestream)
                    .buttonStyle(IslandControlButtonStyle())
                    .accessibilityLabel("Previous Track")

                    Button(action: onTogglePlay) {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2.weight(.semibold))
                            .frame(width: 38, height: 38)
                            .scaleEffect(playPauseBounce ? 1.08 : 1.0)
                            .animation(.interactiveSpring(duration: 0.22, extraBounce: 0.22), value: playPauseBounce)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(IslandControlButtonStyle(pressedScale: 0.9))
                    .accessibilityLabel(isPlaying ? "Pause" : "Play")

                    Button(action: onNext) {
                        Image(systemName: "forward.fill")
                            .frame(width: 34, height: 34)
                    }
                    .disabled(isLivestream)
                    .buttonStyle(IslandControlButtonStyle())
                    .accessibilityLabel("Next Track")

                    Button(action: onToggleVolumeControl) {
                        Image(systemName: volumeIconName)
                            .frame(width: 34, height: 34)
                            .foregroundStyle(isVolumeControlExpanded ? Color.primary : .secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(IslandControlButtonStyle())
                    .accessibilityLabel(isVolumeControlExpanded ? "Hide Volume" : "Show Volume")
                }
                .font(.headline)

                Spacer()
            }

            if isVolumeControlExpanded {
                MusicVolumeControl(
                    volume: outputVolume,
                    isMuted: isOutputMuted,
                    waveformColor: waveformColor,
                    onVolumeChange: onVolumeChange,
                    onToggleMute: onToggleMute
                )
                .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 22)
        .frame(width: size.width, height: size.height, alignment: .top)
    }
}

private struct MusicVolumeControl: View {
    let volume: Double
    let isMuted: Bool
    let waveformColor: Color
    let onVolumeChange: (Double) -> Void
    let onToggleMute: () -> Void

    private var displayVolume: Double {
        isMuted ? 0 : min(max(volume, 0), 1)
    }

    private var volumeIconName: String {
        switch displayVolume {
        case ...0.01:
            return "speaker.slash.fill"
        case ..<0.34:
            return "speaker.wave.1.fill"
        case ..<0.67:
            return "speaker.wave.2.fill"
        default:
            return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggleMute) {
                Image(systemName: volumeIconName)
                    .font(.callout.weight(.medium))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(isMuted ? Color.secondary : .primary)
            }
            .buttonStyle(IslandControlButtonStyle())
            .accessibilityLabel(displayVolume <= 0.01 ? "Unmute" : "Mute")

            Slider(value: Binding(get: { displayVolume }, set: onVolumeChange)) {
                Text("Volume")
            }
            .labelsHidden()
            .controlSize(.small)
            .tint(waveformColor)
            .frame(height: 24)
            .overlay {
                ScrollSwipeCatcher { _, deltaY in
                    let nextVolume = min(max(displayVolume + (Double(deltaY) * 0.006), 0), 1)
                    onVolumeChange(nextVolume)
                }
            }

            Text("\(Int((displayVolume * 100).rounded()))%")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 2)
    }
}
