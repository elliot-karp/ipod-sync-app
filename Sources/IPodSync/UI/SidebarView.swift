import SwiftUI
import IPodCore
import SpotifyAudioKit

struct SidebarView: View {
    @EnvironmentObject var app: AppCoordinator
    @State private var isIPodPlaylistsExpanded: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            // Leave room for macOS window traffic lights
            Spacer().frame(height: 36)

            // 1. Tactile 4th-Gen iPod Hardware Card
            hardwareCard
                .padding(.horizontal, 12)
                .padding(.bottom, 14)

            Divider().overlay(AppTheme.hairline)

            // 2. Unified Navigation Sections
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    ipodSection
                    spotifySection
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 14)
            }
        }
        .frame(width: 256)
        .background(AppTheme.sidebarBg)
    }

    // MARK: - Live 4th Gen Hardware Card

    private var hardwareCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let device = app.activeDevice {
                HStack(spacing: 12) {
                    IPod4GArtworkView(
                        isConnected: true,
                        isSyncing: app.activeSync != nil,
                        scale: 0.86
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(AppTheme.emerald)
                                .frame(width: 6.5, height: 6.5)
                                .shadow(color: AppTheme.emerald.opacity(0.7), radius: 4)
                            Text(device.displayName)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                        }

                        Text(device.generation.displayName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)

                        Text("\(app.snapshot.musicTracks.count) songs" + (app.snapshot.podcastTracks.isEmpty ? "" : " • \(app.snapshot.podcastTracks.count) pod"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(AppTheme.textMuted)
                    }

                    Spacer(minLength: 0)

                    Button {
                        app.ejectActiveIPod()
                    } label: {
                        Image(systemName: "eject.fill")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.white.opacity(0.07)))
                            .overlay(Circle().strokeBorder(AppTheme.hairline, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .help("Safe Eject \(device.displayName)")
                }

                // Animated Storage Meter
                let total = max(1, device.totalBytes)
                let used = min(total, max(0, device.usedBytes))
                let fraction = Double(used) / Double(total)

                VStack(alignment: .leading, spacing: 5) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.08))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [AppTheme.iceAccent, AppTheme.emerald],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(6, geo.size.width * fraction))
                        }
                    }
                    .frame(height: 5)

                    HStack {
                        Text("\(AppTheme.formatBytes(device.freeBytes)) free")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        Text(AppTheme.formatBytes(device.totalBytes))
                            .font(.system(size: 10.5))
                            .foregroundStyle(AppTheme.textMuted)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    IPod4GArtworkView(isConnected: false, isSyncing: false, scale: 0.82)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("No iPod Connected")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("Plug in an iPod to get started")
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(AppTheme.cardBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(AppTheme.specularBorder, lineWidth: 0.9)
        )
    }

    // MARK: - On Your iPod Section

    private var ipodSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("ON YOUR IPOD")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(AppTheme.textMuted)
                Spacer()
                if app.activeDevice != nil {
                    Button {
                        app.showNewPlaylistSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help("New Custom Playlist on iPod")
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 3)

            SidebarNavRow(
                icon: "music.note",
                iconColor: AppTheme.iceAccent,
                title: "All Songs",
                badge: app.activeDevice != nil ? "\(app.snapshot.musicTracks.count)" : nil,
                isSelected: app.selection == .ipodAllSongs
            ) {
                app.selection = .ipodAllSongs
            }

            SidebarNavRow(
                icon: "waveform",
                iconColor: AppTheme.iceAccent,
                title: "Podcasts",
                badge: app.snapshot.podcastTracks.isEmpty ? nil : "\(app.snapshot.podcastTracks.count)",
                isSelected: app.selection == .ipodPodcasts
            ) {
                app.selection = .ipodPodcasts
            }

            if !app.snapshot.userPlaylists.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isIPodPlaylistsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isIPodPlaylistsExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 12)
                        Image(systemName: "music.note.list")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.iceAccent)
                        Text("Playlists")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary.opacity(0.88))
                        Spacer()
                        Text("\(app.snapshot.userPlaylists.count)")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(AppTheme.textMuted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isIPodPlaylistsExpanded {
                    VStack(spacing: 2) {
                        ForEach(app.snapshot.userPlaylists) { pl in
                            let isLinked = app.linkedSpotifyID(for: pl) != nil
                            SidebarNavRow(
                                icon: isLinked ? "arrow.triangle.2.circlepath" : "music.note.list",
                                iconColor: isLinked ? AppTheme.emerald : AppTheme.textSecondary,
                                title: pl.name,
                                badge: "\(pl.memberDBIDs.count)",
                                isSelected: app.selection == .ipodPlaylist(pl.id)
                            ) {
                                app.selection = .ipodPlaylist(pl.id)
                            }
                            .padding(.leading, 14)
                            .contextMenu {
                                Button("Play Playlist") {
                                    let byID = Dictionary(uniqueKeysWithValues: app.snapshot.tracks.map { ($0.dbid, $0) })
                                    let tracks = pl.memberDBIDs.compactMap { byID[$0] }
                                    if let first = tracks.first {
                                        app.playIPodTrack(first, in: tracks)
                                    }
                                }
                                Divider()
                                Button("Rename Playlist…") {
                                    app.renamePlaylistTarget = pl
                                }
                                Button("Back Up Playlist Songs to Mac…") {
                                    let byID = Dictionary(uniqueKeysWithValues: app.snapshot.tracks.map { ($0.dbid, $0) })
                                    let tracks = pl.memberDBIDs.compactMap { byID[$0] }
                                    app.exportTracksToMac(tracks, singlePlaylistName: pl.name)
                                }
                                Divider()
                                Button("Delete Playlist (Keep Songs)", role: .destructive) {
                                    app.deletePlaylist(id: pl.id)
                                }
                                if !pl.memberDBIDs.isEmpty {
                                    Button("Delete Playlist & Songs on iPod…", role: .destructive) {
                                        app.confirmDeletePlaylistWithSongs = pl
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Spotify Section

    private var spotifySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(AppTheme.emerald)
                    .frame(width: 6, height: 6)
                Text("YOUR SPOTIFY")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(AppTheme.textMuted)

                Spacer()

                if let user = app.spotifyUser {
                    Menu {
                        Text("Signed in as \(user.displayName)")
                        Button("Refresh Playlists") {
                            Task { await app.refreshSpotifyPlaylists() }
                        }
                        Divider()
                        Button("Disconnect Spotify", role: .destructive) {
                            app.disconnectSpotify()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(user.displayName)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 3)

            if app.spotifyUser == nil {
                SidebarNavRow(
                    icon: "person.badge.key.fill",
                    iconColor: AppTheme.emerald,
                    title: "Connect Spotify",
                    badge: nil,
                    isSelected: app.selection == .spotifyConnect
                ) {
                    app.selection = .spotifyConnect
                }
            } else {
                ForEach(app.spotifyPlaylists) { playlist in
                    SidebarSpotifyPlaylistRow(
                        playlist: playlist,
                        isLinkedToIPod: app.isSpotifyPlaylistLinked(playlist),
                        isSelected: app.selection == .spotifyPlaylist(playlist.id)
                    ) {
                        app.selection = .spotifyPlaylist(playlist.id)
                        app.loadTracksIfNeeded(for: playlist)
                    }
                }
            }
        }
    }
}

// MARK: - Sidebar Row Components

private struct SidebarNavRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    let badge: String?
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : iconColor)
                    .frame(width: 18)

                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : AppTheme.textPrimary.opacity(0.86))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? .white.opacity(0.85) : AppTheme.textMuted)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.12)
                            : (isHovered ? Color.white.opacity(0.05) : Color.clear)
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct SidebarSpotifyPlaylistRow: View {
    let playlist: SpotifyPlaylist
    let isLinkedToIPod: Bool
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                CoverThumbnail(
                    url: playlist.imageURL,
                    titleSeed: playlist.name,
                    isLikedSongs: playlist.isLikedSongs,
                    size: 26,
                    cornerRadius: 5
                )

                Text(playlist.name)
                    .font(.system(size: 12.8, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : AppTheme.textPrimary.opacity(0.86))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if isLinkedToIPod {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AppTheme.emerald)
                        .help("Synced with iPod")
                }

                Text("\(playlist.trackCount)")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(AppTheme.textMuted)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? AppTheme.emerald.opacity(0.18)
                            : (isHovered ? Color.white.opacity(0.05) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? AppTheme.emerald.opacity(0.35) : .clear, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
