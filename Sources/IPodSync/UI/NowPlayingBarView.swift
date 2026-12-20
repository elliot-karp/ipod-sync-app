import SwiftUI
import IPodCore

/// Flat, bottom-docked playback bar flush with the window edge (separated by a 1px top border).
struct NowPlayingBarView: View {
    @EnvironmentObject var app: AppCoordinator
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
            // 1. Track Info & Cover Art Tile (with live equalizer badge when playing)
            HStack(spacing: 11) {
                let coverURL = app.artworkURL(for: track)
                if let coverURL {
                    CoverThumbnail(
                        url: coverURL,
                        titleSeed: track.album ?? track.title ?? "",
                        isPodcast: track.isPodcast,
                        size: 38,
                        cornerRadius: 6
                    )
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(AppTheme.bgMain)
                            .frame(width: 38, height: 38)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(AppTheme.border, lineWidth: 1)
                            )

                        AnimatedNowPlayingBars(
                            isPlaying: player.isPlaying,
                            color: AppTheme.accent
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if coverURL != nil {
                            AnimatedNowPlayingBars(
                                isPlaying: player.isPlaying,
                                color: AppTheme.accent
                            )
                        }

                        Text(track.title ?? "Untitled")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)

                        if track.isPodcast {
                            PodcastBookmarkBadge()
                        }
                    }

                    Text([track.artist, track.album].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 248, alignment: .leading)

            // 2. Transport Controls & Flat Scrubber
            VStack(spacing: 4) {
                HStack(spacing: 12) {
                    Button {
                        player.playPrevious()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Previous Track")

                    if track.isPodcast {
                        Button {
                            player.skip(by: -15)
                        } label: {
                            Image(systemName: "gobackward.15")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 26, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Back 15s")
                    }

                    Button {
                        player.togglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(AppTheme.pillPrimaryFill)
                                .frame(width: 30, height: 30)

                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(AppTheme.pillPrimaryFg)
                                .offset(x: player.isPlaying ? 0 : 1)
                        }
                        .frame(width: 34, height: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Play / Pause")

                    if track.isPodcast {
                        Button {
                            player.skip(by: 30)
                        } label: {
                            Image(systemName: "goforward.30")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 26, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Forward 30s")
                    }

                    Button {
                        player.playNext()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(player.canStepNext ? AppTheme.textPrimary : AppTheme.textSecondary.opacity(0.45))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!player.canStepNext)
                    .help("Next Track")
                }

                // Scrubber Bar
                HStack(spacing: 8) {
                    Text(AppTheme.formatDuration(ms: Int(displayedTimeSeconds * 1000)))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 42, alignment: .trailing)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(AppTheme.border)
                                .frame(height: 4)

                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(AppTheme.accent)
                                .frame(width: max(4, geo.size.width * displayedFraction), height: 4)

                            Circle()
                                .fill(AppTheme.accent)
                                .frame(width: isDraggingScrubber ? 11 : 8, height: isDraggingScrubber ? 11 : 8)
                                .offset(x: max(0, min(geo.size.width - 8, geo.size.width * displayedFraction - 4)))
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
                    .frame(height: 12)

                    Text(AppTheme.formatDuration(ms: Int(player.duration * 1000)))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 42, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity)

            // 3. Speed (Podcasts) + Volume + Stop
            HStack(spacing: 10) {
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
                            .font(.system(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(AppTheme.bgMain)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(AppTheme.border, lineWidth: 1)
                            )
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

                    GeometryReader { geo in
                        let frac = min(1.0, max(0.0, Double(player.volume)))
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(AppTheme.border)
                                .frame(height: 4)
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(AppTheme.accent)
                                .frame(width: max(4, geo.size.width * frac), height: 4)
                            Circle()
                                .fill(AppTheme.accent)
                                .frame(width: 8, height: 8)
                                .offset(x: max(0, min(geo.size.width - 8, geo.size.width * frac - 4)))
                        }
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let v = min(1.0, max(0.0, value.location.x / max(1, geo.size.width)))
                                    player.volume = Float(v)
                                }
                        )
                    }
                    .frame(width: 72, height: 14)
                }

                Button {
                    player.stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle()
                                .fill(AppTheme.pillChipFill)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Stop Playback")
            }
            .frame(width: 190, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(AppTheme.bgSidebar)
    }
}

struct AnimatedNowPlayingBars: View {
    let isPlaying: Bool
    var color: Color = AppTheme.accent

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
        RoundedRectangle(cornerRadius: 1)
            .fill(color)
            .frame(width: 2.6, height: isPlaying && animate ? maxH : minH)
            .animation(
                isPlaying
                    ? .easeInOut(duration: dur).repeatForever(autoreverses: true)
                    : .easeOut(duration: 0.2),
                value: animate
            )
    }
}
