import SwiftUI
import IPodCore
import SpotifyAudioKit

struct SidebarView: View {
    @EnvironmentObject var app: AppCoordinator
    @State private var isIPodSectionExpanded: Bool = true
    @State private var isSpotifySectionExpanded: Bool = true
    @State private var isIPodPlaylistsExpanded: Bool = false
    @State private var isSpotifyPlaylistsExpanded: Bool = true
    @State private var isSpotifyAlbumsExpanded: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            // Room for macOS window traffic lights
            Spacer().frame(height: 36)

            // 1. Flat 4th-Gen iPod Hardware Card
            hardwareCard
                .padding(.horizontal, 12)
                .padding(.bottom, 12)

            Rectangle()
                .fill(AppTheme.border)
                .frame(height: 1)

            // 2. Navigation Sections
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    ipodSection
                    spotifySection
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }

            Rectangle()
                .fill(AppTheme.border)
                .frame(height: 1)

            // 3. Docked Sidebar Footer: 3-way Theme Toggle + Settings
            sidebarFooter
        }
        .frame(width: 244)
        .background(AppTheme.bgSidebar)
    }

    // MARK: - Compact Hardware Card

    private var hardwareCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let device = app.activeDevice {
                HStack(spacing: 10) {
                    IPod4GArtworkView(
                        isConnected: true,
                        isSyncing: app.activeSync != nil,
                        scale: 0.78
                    )

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(AppTheme.accent)
                                .frame(width: 6, height: 6)
                            Text(device.displayName)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                        }

                        Text(shortGenerationLabel(device.generation))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)

                        Text(deviceCountsLabel)
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        app.ejectActiveIPod()
                    } label: {
                        Image(systemName: "eject.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(AppTheme.bgSidebar)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(AppTheme.border, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Safe Eject \(device.displayName)")
                }

                // Flat Storage Bar
                let total = max(1, device.totalBytes)
                let used = min(total, max(0, device.usedBytes))
                let fraction = Double(used) / Double(total)

                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(AppTheme.bgHover)
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(AppTheme.accent)
                                .frame(width: max(4, geo.size.width * fraction))
                        }
                    }
                    .frame(height: 4)

                    HStack {
                        Text("\(AppTheme.formatBytes(device.freeBytes)) free")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        Text(AppTheme.formatBytes(device.totalBytes))
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    IPod4GArtworkView(isConnected: false, isSyncing: false, scale: 0.78)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("No iPod Connected")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("Plug in over USB to start")
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppTheme.bgMain)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(AppTheme.border, lineWidth: 1)
        )
    }

    private var deviceCountsLabel: String {
        let songs = app.snapshot.musicTracks.count
        let pods = app.snapshot.podcastTracks.count
        if pods == 0 {
            return "\(songs) song\(songs == 1 ? "" : "s")"
        }
        return "\(songs) songs · \(pods) podcasts"
    }

    private func shortGenerationLabel(_ gen: IPodGeneration) -> String {
        switch gen {
        case .first: return "iPod 1st Gen"
        case .second: return "iPod 2nd Gen"
        case .third: return "iPod 3rd Gen"
        case .fourth: return "iPod 4th Gen"
        case .photo: return "iPod Photo"
        case .mini1: return "iPod mini 1st Gen"
        case .mini2: return "iPod mini 2nd Gen"
        case .video1, .video2: return "iPod Video"
        case .classic1, .classic2, .classic3: return "iPod Classic"
        default: return gen.displayName
        }
    }

    // MARK: - On Your iPod Section

    private var ipodSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isIPodSectionExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .rotationEffect(.degrees(isIPodSectionExpanded ? 90 : 0))
                            .frame(width: 10)
                        Text("ON YOUR IPOD")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.9)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isIPodSectionExpanded ? "Collapse On Your iPod" : "Expand On Your iPod")

                Spacer()

                if app.activeDevice != nil {
                    Button {
                        app.showNewPlaylistSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 20, height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(AppTheme.bgHover)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("New Custom Playlist on iPod")
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 4)

            SmoothCollapsible(isExpanded: isIPodSectionExpanded) {
                SidebarNavRow(
                    icon: "music.note",
                    title: "All Songs",
                    badge: app.activeDevice != nil ? "\(app.snapshot.musicTracks.count)" : nil,
                    isSelected: app.selection == .ipodAllSongs
                ) {
                    app.selection = .ipodAllSongs
                }

                SidebarNavRow(
                    icon: "waveform",
                    title: "Podcasts",
                    badge: app.snapshot.podcastTracks.isEmpty ? nil : "\(app.snapshot.podcastTracks.count)",
                    isSelected: app.selection == .ipodPodcasts
                ) {
                    app.selection = .ipodPodcasts
                }

                if !app.snapshot.userPlaylists.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isIPodPlaylistsExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .rotationEffect(.degrees(isIPodPlaylistsExpanded ? 90 : 0))
                                .frame(width: 12)
                            Image(systemName: "music.note.list")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AppTheme.textSecondary)
                            Text("Playlists")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text("\(app.snapshot.userPlaylists.count)")
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    SmoothCollapsible(isExpanded: isIPodPlaylistsExpanded) {
                        let activeIPodIDs = app.activelySyncingIPodPlaylistIDs
                        let orderedIPodPlaylists = app.snapshot.userPlaylists.filter { activeIPodIDs.contains($0.id) }
                            + app.snapshot.userPlaylists.filter { !activeIPodIDs.contains($0.id) }

                        VStack(spacing: 1) {
                            ForEach(orderedIPodPlaylists) { pl in
                                let isLinked = app.linkedSpotifyID(for: pl) != nil
                                let isSyncingNow = activeIPodIDs.contains(pl.id)
                                let upstreamNewName = app.upstreamChangedSpotifyName(for: pl)
                                SidebarNavRow(
                                    icon: isLinked ? "arrow.triangle.2.circlepath" : "music.note.list",
                                    iconAccent: isLinked || isSyncingNow,
                                    title: pl.name,
                                    badge: isSyncingNow ? "SYNCING" : "\(pl.memberDBIDs.count)",
                                    badgeAccent: isSyncingNow,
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
                                    if let upstreamNewName, let spID = app.linkedSpotifyID(for: pl) {
                                        Button("Sync Name from Spotify (“\(upstreamNewName)”)") {
                                            app.syncMirroredPlaylistNames([
                                                PendingPlaylistRenameItem(
                                                    ipodPlaylistID: pl.id,
                                                    spotifyPlaylistID: spID,
                                                    currentIPodName: pl.name,
                                                    upstreamSpotifyName: upstreamNewName
                                                )
                                            ])
                                        }
                                    }
                                    Button("Rename Playlist…") {
                                        app.renamePlaylistTarget = pl
                                    }
                                    Button("Back Up Playlist to Mac Library") {
                                        let byID = Dictionary(uniqueKeysWithValues: app.snapshot.tracks.map { ($0.dbid, $0) })
                                        let tracks = pl.memberDBIDs.compactMap { byID[$0] }
                                        app.exportTracksToMac(tracks, singlePlaylistName: pl.name, singlePlaylistID: pl.id, offloadAfterBackup: false)
                                    }
                                    if !pl.memberDBIDs.isEmpty {
                                        Button("Back Up & Offload Playlist from iPod") {
                                            let byID = Dictionary(uniqueKeysWithValues: app.snapshot.tracks.map { ($0.dbid, $0) })
                                            let tracks = pl.memberDBIDs.compactMap { byID[$0] }
                                            app.exportTracksToMac(tracks, singlePlaylistName: pl.name, singlePlaylistID: pl.id, offloadAfterBackup: true)
                                        }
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
    }

    // MARK: - Spotify Section

    private var spotifySection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isSpotifySectionExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .rotationEffect(.degrees(isSpotifySectionExpanded ? 90 : 0))
                            .frame(width: 10)
                        Text("YOUR SPOTIFY")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.9)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isSpotifySectionExpanded ? "Collapse Your Spotify" : "Expand Your Spotify")

                Spacer()

                if let user = app.spotifyUser {
                    Menu {
                        Text("Signed in as \(user.displayName)")
                        Button("Refresh Library") {
                            Task { await app.refreshSpotifyPlaylists() }
                        }
                        Button("Open Album by Link…") {
                            app.showOpenSpotifyAlbumSheet = true
                        }
                        Divider()
                        Button("Disconnect Spotify", role: .destructive) {
                            app.disconnectSpotify()
                        }
                    } label: {
                        Text(user.displayName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .tint(AppTheme.textSecondary)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 4)

            SmoothCollapsible(isExpanded: isSpotifySectionExpanded) {
                if app.spotifyUser == nil {
                    SidebarNavRow(
                        icon: "person.badge.key",
                        iconAccent: true,
                        title: "Connect Spotify",
                        badge: nil,
                        isSelected: app.selection == .spotifyConnect
                    ) {
                        app.selection = .spotifyConnect
                    }
                } else {
                    let activeSpIDs = app.activelySyncingSpotifyPlaylistIDs
                    let likedPlaylist = app.spotifyPlaylists.first(where: { $0.isLikedSongs })
                    let regularPlaylists = app.spotifyPlaylists.filter { !$0.isLikedSongs }
                    let orderedRegularPlaylists = regularPlaylists.filter { activeSpIDs.contains($0.id) }
                        + regularPlaylists.filter { !activeSpIDs.contains($0.id) }

                    if let liked = likedPlaylist {
                        SidebarSpotifyPlaylistRow(
                            playlist: liked,
                            syncSummary: app.syncSummary(for: liked),
                            isSyncingNow: activeSpIDs.contains(liked.id),
                            isSelected: app.selection == .spotifyPlaylist(liked.id)
                        ) {
                            app.selection = .spotifyPlaylist(liked.id)
                            app.loadTracksIfNeeded(for: liked)
                        }
                    }

                    // Collapsible Spotify Playlists subsection
                    if !orderedRegularPlaylists.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isSpotifyPlaylistsExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .rotationEffect(.degrees(isSpotifyPlaylistsExpanded ? 90 : 0))
                                    .frame(width: 12)
                                Image(systemName: "music.note.list")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(AppTheme.textSecondary)
                                Text("Playlists")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                Text("\(orderedRegularPlaylists.count)")
                                    .font(.system(size: 11))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        SmoothCollapsible(isExpanded: isSpotifyPlaylistsExpanded) {
                            VStack(spacing: 1) {
                                ForEach(orderedRegularPlaylists) { playlist in
                                    SidebarSpotifyPlaylistRow(
                                        playlist: playlist,
                                        syncSummary: app.syncSummary(for: playlist),
                                        isSyncingNow: activeSpIDs.contains(playlist.id),
                                        isSelected: app.selection == .spotifyPlaylist(playlist.id)
                                    ) {
                                        app.selection = .spotifyPlaylist(playlist.id)
                                        app.loadTracksIfNeeded(for: playlist)
                                    }
                                    .padding(.leading, 10)
                                }
                            }
                        }
                    }

                    // Collapsible Saved Albums subsection (+ quick Open Album by Link button)
                    let activeAlbumIDs = app.activelySyncingSpotifyAlbumIDs
                    let orderedAlbums = app.spotifyAlbums.filter { activeAlbumIDs.contains($0.id) }
                        + app.spotifyAlbums.filter { !activeAlbumIDs.contains($0.id) }

                    HStack(spacing: 4) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isSpotifyAlbumsExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .rotationEffect(.degrees(isSpotifyAlbumsExpanded ? 90 : 0))
                                    .frame(width: 12)
                                Image(systemName: "square.stack")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(AppTheme.textSecondary)
                                Text("Albums")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                if !orderedAlbums.isEmpty {
                                    Text("\(orderedAlbums.count)")
                                        .font(.system(size: 11))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .padding(.leading, 8)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            app.showOpenSpotifyAlbumSheet = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 20, height: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(AppTheme.bgHover)
                                )
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 4)
                        .help("Open Spotify Album by Link…")
                    }

                    SmoothCollapsible(isExpanded: isSpotifyAlbumsExpanded) {
                        if orderedAlbums.isEmpty {
                            Button {
                                app.showOpenSpotifyAlbumSheet = true
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "link")
                                        .font(.system(size: 11))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Text("Open album by link…")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Spacer()
                                }
                                .padding(.leading, 22)
                                .padding(.trailing, 8)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            VStack(spacing: 1) {
                                ForEach(orderedAlbums) { album in
                                    SidebarSpotifyAlbumRow(
                                        album: album,
                                        syncSummary: app.syncSummary(for: album),
                                        isSyncingNow: activeAlbumIDs.contains(album.id),
                                        isSelected: app.selection == .spotifyAlbum(album.id)
                                    ) {
                                        app.openSpotifyAlbum(id: album.id, from: nil)
                                    }
                                    .padding(.leading, 10)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Sidebar Footer (Theme Switcher + Settings)

    private var sidebarFooter: some View {
        HStack(spacing: 8) {
            ThemeSegmentedControl(selection: $app.themePreference)

            Button {
                if app.isSettingsPresented {
                    app.closeSettings()
                } else {
                    app.openSettings(tab: .appearance)
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(AppTheme.bgMain)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(AppTheme.border, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }
}

// MARK: - Smooth Accordion Container

private struct SmoothCollapsible<Content: View>: View {
    let isExpanded: Bool
    @ViewBuilder let content: () -> Content

    @State private var measuredHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        measuredHeight = geo.size.height
                    }
                    .onChange(of: geo.size.height) { newHeight in
                        measuredHeight = newHeight
                    }
            }
        )
        .frame(
            height: isExpanded ? (measuredHeight > 0 ? measuredHeight : nil) : 0,
            alignment: .top
        )
        .opacity(isExpanded ? 1 : 0)
        .clipped()
        .allowsHitTesting(isExpanded)
    }
}

// MARK: - Flat Sidebar Row Components

private struct SidebarNavRow: View {
    let icon: String
    var iconAccent: Bool = false
    let title: String
    let badge: String?
    var badgeAccent: Bool = false
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected || iconAccent ? AppTheme.accent : AppTheme.textSecondary)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badge {
                    Text(badge)
                        .font(.system(size: badgeAccent ? 9.5 : 11, weight: badgeAccent ? .semibold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(badgeAccent ? AppTheme.accent : AppTheme.textSecondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? AppTheme.bgActive
                            : (isHovered ? AppTheme.bgHover : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct SidebarSpotifyPlaylistRow: View {
    let playlist: SpotifyPlaylist
    let syncSummary: AppCoordinator.SpotifyPlaylistSyncSummary
    var isSyncingNow: Bool = false
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    private var rowBackgroundColor: Color {
        if isSelected { return AppTheme.bgActive }
        if isHovered { return AppTheme.bgHover }
        return AppTheme.bgSidebar
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                CoverThumbnail(
                    url: playlist.imageURL,
                    titleSeed: playlist.name,
                    isLikedSongs: playlist.isLikedSongs,
                    size: 24,
                    cornerRadius: 4
                )

                Text(playlist.name)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if isSyncingNow {
                    Text("SYNCING")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                } else {
                    HStack(spacing: 6) {
                        if syncSummary.isDownloadedOnMac {
                            DownloadedAndIPodStatusIcons(
                                isDownloaded: true,
                                isSyncedToIPod: syncSummary.isSyncedToIPod,
                                slashKnockoutColor: rowBackgroundColor,
                                iconSize: 11.5,
                                downloadHelp: "\(syncSummary.cachedOnMacCount) of \(max(1, syncSummary.totalCount)) song(s) downloaded on this Mac",
                                ipodHelp: syncSummary.isSyncedToIPod
                                    ? "Synced to connected iPod (\(syncSummary.onIPodCount) song(s))"
                                    : (syncSummary.onIPodCount > 0
                                        ? "\(syncSummary.onIPodCount) of \(syncSummary.totalCount) synced to iPod"
                                        : "Downloaded on Mac — not synced to connected iPod yet")
                            )
                        }

                        Text("\(playlist.trackCount)")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? AppTheme.bgActive
                            : (isHovered ? AppTheme.bgHover : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct SidebarSpotifyAlbumRow: View {
    let album: SpotifyAlbum
    let syncSummary: AppCoordinator.SpotifyPlaylistSyncSummary
    var isSyncingNow: Bool = false
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    private var rowBackgroundColor: Color {
        if isSelected { return AppTheme.bgActive }
        if isHovered { return AppTheme.bgHover }
        return AppTheme.bgSidebar
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                CoverThumbnail(
                    url: album.imageURL,
                    titleSeed: album.name,
                    size: 24,
                    cornerRadius: 4
                )

                VStack(alignment: .leading, spacing: 0.5) {
                    Text(album.name)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    Text(album.artist)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isSyncingNow {
                    Text("SYNCING")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                } else {
                    HStack(spacing: 6) {
                        if syncSummary.isDownloadedOnMac {
                            DownloadedAndIPodStatusIcons(
                                isDownloaded: true,
                                isSyncedToIPod: syncSummary.isSyncedToIPod,
                                slashKnockoutColor: rowBackgroundColor,
                                iconSize: 11.5,
                                downloadHelp: "\(syncSummary.cachedOnMacCount) of \(max(1, syncSummary.totalCount)) song(s) saved on this Mac",
                                ipodHelp: syncSummary.isSyncedToIPod
                                    ? "All \(syncSummary.onIPodCount) song(s) on connected iPod"
                                    : (syncSummary.onIPodCount > 0
                                        ? "\(syncSummary.onIPodCount) of \(syncSummary.totalCount) on connected iPod"
                                        : "Saved on Mac — not synced to connected iPod yet")
                            )
                        }

                        if album.trackCount > 0 {
                            Text("\(album.trackCount)")
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 24, alignment: .trailing)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? AppTheme.bgActive
                            : (isHovered ? AppTheme.bgHover : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(album.name) — \(album.artist)")
        .onHover { isHovered = $0 }
    }
}
