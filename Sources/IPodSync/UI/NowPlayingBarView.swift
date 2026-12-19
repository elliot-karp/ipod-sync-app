import SwiftUI
import IPodCore

struct NowPlayingBarView: View {
    @ObservedObject var player: AudioPlayerManager
    let track: IPodTrack

    @State private var isDraggingScrubber: Bool = false
    @State private var dragFraction: Double = 0

    private var displayedFraction: Double {
        if isDraggingScrubber { return dragFraction }
        guard player.duration > 0 else { return 0 }
        return min(1.0, max(0.0, player.currentTime / player.duration))
    }

    private var displayedTimeSeconds: Double {
        isDraggingScrubber ? dragFraction * player.duration : player.currentTime
    }

    var body: some View {
        HStack(spacing: 18) {
            // 1. Track Info & Animated Equalizer Tile
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: track.isPodcast
                                    ? [AppTheme.iceAccent.opacity(0.32), AppTheme.cardElevated]
                                    : [AppTheme.emerald.opacity(0.32), AppTheme.cardElevated],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 44, height: 44)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                        )

                    AnimatedNowPlayingBars(
                        isPlaying: player.isPlaying,
                        color: track.isPodcast ? AppTheme.iceAccent : AppTheme.emeraldSoft
                    )
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(track.title ?? "Untitled")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        if track.isPodcast {
                            PodcastBookmarkBadge()
                        }
                    }

                    Text([track.artist, track.album].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " • "))
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 255, alignment: .leading)

            // 2. Transport Controls & Interactive Scrubber
            VStack(spacing: 6) {
                HStack(spacing: 16) {
                    Button {
                        player.playPrevious()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .help("Previous Track")

                    if track.isPodcast {
                        Button {
                            player.skip(by: -15)
                        } label: {
                            Image(systemName: "gobackward.15")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("Back 15s")
                    }

                    Button {
                        player.togglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 32, height: 32)
                                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)

                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 13, weight: .black))
                                .foregroundStyle(.black)
                                .offset(x: player.isPlaying ? 0 : 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Play / Pause")

                    if track.isPodcast {
                        Button {
                            player.skip(by: 30)
                        } label: {
                            Image(systemName: "goforward.30")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("Forward 30s")
                    }

                    Button {
                        player.playNext()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .help("Next Track")
                }

                // Scrubber Bar
                HStack(spacing: 9) {
                    Text(AppTheme.formatDuration(ms: Int(displayedTimeSeconds * 1000)))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppTheme.textMuted)
                        .frame(width: 46, alignment: .trailing)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.12))
                                .frame(height: 5)

                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: track.isPodcast
                                            ? [AppTheme.iceAccent, .white]
                                            : [AppTheme.emerald, AppTheme.emeraldSoft],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(5, geo.size.width * displayedFraction), height: 5)

                            Circle()
                                .fill(.white)
                                .frame(width: isDraggingScrubber ? 12 : 9, height: isDraggingScrubber ? 12 : 9)
                                .shadow(color: .black.opacity(0.4), radius: 3)
                                .offset(x: max(0, min(geo.size.width - 9, geo.size.width * displayedFraction - 4.5)))
                        }
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    isDraggingScrubber = true
                                    let f = min(1.0, max(0.0, value.location.x / max(1, geo.size.width)))
                                    dragFraction = f
                                }
                                .onEnded { value in
                                    let f = min(1.0, max(0.0, value.location.x / max(1, geo.size.width)))
                                    player.seek(toFraction: f)
                                    isDraggingScrubber = false
                                }
                        )
                    }
                    .frame(height: 14)

                    Text(AppTheme.formatDuration(ms: Int(player.duration * 1000)))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppTheme.textMuted)
                        .frame(width: 46, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity)

            // 3. Speed (Podcasts) + Volume + Close
            HStack(spacing: 12) {
                if track.isPodcast {
                    Button {
                        let rates: [Float] = [1.0, 1.25, 1.5, 2.0]
                        if let idx = rates.firstIndex(of: player.playbackRate) {
                            player.playbackRate = rates[(idx + 1) % rates.count]
                        } else {
                            player.playbackRate = 1.0
                        }
                    } label: {
                        Text(String(format: "%g×", player.playbackRate))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(AppTheme.iceAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(AppTheme.iceAccent.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .help("Cycle Podcast Speed")
                }

                HStack(spacing: 6) {
                    Image(systemName: player.volume < 0.02 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textSecondary)
                        .onTapGesture {
                            player.volume = player.volume < 0.02 ? 0.85 : 0.0
                        }

                    Slider(
                        value: Binding(
                            get: { Double(player.volume) },
                            set: { player.volume = Float($0) }
                        ),
                        in: 0...1
                    )
                    .tint(AppTheme.emerald)
                    .frame(width: 76)
                }

                Button {
                    player.stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(AppTheme.textMuted)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("Stop Playback")
            }
            .frame(width: 190, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(AppTheme.drawerBg.opacity(0.97))
                .shadow(color: .black.opacity(0.62), radius: 22, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(AppTheme.specularBorder, lineWidth: 1)
        )
    }
}

struct AnimatedNowPlayingBars: View {
    let isPlaying: Bool
    var color: Color = AppTheme.emeraldSoft

    @State private var animate = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.2) {
            bar(minH: 4, maxH: 13, dur: 0.42)
            bar(minH: 6, maxH: 16, dur: 0.31)
            bar(minH: 3, maxH: 11, dur: 0.50)
        }
        .frame(width: 14, height: 16, alignment: .bottom)
        .onAppear { animate = isPlaying }
        .onChange(of: isPlaying) { _, newVal in
            animate = newVal
        }
    }

    private func bar(minH: CGFloat, maxH: CGFloat, dur: Double) -> some View {
        RoundedRectangle(cornerRadius: 1.2)
            .fill(color)
            .frame(width: 2.8, height: isPlaying && animate ? maxH : minH)
            .animation(
                isPlaying
                    ? .easeInOut(duration: dur).repeatForever(autoreverses: true)
                    : .easeOut(duration: 0.2),
                value: animate
            )
    }
}
