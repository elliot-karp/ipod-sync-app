import SwiftUI
import UniformTypeIdentifiers
import IPodCore
import SpotifyAudioKit

enum IPodViewMode: Equatable {
    case allSongs
    case podcasts
    case playlist(UInt64)
}

enum IPodBrowseLayout: String {
    case playlistTree
    case flatList
}

struct IPodDetailView: View {
    @EnvironmentObject var app: AppCoordinator
    let mode: IPodViewMode

    var body: some View {
        IPodDetailInnerView(mode: mode, player: app.player)
    }
}

private struct PlaylistDirectoryNode: Identifiable {
    let id: String
    let playlistID: UInt64?
    let name: String
    let linkedSpotifyID: String?
    let missingFromSpotifyCount: Int?
    let isUnsortedBucket: Bool
    let tracks: [IPodTrack]

    var isLinkedSpotify: Bool { linkedSpotifyID != nil }

    var totalBytes: Int64 {
        tracks.reduce(0) { $0 + Int64($1.fileSize) }
    }
}

private struct IPodDetailInnerView: View {
    @EnvironmentObject var app: AppCoordinator
    let mode: IPodViewMode
    @ObservedObject var player: AudioPlayerManager

    @State private var searchText: String = ""
    @State private var layout: IPodBrowseLayout = .playlistTree
    @State private var expandedFolderIDs: Set<String> = []
    @State private var selectedDBIDs: Set<UInt64> = []
    @State private var isDropTargeted: Bool = false
    @State private var confirmDeleteTracks: Bool = false

    private var currentPlaylist: IPodPlaylist? {
        if case .playlist(let id) = mode {
            return app.snapshot.userPlaylists.first(where: { $0.id == id })
        }
        return nil
    }

    private var baseTracks: [IPodTrack] {
        switch mode {
        case .allSongs:
            return app.snapshot.musicTracks
        case .podcasts:
            return app.snapshot.podcastTracks
        case .playlist(let id):
            guard let pl = app.snapshot.userPlaylists.first(where: { $0.id == id }) else { return [] }
            let byID = Dictionary(uniqueKeysWithValues: app.snapshot.tracks.map { ($0.dbid, $0) })
            return pl.memberDBIDs.compactMap { byID[$0] }
        }
    }

    private var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func matchesSearch(_ track: IPodTrack) -> Bool {
        guard !searchQuery.isEmpty else { return true }
        return (track.title ?? "").lowercased().contains(searchQuery)
            || (track.artist ?? "").lowercased().contains(searchQuery)
            || (track.album ?? "").lowercased().contains(searchQuery)
    }

    private var filteredFlatTracks: [IPodTrack] {
        baseTracks.filter(matchesSearch)
    }

    /// Builds collapsible directory folders for every playlist + an "Unsorted Songs" folder for tracks in no playlist.
    private var directoryNodes: [PlaylistDirectoryNode] {
        let music = app.snapshot.musicTracks
        let musicByID = Dictionary(uniqueKeysWithValues: music.map { ($0.dbid, $0) })
        var assignedIDs = Set<UInt64>()
        var nodes: [PlaylistDirectoryNode] = []

        for pl in app.snapshot.userPlaylists {
            let members = pl.memberDBIDs.compactMap { musicByID[$0] }
            for m in members { assignedIDs.insert(m.dbid) }

            let visibleTracks: [IPodTrack]
            if searchQuery.isEmpty || pl.name.lowercased().contains(searchQuery) {
                visibleTracks = members
            } else {
                visibleTracks = members.filter(matchesSearch)
            }

            if !searchQuery.isEmpty && visibleTracks.isEmpty {
                continue
            }

            let spID = app.linkedSpotifyID(for: pl)
            let missingCount = spID
                .flatMap { id in app.spotifyPlaylists.first(where: { $0.id == id }) }
                .flatMap { app.missingTrackCount(for: $0) }

            nodes.append(
                PlaylistDirectoryNode(
                    id: "pl-\(pl.id)",
                    playlistID: pl.id,
                    name: pl.name,
                    linkedSpotifyID: spID,
                    missingFromSpotifyCount: missingCount,
                    isUnsortedBucket: false,
                    tracks: visibleTracks
                )
            )
        }

        let unsorted = music.filter { !assignedIDs.contains($0.dbid) }.filter(matchesSearch)
        if !unsorted.isEmpty {
            nodes.append(
                PlaylistDirectoryNode(
                    id: "unsorted",
                    playlistID: nil,
                    name: "Unsorted Songs",
                    linkedSpotifyID: nil,
                    missingFromSpotifyCount: nil,
                    isUnsortedBucket: true,
                    tracks: unsorted
                )
            )
        }
        return nodes
    }

    private var useDirectoryView: Bool {
        mode == .allSongs && layout == .playlistTree && !app.snapshot.userPlaylists.isEmpty
    }

    private var totalBytesInView: Int64 {
        baseTracks.reduce(0) { $0 + Int64($1.fileSize) }
    }

    private var bottomInsetHeight: CGFloat {
        var h: CGFloat = 18
        if app.activeBackup != nil { h += 82 }
        if app.activeSync != nil { h += 82 }
        if player.currentTrack != nil { h += 86 }
        return h
    }

    var body: some View {
        ZStack {
            if app.activeDevice == nil {
                unpluggedHeroState
            } else {
                VStack(spacing: 0) {
                    ipodHeroHeader
                    Divider().overlay(AppTheme.hairline)

                    if baseTracks.isEmpty {
                        emptyLibraryState
                    } else if useDirectoryView {
                        directoryTreeView
                    } else {
                        tableHeader
                        Divider().overlay(AppTheme.hairline)

                        ScrollView(.vertical) {
                            LazyVStack(spacing: 1) {
                                ForEach(Array(filteredFlatTracks.enumerated()), id: \.element.dbid) { index, track in
                                    let isNowPlayingTrack = player.currentTrack?.dbid == track.dbid
                                    IPodTrackRow(
                                        number: index + 1,
                                        track: track,
                                        isSelected: selectedDBIDs.contains(track.dbid),
                                        isNowPlaying: isNowPlayingTrack,
                                        isAudioPlaying: isNowPlayingTrack && player.isPlaying,
                                        customPlaylists: app.snapshot.userPlaylists.filter { app.linkedSpotifyID(for: $0) == nil },
                                        currentPlaylist: currentPlaylist,
                                        onPlayTrack: {
                                            app.playIPodTrack(track, in: filteredFlatTracks)
                                        },
                                        onToggleSelect: {
                                            toggleTrackSelection(track.dbid)
                                        },
                                        onAddToCustomPlaylist: { targetID in
                                            app.addTracksToCustomPlaylist(trackDBIDs: [track.dbid], playlistID: targetID)
                                        },
                                        onExportSingle: {
                                            app.exportTracksToMac([track])
                                        },
                                        onRemoveFromPlaylist: { plID in
                                            app.removeTracksFromPlaylist(trackDBIDs: [track.dbid], playlistID: plID)
                                        },
                                        onDeleteFromIPod: {
                                            selectedDBIDs = [track.dbid]
                                            confirmDeleteTracks = true
                                        }
                                    )
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .padding(.bottom, bottomInsetHeight)
                        }
                    }
                }
            }

            // Drag & Drop Overlay
            if isDropTargeted && app.activeDevice != nil {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black.opacity(0.72))
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(AppTheme.iceAccent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))

                    VStack(spacing: 10) {
                        Image(systemName: mode == .podcasts ? "waveform.badge.plus" : "arrow.down.doc.fill")
                            .font(.system(size: 36, weight: .bold))
                            .foregroundStyle(AppTheme.iceAccent)
                        Text(mode == .podcasts ? "Drop Episodes to Add as Bookmarked Podcasts" : "Drop Audio Files or Folders to Copy Straight to iPod")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                        Text("Supports MP3, M4A, AAC, WAV, and auto-converts FLAC")
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(18)
                .transition(.opacity)
            }
        }
        .background(AppTheme.canvas)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onChange(of: mode) { _, _ in
            selectedDBIDs.removeAll()
            searchText = ""
        }
        .confirmationDialog(
            "Delete \(selectedDBIDs.count) item(s) permanently from the iPod?",
            isPresented: $confirmDeleteTracks,
            titleVisibility: .visible
        ) {
            Button("Delete from iPod", role: .destructive) {
                let target = selectedDBIDs
                selectedDBIDs.removeAll()
                app.deleteTracksFromIPod(dbids: target)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the audio file(s) from the iPod drive and updates iTunesDB.")
        }
    }

    private func toggleTrackSelection(_ dbid: UInt64) {
        if selectedDBIDs.contains(dbid) {
            selectedDBIDs.remove(dbid)
        } else {
            selectedDBIDs.insert(dbid)
        }
    }

    // MARK: - Collapsible Playlist List View

    private var directoryTreeView: some View {
        let nodes = directoryNodes
        let allExpanded = !nodes.isEmpty && nodes.allSatisfy { expandedFolderIDs.contains($0.id) }

        return VStack(spacing: 0) {
            // Clean Playlists Header Bar
            HStack(spacing: 12) {
                Text("PLAYLISTS (\(nodes.count))")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(AppTheme.textMuted)

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if allExpanded {
                            expandedFolderIDs.removeAll()
                        } else {
                            expandedFolderIDs = Set(nodes.map(\.id))
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: allExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(allExpanded ? "Collapse All" : "Expand All")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 9)

            Divider().overlay(AppTheme.hairline)

            ScrollView(.vertical) {
                LazyVStack(spacing: 1) {
                    ForEach(nodes) { node in
                        let isOpen = !searchQuery.isEmpty || expandedFolderIDs.contains(node.id)
                        VStack(spacing: 0) {
                            PlaylistTreeRow(
                                node: node,
                                isExpanded: isOpen,
                                onToggleExpand: {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        if expandedFolderIDs.contains(node.id) {
                                            expandedFolderIDs.remove(node.id)
                                        } else {
                                            expandedFolderIDs.insert(node.id)
                                        }
                                    }
                                },
                                onPlayPlaylist: {
                                    if let first = node.tracks.first {
                                        app.playIPodTrack(first, in: node.tracks)
                                    }
                                },
                                onSyncMirroredSpotify: node.linkedSpotifyID.flatMap { spID in
                                    app.spotifyPlaylists.first(where: { $0.id == spID }).map { spPlaylist in
                                        { app.fetchAndSyncSpotifyPlaylist(spPlaylist) }
                                    }
                                },
                                onExportPlaylist: {
                                    app.exportTracksToMac(node.tracks, singlePlaylistName: node.name)
                                },
                                onRenamePlaylist: {
                                    if let pid = node.playlistID,
                                       let pl = app.snapshot.userPlaylists.first(where: { $0.id == pid }) {
                                        app.renamePlaylistTarget = pl
                                    }
                                },
                                onDeletePlaylistOnly: {
                                    if let pid = node.playlistID {
                                        app.deletePlaylist(id: pid)
                                    }
                                },
                                onDeletePlaylistAndSongs: {
                                    if let pid = node.playlistID,
                                       let pl = app.snapshot.userPlaylists.first(where: { $0.id == pid }) {
                                        app.confirmDeletePlaylistWithSongs = pl
                                    } else {
                                        selectedDBIDs = Set(node.tracks.map(\.dbid))
                                        confirmDeleteTracks = true
                                    }
                                }
                            )

                            if isOpen {
                                if node.tracks.isEmpty {
                                    HStack(spacing: 10) {
                                        Rectangle()
                                            .fill(Color.white.opacity(0.08))
                                            .frame(width: 1, height: 24)
                                            .padding(.leading, 17)
                                        Text("(Empty playlist)")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(AppTheme.textMuted)
                                            .padding(.leading, 8)
                                        Spacer()
                                    }
                                } else {
                                    let playlistRef = node.playlistID.flatMap { pid in
                                        app.snapshot.userPlaylists.first(where: { $0.id == pid })
                                    }
                                    VStack(spacing: 1) {
                                        ForEach(Array(node.tracks.enumerated()), id: \.offset) { idx, track in
                                            let isNowPlayingTrack = player.currentTrack?.dbid == track.dbid
                                            HStack(spacing: 0) {
                                                // Thin vertical indent guide connecting songs to their playlist row
                                                Rectangle()
                                                    .fill(Color.white.opacity(0.09))
                                                    .frame(width: 1)
                                                    .padding(.leading, 17)
                                                    .padding(.trailing, 8)

                                                IPodTrackRow(
                                                    number: idx + 1,
                                                    track: track,
                                                    isSelected: selectedDBIDs.contains(track.dbid),
                                                    isNowPlaying: isNowPlayingTrack,
                                                    isAudioPlaying: isNowPlayingTrack && player.isPlaying,
                                                    customPlaylists: app.snapshot.userPlaylists.filter { app.linkedSpotifyID(for: $0) == nil },
                                                    currentPlaylist: playlistRef,
                                                    onPlayTrack: {
                                                        app.playIPodTrack(track, in: node.tracks)
                                                    },
                                                    onToggleSelect: {
                                                        toggleTrackSelection(track.dbid)
                                                    },
                                                    onAddToCustomPlaylist: { targetID in
                                                        app.addTracksToCustomPlaylist(trackDBIDs: [track.dbid], playlistID: targetID)
                                                    },
                                                    onExportSingle: {
                                                        app.exportTracksToMac([track])
                                                    },
                                                    onRemoveFromPlaylist: { plID in
                                                        app.removeTracksFromPlaylist(trackDBIDs: [track.dbid], playlistID: plID)
                                                    },
                                                    onDeleteFromIPod: {
                                                        selectedDBIDs = [track.dbid]
                                                        confirmDeleteTracks = true
                                                    }
                                                )
                                            }
                                        }
                                    }
                                    .padding(.bottom, 4)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .padding(.bottom, bottomInsetHeight)
            }
        }
    }

    // MARK: - Unplugged Welcome Screen

    private var unpluggedHeroState: some View {
        ZStack {
            RadialGradient(
                colors: [AppTheme.iceAccent.opacity(0.14), AppTheme.canvas],
                center: .center,
                startRadius: 20,
                endRadius: 460
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                IPod4GArtworkView(isConnected: true, isSyncing: false, scale: 1.55)

                VStack(spacing: 8) {
                    Text("Plug in an iPod to get started")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)

                    Text("Connect over 30-pin USB to play songs, back up to your Mac, or sync from Spotify.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .frame(maxWidth: 440)
                }

                HStack(spacing: 12) {
                    if app.spotifyUser == nil {
                        PrimaryEmeraldButton(title: "Connect Spotify While Unplugged", icon: "waveform") {
                            app.selection = .spotifyConnect
                        }
                    } else if let first = app.spotifyPlaylists.first {
                        PrimaryEmeraldButton(title: "Browse Your Spotify Playlists", icon: "music.note.list") {
                            app.selection = .spotifyPlaylist(first.id)
                        }
                    }
                }
            }
            .padding(36)
        }
    }

    // MARK: - Connected Header

    private var ipodHeroHeader: some View {
        let device = app.activeDevice
        let titleText: String = {
            switch mode {
            case .allSongs: return device?.displayName ?? "iPod Library"
            case .podcasts: return "Podcasts"
            case .playlist: return currentPlaylist?.name ?? "Playlist"
            }
        }()
        let isLinkedSpotifyPL: Bool = {
            guard let pl = currentPlaylist else { return false }
            return app.linkedSpotifyID(for: pl) != nil
        }()

        return ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [AppTheme.iceAccent.opacity(0.18), AppTheme.canvas],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(height: 192)

            VStack(alignment: .leading, spacing: 15) {
                HStack(alignment: .center, spacing: 18) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [AppTheme.cardElevated, AppTheme.cardBg],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 92, height: 92)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(AppTheme.specularBorder, lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 12, y: 5)

                        Image(systemName: headerSymbol(isLinked: isLinkedSpotifyPL))
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(isLinkedSpotifyPL ? AppTheme.emeraldSoft : AppTheme.iceAccent)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            RetroLCDStatusPill(
                                text: "4TH GEN • READY"
                            )

                            if currentPlaylist != nil {
                                Text(isLinkedSpotifyPL ? "MIRRORED SPOTIFY PLAYLIST" : "CUSTOM IPOD PLAYLIST")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(0.9)
                                    .foregroundStyle(isLinkedSpotifyPL ? AppTheme.emeraldSoft : AppTheme.iceAccent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        Capsule().fill((isLinkedSpotifyPL ? AppTheme.emerald : AppTheme.iceAccent).opacity(0.14))
                                    )
                            } else if mode == .podcasts {
                                Text("REMEMBERS PLAYBACK POSITION • SKIPS IN SHUFFLE")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(AppTheme.iceAccent)
                            }
                        }

                        Text(titleText)
                            .font(.system(size: 26, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            if mode == .allSongs {
                                Text("\(app.snapshot.userPlaylists.count) playlists")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                                Text("•")
                                    .foregroundStyle(AppTheme.textMuted)
                            }
                            Text("\(baseTracks.count) \(mode == .podcasts ? "episodes" : "songs")")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                            Text("•")
                                .foregroundStyle(AppTheme.textMuted)
                            Text(AppTheme.formatBytes(totalBytesInView))
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    }

                    Spacer()
                }

                // Action Toolbar
                HStack(spacing: 9) {
                    ipodSpotifySyncControl

                    if let firstPlayable = filteredFlatTracks.first {
                        GlassActionButton(
                            title: "Play",
                            icon: "play.fill",
                            tint: AppTheme.emeraldSoft
                        ) {
                            app.playIPodTrack(firstPlayable, in: filteredFlatTracks)
                        }
                    }

                    GlassActionButton(
                        title: mode == .podcasts ? "Add Podcasts…" : "Add Audio…",
                        icon: "plus",
                        tint: .white,
                        isDisabled: app.activeSync != nil
                    ) {
                        app.promptAndImportLocalFiles(
                            asPodcast: mode == .podcasts,
                            targetPlaylistID: currentPlaylist?.id
                        )
                    }

                    if !baseTracks.isEmpty {
                        let exportTargets = selectedDBIDs.isEmpty
                            ? baseTracks
                            : baseTracks.filter { selectedDBIDs.contains($0.dbid) }
                        let backupTitle: String = {
                            if let b = app.activeBackup {
                                return "Backing Up \(min(b.completedCount + 1, b.totalCount))/\(b.totalCount)…"
                            }
                            return selectedDBIDs.isEmpty
                                ? "Back Up to Mac…"
                                : "Back Up \(exportTargets.count)…"
                        }()
                        GlassActionButton(
                            title: backupTitle,
                            icon: app.activeBackup != nil ? "arrow.down.doc.fill" : "square.and.arrow.down",
                            tint: app.activeBackup != nil ? AppTheme.iceAccent : .white,
                            isDisabled: app.activeBackup != nil
                        ) {
                            app.exportTracksToMac(exportTargets, singlePlaylistName: currentPlaylist?.name)
                        }
                    }

                    if !selectedDBIDs.isEmpty {
                        if let pl = currentPlaylist, !isLinkedSpotifyPL {
                            GlassActionButton(
                                title: "Remove from Playlist",
                                icon: "minus.circle",
                                tint: AppTheme.amberWarn
                            ) {
                                let ids = selectedDBIDs
                                selectedDBIDs.removeAll()
                                app.removeTracksFromPlaylist(trackDBIDs: ids, playlistID: pl.id)
                            }
                        }

                        GlassActionButton(
                            title: "Delete \(selectedDBIDs.count) on iPod",
                            icon: "trash",
                            tint: AppTheme.coralDanger
                        ) {
                            confirmDeleteTracks = true
                        }
                    } else if let pl = currentPlaylist {
                        Menu {
                            Button("Delete Playlist Only (Keep Songs)", role: .destructive) {
                                app.deletePlaylist(id: pl.id)
                            }
                            if !pl.memberDBIDs.isEmpty {
                                Button("Delete Playlist & \(pl.memberDBIDs.count) Song(s) on iPod…", role: .destructive) {
                                    app.confirmDeletePlaylistWithSongs = pl
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "trash")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Delete Playlist…")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(AppTheme.coralDanger)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7.5)
                            .background(Capsule().fill(AppTheme.coralDanger.opacity(0.12)))
                            .overlay(Capsule().strokeBorder(AppTheme.coralDanger.opacity(0.32), lineWidth: 0.8))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }

                    Spacer()

                    // Playlists vs All Songs toggle on All Songs
                    if mode == .allSongs && !app.snapshot.userPlaylists.isEmpty {
                        HStack(spacing: 2) {
                            layoutTogglePill(title: "Playlists", icon: "music.note.list", target: .playlistTree)
                            layoutTogglePill(title: "Songs", icon: "list.bullet", target: .flatList)
                        }
                        .padding(3)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                        .overlay(Capsule().strokeBorder(AppTheme.hairline, lineWidth: 0.8))
                    }

                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted)
                        TextField("Search…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppTheme.textPrimary)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(AppTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6.5)
                    .frame(width: 195)
                    .background(Capsule().fill(Color.white.opacity(0.07)))
                    .overlay(Capsule().strokeBorder(AppTheme.hairline, lineWidth: 0.8))
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
            .padding(.top, 20)
        }
        .frame(height: 192)
    }

    @ViewBuilder
    private var ipodSpotifySyncControl: some View {
        if app.spotifyUser == nil {
            PrimaryEmeraldButton(
                title: "Connect Spotify to Sync",
                icon: "arrow.triangle.2.circlepath"
            ) {
                app.selection = .spotifyConnect
            }
        } else if let pl = currentPlaylist,
                  let spID = app.linkedSpotifyID(for: pl),
                  let spPlaylist = app.spotifyPlaylists.first(where: { $0.id == spID }) {
            let missing = app.missingTrackCount(for: spPlaylist)
            let verb = app.activeSync != nil ? "Queue" : "Sync"
            let label: String = {
                if let missing {
                    return missing > 0
                        ? "\(verb) “\(spPlaylist.name)” (\(missing) missing)"
                        : "“\(spPlaylist.name)” Up to Date • Re-Sync"
                }
                return "\(verb) “\(spPlaylist.name)” (\(spPlaylist.trackCount) songs)"
            }()
            PrimaryEmeraldButton(
                title: label,
                icon: "arrow.triangle.2.circlepath"
            ) {
                app.fetchAndSyncSpotifyPlaylist(spPlaylist)
            }
        } else if mode != .podcasts && !app.spotifyPlaylists.isEmpty {
            let linkedPlaylists = app.spotifyPlaylists.filter { app.isSpotifyPlaylistLinked($0) }
            let unlinkedPlaylists = app.spotifyPlaylists.filter { !app.isSpotifyPlaylistLinked($0) }
            let summary = app.totalMissingAcrossMirroredPlaylists
            let verb = app.activeSync != nil ? "Queue" : "Sync"

            let topButtonLabel: String = {
                if linkedPlaylists.count == 1, let only = linkedPlaylists.first {
                    if let missing = app.missingTrackCount(for: only) {
                        return missing > 0
                            ? "\(verb) “\(only.name)” (\(missing) missing)"
                            : "“\(only.name)” Up to Date"
                    }
                    return "\(verb) “\(only.name)”…"
                } else if linkedPlaylists.count > 1 {
                    if summary.missingTrackCount > 0 {
                        return "\(verb) \(linkedPlaylists.count) Mirrored (\(summary.missingTrackCount) missing)"
                    } else if summary.allLoaded {
                        return "\(linkedPlaylists.count) Mirrored • Up to Date"
                    }
                    return "\(verb) \(linkedPlaylists.count) Mirrored Playlists…"
                }
                return "\(verb) Spotify Playlist…"
            }()

            Menu {
                if !linkedPlaylists.isEmpty {
                    let syncAllLabel = summary.missingTrackCount > 0
                        ? "Sync All \(linkedPlaylists.count) Mirrored Playlists (\(summary.missingTrackCount) missing)"
                        : "Re-Sync All \(linkedPlaylists.count) Mirrored Playlists (Up to Date)"
                    Button(syncAllLabel) {
                        app.syncAllMirroredSpotifyPlaylists()
                    }
                    Divider()
                    Section("Mirrored on This iPod") {
                        ForEach(linkedPlaylists) { sp in
                            Button("↻ \(spotifyMenuItemTitle(for: sp))") {
                                app.fetchAndSyncSpotifyPlaylist(sp)
                            }
                        }
                    }
                }

                if !unlinkedPlaylists.isEmpty {
                    if !linkedPlaylists.isEmpty {
                        Divider()
                    }
                    Section("Add Spotify Playlist to iPod") {
                        ForEach(unlinkedPlaylists) { sp in
                            Button("+ \(spotifyMenuItemTitle(for: sp))") {
                                app.fetchAndSyncSpotifyPlaylist(sp)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12, weight: .bold))
                    Text(topButtonLabel)
                        .font(.system(size: 12.5, weight: .bold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 15)
                .padding(.vertical, 8.5)
                .background(
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [AppTheme.emeraldSoft, AppTheme.emerald],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .shadow(color: AppTheme.emerald.opacity(0.32), radius: 10, y: 3)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func spotifyMenuItemTitle(for sp: SpotifyPlaylist) -> String {
        if let missing = app.missingTrackCount(for: sp) {
            if missing == 0 {
                return "\(sp.name) — Up to date (\(sp.trackCount) on iPod)"
            } else {
                let onIPod = max(0, sp.trackCount - missing)
                return onIPod > 0
                    ? "\(sp.name) — \(missing) missing (\(onIPod)/\(sp.trackCount) on iPod)"
                    : "\(sp.name) — \(missing) missing"
            }
        }
        return "\(sp.name) — \(sp.trackCount) songs"
    }

    private func layoutTogglePill(title: String, icon: String, target: IPodBrowseLayout) -> some View {
        let active = layout == target
        return Button {
            layout = target
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(active ? .white : AppTheme.textMuted)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(
                Capsule().fill(active ? Color.white.opacity(0.14) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private func headerSymbol(isLinked: Bool) -> String {
        switch mode {
        case .allSongs: return useDirectoryView ? "music.note.list" : "hifispeaker.2.fill"
        case .podcasts: return "waveform"
        case .playlist: return isLinked ? "arrow.triangle.2.circlepath" : "music.note.list"
        }
    }

    // MARK: - Empty State

    private var emptyLibraryState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: mode == .podcasts ? "waveform.circle" : "music.quarternote.3")
                .font(.system(size: 38))
                .foregroundStyle(AppTheme.textMuted)

            Text(mode == .podcasts ? "No Podcasts on This iPod Yet" : "No Songs Here Yet")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)

            Text(
                mode == .podcasts
                    ? "Drag & drop ad-free Dateline MP3s onto this window to sync them with 4th-Gen playback bookmarking."
                    : "Pick a Spotify playlist from the left sidebar to sync, or drag & drop local MP3/M4A/FLAC files right here."
            )
            .font(.system(size: 13))
            .foregroundStyle(AppTheme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)

            HStack(spacing: 10) {
                GlassActionButton(
                    title: mode == .podcasts ? "Choose Podcast MP3s…" : "Choose Local Audio Files…",
                    icon: "folder.badge.plus"
                ) {
                    app.promptAndImportLocalFiles(asPodcast: mode == .podcasts, targetPlaylistID: currentPlaylist?.id)
                }

                if mode != .podcasts, let firstSP = app.spotifyPlaylists.first {
                    PrimaryEmeraldButton(title: "Browse Spotify Playlists", icon: "waveform") {
                        app.selection = .spotifyPlaylist(firstSP.id)
                    }
                }
            }
            .padding(.top, 4)
            Spacer()
        }
    }

    // MARK: - Table Header (Flat Mode)

    private var tableHeader: some View {
        let allSelected = !filteredFlatTracks.isEmpty && filteredFlatTracks.allSatisfy { selectedDBIDs.contains($0.dbid) }
        return HStack(spacing: 12) {
            Button {
                if allSelected {
                    for t in filteredFlatTracks { selectedDBIDs.remove(t.dbid) }
                } else {
                    for t in filteredFlatTracks { selectedDBIDs.insert(t.dbid) }
                }
            } label: {
                Image(systemName: allSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(allSelected ? AppTheme.iceAccent : AppTheme.textMuted)
            }
            .buttonStyle(.plain)
            .frame(width: 24)

            Text("#")
                .frame(width: 32, alignment: .center)

            Text("TITLE")
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("ALBUM")
                .frame(width: 185, alignment: .leading)

            Text("SIZE")
                .frame(width: 76, alignment: .trailing)

            Image(systemName: "clock")
                .frame(width: 54, alignment: .trailing)
        }
        .font(.system(size: 10.5, weight: .bold))
        .tracking(0.8)
        .foregroundStyle(AppTheme.textMuted)
        .padding(.horizontal, 26)
        .padding(.vertical, 9)
    }

    // MARK: - Drop Handler

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard app.activeDevice != nil else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var droppedURLs: [URL] = []

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    droppedURLs.append(url)
                    lock.unlock()
                } else if let url = item as? URL {
                    lock.lock()
                    droppedURLs.append(url)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            if !droppedURLs.isEmpty {
                app.importLocalURLs(
                    droppedURLs,
                    asPodcast: mode == .podcasts,
                    targetPlaylistID: currentPlaylist?.id
                )
            }
        }
        return true
    }
}

// MARK: - Flat Collapsible Playlist Row

private struct PlaylistTreeRow: View {
    let node: PlaylistDirectoryNode
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onPlayPlaylist: () -> Void
    let onSyncMirroredSpotify: (() -> Void)?
    let onExportPlaylist: () -> Void
    let onRenamePlaylist: () -> Void
    let onDeletePlaylistOnly: () -> Void
    let onDeletePlaylistAndSongs: () -> Void

    @State private var isHovered = false

    private var rowBackground: Color {
        if isHovered {
            return Color.white.opacity(isExpanded ? 0.065 : 0.045)
        }
        return isExpanded ? Color.white.opacity(0.038) : Color.clear
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isExpanded ? AppTheme.textPrimary : AppTheme.textMuted)
                .frame(width: 14, alignment: .center)

            Text(node.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)

            if node.isLinkedSpotify {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(AppTheme.emeraldSoft)
                    .help("Mirrored Spotify Playlist")

                if let missing = node.missingFromSpotifyCount, missing > 0 {
                    Text("\(missing) missing")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.emeraldSoft)
                }
            }

            Spacer(minLength: 12)

            Text("\(node.tracks.count) song\(node.tracks.count == 1 ? "" : "s")")
                .font(.system(size: 11.5))
                .foregroundStyle(AppTheme.textSecondary)

            Text("·")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(AppTheme.textMuted)

            Text(AppTheme.formatBytes(node.totalBytes))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(AppTheme.textMuted)
                .frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(rowBackground)
        )
        .overlay(alignment: .bottom) {
            if isExpanded {
                Rectangle()
                    .fill(Color.white.opacity(0.07))
                    .frame(height: 0.5)
                    .padding(.horizontal, 10)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onToggleExpand()
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            if !node.tracks.isEmpty {
                Button("Play Playlist") { onPlayPlaylist() }
                Button("Back Up Playlist Songs to Mac…") { onExportPlaylist() }
            }
            if let onSyncMirroredSpotify {
                Divider()
                let syncRowLabel: String = {
                    if let m = node.missingFromSpotifyCount {
                        return m > 0 ? "Sync “\(node.name)” with Spotify (\(m) missing)" : "Re-Sync “\(node.name)” with Spotify (Up to date)"
                    }
                    return "Sync “\(node.name)” with Spotify"
                }()
                Button(syncRowLabel) { onSyncMirroredSpotify() }
            }
            if !node.isUnsortedBucket {
                Divider()
                Button("Rename Playlist…") { onRenamePlaylist() }
                Button("Delete Playlist (Keep Songs)", role: .destructive) { onDeletePlaylistOnly() }
                if !node.tracks.isEmpty {
                    Button("Delete Playlist & Songs on iPod…", role: .destructive) { onDeletePlaylistAndSongs() }
                }
            } else if !node.tracks.isEmpty {
                Divider()
                Button("Delete All \(node.tracks.count) Unsorted Songs on iPod…", role: .destructive) {
                    onDeletePlaylistAndSongs()
                }
            }
        }
    }
}

// MARK: - iPod Track Row With Inline Play Button & Equalizer

private struct IPodTrackRow: View {
    let number: Int
    let track: IPodTrack
    let isSelected: Bool
    let isNowPlaying: Bool
    let isAudioPlaying: Bool
    let customPlaylists: [IPodPlaylist]
    let currentPlaylist: IPodPlaylist?
    let onPlayTrack: () -> Void
    let onToggleSelect: () -> Void
    let onAddToCustomPlaylist: (UInt64) -> Void
    let onExportSingle: () -> Void
    let onRemoveFromPlaylist: (UInt64) -> Void
    let onDeleteFromIPod: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggleSelect) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isSelected ? AppTheme.iceAccent : (isHovered ? AppTheme.textSecondary : AppTheme.textMuted.opacity(0.65)))
            }
            .buttonStyle(.plain)
            .frame(width: 24)

            Button(action: onPlayTrack) {
                ZStack {
                    if isHovered {
                        Circle()
                            .fill(isNowPlaying ? AppTheme.emerald : Color.white.opacity(0.14))
                            .frame(width: 26, height: 26)
                        Image(systemName: isAudioPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 10.5, weight: .black))
                            .foregroundStyle(isNowPlaying ? .black : .white)
                            .offset(x: isAudioPlaying ? 0 : 0.8)
                    } else if isNowPlaying {
                        AnimatedNowPlayingBars(
                            isPlaying: isAudioPlaying,
                            color: track.isPodcast ? AppTheme.iceAccent : AppTheme.emeraldSoft
                        )
                    } else {
                        Text("\(number)")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(AppTheme.textMuted)
                    }
                }
                .frame(width: 32, height: 26)
            }
            .buttonStyle(.plain)
            .help(isAudioPlaying ? "Pause" : "Play \(track.title ?? "Track")")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(track.title ?? "Untitled")
                        .font(.system(size: 13, weight: isNowPlaying ? .bold : .semibold))
                        .foregroundStyle(
                            isNowPlaying
                                ? (track.isPodcast ? AppTheme.iceAccent : AppTheme.emeraldSoft)
                                : AppTheme.textPrimary
                        )
                        .lineLimit(1)

                    if track.isPodcast {
                        PodcastBookmarkBadge()
                    }
                }

                HStack(spacing: 6) {
                    Text(track.artist ?? "Unknown Artist")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)

                    if track.bookmarkTimeMs > 0 {
                        Text("• Resumes at \(AppTheme.formatDuration(ms: Int(track.bookmarkTimeMs)))")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(AppTheme.iceAccent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(track.album ?? "—")
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .frame(width: 185, alignment: .leading)

            Text(AppTheme.formatBytes(Int64(track.fileSize)))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(AppTheme.textMuted)
                .frame(width: 76, alignment: .trailing)

            Text(AppTheme.formatDuration(ms: Int(track.durationMs)))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(isNowPlaying ? AppTheme.emeraldSoft : AppTheme.textMuted)
                .frame(width: 54, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isNowPlaying
                        ? (track.isPodcast ? AppTheme.iceAccent : AppTheme.emerald).opacity(0.13)
                        : (isSelected ? AppTheme.iceAccent.opacity(0.12) : (isHovered ? Color.white.opacity(0.045) : Color.clear))
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            onPlayTrack()
        }
        .onTapGesture(count: 1) {
            onToggleSelect()
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(isAudioPlaying ? "Pause" : "Play Track") {
                onPlayTrack()
            }
            Divider()
            if !customPlaylists.isEmpty {
                Menu("Add to Custom Playlist") {
                    ForEach(customPlaylists) { pl in
                        Button(pl.name) {
                            onAddToCustomPlaylist(pl.id)
                        }
                    }
                }
            }
            Button("Back Up Audio File to Mac…") {
                onExportSingle()
            }
            if let currentPlaylist {
                Divider()
                Button("Remove from “\(currentPlaylist.name)”") {
                    onRemoveFromPlaylist(currentPlaylist.id)
                }
            }
            Divider()
            Button("Delete Permanently from iPod…", role: .destructive) {
                onDeleteFromIPod()
            }
        }
    }
}
