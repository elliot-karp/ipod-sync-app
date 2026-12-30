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
    let upstreamChangedSpotifyName: String?
    let isSyncingNow: Bool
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

    private var directoryNodes: [PlaylistDirectoryNode] {
        let music = app.snapshot.musicTracks
        let musicByID = Dictionary(uniqueKeysWithValues: music.map { ($0.dbid, $0) })
        var assignedIDs = Set<UInt64>()
        var nodes: [PlaylistDirectoryNode] = []

        let activeIPodPLIDs = app.activelySyncingIPodPlaylistIDs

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
                    upstreamChangedSpotifyName: app.upstreamChangedSpotifyName(for: pl),
                    isSyncingNow: activeIPodPLIDs.contains(pl.id),
                    isUnsortedBucket: false,
                    tracks: visibleTracks
                )
            )
        }

        // Float actively syncing playlists to the top while syncing; once done, they drop back into their normal order
        nodes = nodes.filter(\.isSyncingNow) + nodes.filter { !$0.isSyncingNow }

        let unsorted = music.filter { !assignedIDs.contains($0.dbid) }.filter(matchesSearch)
        if !unsorted.isEmpty {
            nodes.append(
                PlaylistDirectoryNode(
                    id: "unsorted",
                    playlistID: nil,
                    name: "Unsorted Songs",
                    linkedSpotifyID: nil,
                    missingFromSpotifyCount: nil,
                    upstreamChangedSpotifyName: nil,
                    isSyncingNow: false,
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

    var body: some View {
        ZStack {
            if app.activeDevice == nil {
                unpluggedState
            } else {
                VStack(spacing: 0) {
                    ipodTopHeaderPane

                    Rectangle()
                        .fill(AppTheme.border)
                        .frame(height: 1)

                    if baseTracks.isEmpty {
                        emptyLibraryState
                    } else if useDirectoryView {
                        directoryTreeView
                    } else {
                        tableHeader

                        Rectangle()
                            .fill(AppTheme.border)
                            .frame(height: 1)

                        ScrollView(.vertical) {
                            LazyVStack(spacing: 1) {
                                ForEach(Array(filteredFlatTracks.enumerated()), id: \.element.dbid) { index, track in
                                    let isNowPlayingTrack = player.currentTrack?.dbid == track.dbid
                                    IPodTrackRow(
                                        number: index + 1,
                                        track: track,
                                        coverURL: app.artworkURL(for: track),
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
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .themedOverlayScrollbars()
                        }
                    }
                }
            }

            // Drag & Drop Overlay
            if isDropTargeted && app.activeDevice != nil {
                ZStack {
                    AppTheme.modalScrim
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.bgSidebar)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(AppTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                        )
                        .frame(maxWidth: 460, maxHeight: 180)
                        .overlay {
                            VStack(spacing: 10) {
                                Image(systemName: mode == .podcasts ? "waveform.badge.plus" : "arrow.down.doc")
                                    .font(.system(size: 28, weight: .semibold))
                                    .foregroundStyle(AppTheme.accent)
                                Text(mode == .podcasts ? "Drop Episodes to Add as Podcasts" : "Drop Audio Files or Folders to Copy to iPod")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("Supports MP3, M4A, AAC, WAV, and auto-converts FLAC")
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(20)
                        }
                }
                .transition(.opacity)
            }
        }
        .background(AppTheme.bgMain)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onChange(of: mode) { _ in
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
            HStack(spacing: 12) {
                Text("PLAYLISTS (\(nodes.count))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textSecondary)

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        if allExpanded {
                            expandedFolderIDs.removeAll()
                        } else {
                            expandedFolderIDs = Set(nodes.map(\.id))
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: allExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                            .font(.system(size: 10, weight: .medium))
                        Text(allExpanded ? "Collapse All" : "Expand All")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(AppTheme.bgMain)

            Rectangle()
                .fill(AppTheme.border)
                .frame(height: 1)

            ScrollView(.vertical) {
                LazyVStack(spacing: 1) {
                    ForEach(nodes) { node in
                        let isOpen = !searchQuery.isEmpty || expandedFolderIDs.contains(node.id)
                        VStack(spacing: 0) {
                            PlaylistTreeRow(
                                node: node,
                                isExpanded: isOpen,
                                onToggleExpand: {
                                    withAnimation(.easeInOut(duration: 0.14)) {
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
                                onSyncUpstreamName: {
                                    guard let pid = node.playlistID,
                                          let spID = node.linkedSpotifyID,
                                          let newName = node.upstreamChangedSpotifyName else { return nil }
                                    return {
                                        app.syncMirroredPlaylistNames([
                                            PendingPlaylistRenameItem(
                                                ipodPlaylistID: pid,
                                                spotifyPlaylistID: spID,
                                                currentIPodName: node.name,
                                                upstreamSpotifyName: newName
                                            )
                                        ])
                                    }
                                }(),
                                onExportPlaylist: {
                                    app.exportTracksToMac(
                                        node.tracks,
                                        singlePlaylistName: node.name,
                                        singlePlaylistID: node.playlistID,
                                        offloadAfterBackup: false
                                    )
                                },
                                onExportAndOffloadPlaylist: {
                                    app.exportTracksToMac(
                                        node.tracks,
                                        singlePlaylistName: node.name,
                                        singlePlaylistID: node.playlistID,
                                        offloadAfterBackup: true
                                    )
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
                                            .fill(AppTheme.border)
                                            .frame(width: 1, height: 24)
                                            .padding(.leading, 17)
                                        Text("(Empty playlist)")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(AppTheme.textSecondary)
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
                                                Rectangle()
                                                    .fill(AppTheme.border)
                                                    .frame(width: 1)
                                                    .padding(.leading, 17)
                                                    .padding(.trailing, 8)

                                                IPodTrackRow(
                                                    number: idx + 1,
                                                    track: track,
                                                    coverURL: app.artworkURL(for: track),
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
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .themedOverlayScrollbars()
            }
        }
    }

    // MARK: - Unplugged State (Flat, Zero Gradients)

    private var unpluggedState: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if !app.isSyncQueuePanelExpanded {
                    QueueToggleButton()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            Spacer()

            VStack(spacing: 18) {
                IPod4GArtworkView(isConnected: true, isSyncing: false, scale: 1.45)

                VStack(spacing: 6) {
                    Text("Plug in an iPod to get started")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)

                    Text("Connect over 30-pin USB to play songs, back up to your Mac, or sync from Spotify.")
                        .font(.system(size: 13))
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }

                HStack(spacing: 10) {
                    if app.spotifyUser == nil {
                        PrimaryActionButton(title: "Connect Spotify", icon: "waveform") {
                            app.selection = .spotifyConnect
                        }
                    } else if let first = app.spotifyPlaylists.first {
                        PrimaryActionButton(title: "Browse Spotify Playlists", icon: "music.note.list") {
                            app.selection = .spotifyPlaylist(first.id)
                        }
                    }
                }
            }
            .padding(32)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.bgMain)
    }

    // MARK: - Flat Top Header Pane (Zero Gradients, Zero Wrapping)

    private var ipodTopHeaderPane: some View {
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

        return VStack(alignment: .leading, spacing: 14) {
            // Row 1: Identity + Header-Docked Queue Toggle
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AppTheme.bgMain)
                        .frame(width: 54, height: 54)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(AppTheme.border, lineWidth: 1)
                        )

                    Image(systemName: headerSymbol(isLinked: isLinkedSpotifyPL))
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(titleText)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)

                        FlatStatusTag(text: "4th Gen · Ready", showDot: true)

                        if currentPlaylist != nil {
                            FlatStatusTag(
                                text: isLinkedSpotifyPL ? "Mirrored" : "Custom",
                                accentText: isLinkedSpotifyPL
                            )
                        }
                    }

                    HStack(spacing: 6) {
                        if mode == .allSongs {
                            Text("\(app.snapshot.userPlaylists.count) playlists")
                                .monospacedDigit()
                            Text("·")
                        }
                        Text("\(baseTracks.count) \(mode == .podcasts ? "episodes" : "songs")")
                            .monospacedDigit()
                        Text("·")
                        Text(AppTheme.formatBytes(totalBytesInView))
                            .monospacedDigit()
                        if mode == .podcasts {
                            Text("·")
                            Text("Remembers position")
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer(minLength: 8)

                if !app.isSyncQueuePanelExpanded {
                    QueueToggleButton()
                }
            }

            // Row 2: Flat Action Toolbar (Strictly Single-Line, Zero Wrapping)
            HStack(spacing: 7) {
                ipodSpotifySyncControl

                if let firstPlayable = filteredFlatTracks.first {
                    SecondaryActionButton(
                        title: "Play",
                        vectorIcon: .playTriangle
                    ) {
                        app.playIPodTrack(firstPlayable, in: filteredFlatTracks)
                    }
                }

                SecondaryActionButton(
                    title: mode == .podcasts ? "Add Podcast" : "Add",
                    vectorIcon: .plus,
                    isDisabled: app.activeSync != nil
                ) {
                    app.promptAndImportLocalFiles(
                        asPodcast: mode == .podcasts,
                        targetPlaylistID: currentPlaylist?.id
                    )
                }

                let exportTargets = selectedDBIDs.isEmpty
                    ? baseTracks
                    : baseTracks.filter { selectedDBIDs.contains($0.dbid) }
                let backupTitle: String = {
                    if let b = app.activeBackup {
                        return "Backing Up \(min(b.completedCount + 1, b.totalCount))/\(b.totalCount)"
                    }
                    if exportTargets.isEmpty {
                        return "Backup / Restore"
                    }
                    return selectedDBIDs.isEmpty
                        ? "Backup"
                        : "Backup (\(exportTargets.count))"
                }()
                let targetScopeLabel: String = {
                    if !selectedDBIDs.isEmpty {
                        return "\(exportTargets.count) Selected Song\(exportTargets.count == 1 ? "" : "s")"
                    }
                    if let pl = currentPlaylist {
                        return "“\(pl.name)” (\(exportTargets.count) Song\(exportTargets.count == 1 ? "" : "s"))"
                    }
                    return mode == .podcasts
                        ? "\(exportTargets.count) Podcast\(exportTargets.count == 1 ? "" : "s")"
                        : "All \(exportTargets.count) Song\(exportTargets.count == 1 ? "" : "s")"
                }()

                Menu {
                    if !exportTargets.isEmpty {
                        Button("Back Up \(targetScopeLabel) to Mac Library (Keep on iPod)") {
                            app.exportTracksToMac(
                                exportTargets,
                                singlePlaylistName: currentPlaylist?.name,
                                singlePlaylistID: selectedDBIDs.isEmpty ? currentPlaylist?.id : nil,
                                offloadAfterBackup: false
                            )
                        }

                        Button("Back Up & Offload \(targetScopeLabel) from iPod") {
                            let explicitID = selectedDBIDs.isEmpty ? currentPlaylist?.id : nil
                            selectedDBIDs.removeAll()
                            app.exportTracksToMac(
                                exportTargets,
                                singlePlaylistName: currentPlaylist?.name,
                                singlePlaylistID: explicitID,
                                offloadAfterBackup: true
                            )
                        }

                        Divider()
                    }

                    Button("Restore Playlists from Mac Library…") {
                        app.openRestoreFromMacLibraryPicker()
                    }

                    Button("Restore from Another Folder…") {
                        app.promptAndRestoreFromMacBackup()
                    }

                    if !exportTargets.isEmpty {
                        Divider()
                        Button("Export Copy to Another Folder…") {
                            app.exportTracksToMac(
                                exportTargets,
                                singlePlaylistName: currentPlaylist?.name,
                                singlePlaylistID: selectedDBIDs.isEmpty ? currentPlaylist?.id : nil,
                                offloadAfterBackup: false,
                                chooseCustomDestination: true
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 5.5) {
                        CrispVectorIcon(kind: .archiveBox, color: AppTheme.textPrimary, size: 11.5)
                        Text(backupTitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary)
                            .monospacedDigit()
                            .lineLimit(1)
                        CrispVectorIcon(kind: .chevronDown, color: AppTheme.textSecondary, size: 10)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 12.5)
                    .frame(height: 29)
                    .background(
                        Capsule()
                            .fill(AppTheme.pillChipFill)
                    )
                }
                .menuStyle(.borderlessButton)
                .buttonStyle(.plain)
                .fixedSize()
                .disabled(app.activeBackup != nil || app.activeSync != nil)

                if !selectedDBIDs.isEmpty {
                    if let pl = currentPlaylist, !isLinkedSpotifyPL {
                        SecondaryActionButton(
                            title: "Remove",
                            vectorIcon: .minus
                        ) {
                            let ids = selectedDBIDs
                            selectedDBIDs.removeAll()
                            app.removeTracksFromPlaylist(trackDBIDs: ids, playlistID: pl.id)
                        }
                    }

                    SecondaryActionButton(
                        title: "Delete (\(selectedDBIDs.count))",
                        vectorIcon: .trash,
                        tint: AppTheme.danger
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
                        CrispVectorIcon(kind: .trash, color: AppTheme.danger, size: 12.5)
                            .frame(width: 29, height: 29)
                            .background(
                                Circle()
                                    .fill(AppTheme.pillChipFill)
                            )
                    }
                    .menuStyle(.borderlessButton)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Delete Playlist")
                }

                Spacer(minLength: 6)

                // Segmented Playlists / Songs Control (Strict No-Wrap)
                if mode == .allSongs && !app.snapshot.userPlaylists.isEmpty {
                    HStack(spacing: 2) {
                        layoutToggleSegment(title: "Playlists", target: .playlistTree)
                        layoutToggleSegment(title: "Songs", target: .flatList)
                    }
                    .padding(2.5)
                    .background(
                        Capsule()
                            .fill(AppTheme.pillChipFill)
                    )
                    .fixedSize()
                }

                FlatSearchField(placeholder: "Search…", text: $searchText)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .background(AppTheme.bgSidebar)
    }

    @ViewBuilder
    private var ipodSpotifySyncControl: some View {
        if app.spotifyUser == nil {
            PrimaryActionButton(
                title: "Connect Spotify",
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
                    return missing > 0 ? "\(verb) (\(missing) new)" : "Re-Sync"
                }
                return verb
            }()
            PrimaryActionButton(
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
                        return missing > 0 ? "\(verb) (\(missing) new)" : "Synced"
                    }
                    return "\(verb) Mirrored"
                } else if linkedPlaylists.count > 1 {
                    if summary.missingTrackCount > 0 {
                        return "\(verb) Mirrored (\(summary.missingTrackCount))"
                    }
                    return "\(verb) Mirrored"
                }
                return "\(verb) Spotify"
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
                HStack(spacing: 6) {
                    CrispVectorIcon(kind: .syncArrows, color: AppTheme.pillPrimaryFg, size: 12.5)
                    Text(topButtonLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.pillPrimaryFg)
                        .monospacedDigit()
                        .lineLimit(1)
                    CrispVectorIcon(kind: .chevronDown, color: AppTheme.pillPrimaryFg.opacity(0.78), size: 10)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 14)
                .frame(height: 29)
                .background(
                    Capsule()
                        .fill(AppTheme.pillPrimaryFill)
                )
            }
            .menuStyle(.borderlessButton)
            .buttonStyle(.plain)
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

    private func layoutToggleSegment(title: String, target: IPodBrowseLayout) -> some View {
        let active = layout == target
        return Button {
            layout = target
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(active ? AppTheme.textPrimary : AppTheme.textSecondary)
                .padding(.horizontal, 11)
                .frame(height: 24)
                .background(
                    Capsule()
                        .fill(active ? AppTheme.bgMain : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func headerSymbol(isLinked: Bool) -> String {
        switch mode {
        case .allSongs: return useDirectoryView ? "music.note.list" : "hifispeaker.2"
        case .podcasts: return "waveform"
        case .playlist: return isLinked ? "arrow.triangle.2.circlepath" : "music.note.list"
        }
    }

    // MARK: - Empty State

    private var emptyLibraryState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: mode == .podcasts ? "waveform.circle" : "music.quarternote.3")
                .font(.system(size: 32))
                .foregroundStyle(AppTheme.textSecondary)

            Text(mode == .podcasts ? "No Podcasts on This iPod Yet" : "No Songs Here Yet")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)

            Text(
                mode == .podcasts
                    ? "Drag & drop podcast MP3s onto this window to sync them with 4th-Gen playback bookmarking."
                    : "Pick a Spotify playlist from the sidebar to sync, or drag & drop local MP3/M4A/FLAC files right here."
            )
            .font(.system(size: 12.5))
            .foregroundStyle(AppTheme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)

            HStack(spacing: 10) {
                SecondaryActionButton(
                    title: mode == .podcasts ? "Choose Podcasts…" : "Choose Audio Files…",
                    icon: "folder.badge.plus"
                ) {
                    app.promptAndImportLocalFiles(asPodcast: mode == .podcasts, targetPlaylistID: currentPlaylist?.id)
                }

                SecondaryActionButton(
                    title: "Restore from Backup…",
                    icon: "arrow.uturn.backward.circle"
                ) {
                    app.promptAndRestoreFromMacBackup()
                }

                if mode != .podcasts, let firstSP = app.spotifyPlaylists.first {
                    PrimaryActionButton(title: "Browse Spotify", icon: "waveform") {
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
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(allSelected ? AppTheme.accent : AppTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .frame(width: 22)

            Text("#")
                .frame(width: 30, alignment: .center)

            Text("TITLE")
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("ALBUM")
                .frame(width: 175, alignment: .leading)

            Text("SIZE")
                .frame(width: 72, alignment: .trailing)

            Image(systemName: "clock")
                .frame(width: 48, alignment: .trailing)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .trackingCompat(0.7)
        .foregroundStyle(AppTheme.textSecondary)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(AppTheme.bgMain)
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
    let onSyncUpstreamName: (() -> Void)?
    let onExportPlaylist: () -> Void
    let onExportAndOffloadPlaylist: () -> Void
    let onRenamePlaylist: () -> Void
    let onDeletePlaylistOnly: () -> Void
    let onDeletePlaylistAndSongs: () -> Void

    @State private var isHovered = false

    private var rowBackground: Color {
        if isExpanded {
            return isHovered ? AppTheme.bgActive : AppTheme.bgHover
        }
        return isHovered ? AppTheme.bgHover : Color.clear
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isExpanded ? AppTheme.textPrimary : AppTheme.textSecondary)
                .frame(width: 14, alignment: .center)

            Text(node.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)

            if node.isLinkedSpotify {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .help("Mirrored Spotify Playlist")

                if node.isSyncingNow {
                    FlatStatusTag(text: "Syncing", showDot: true, accentText: true)
                } else if let missing = node.missingFromSpotifyCount, missing > 0 {
                    Text("\(missing) missing")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.accent)
                }

                if let newName = node.upstreamChangedSpotifyName, let onSyncUpstreamName {
                    Button(action: onSyncUpstreamName) {
                        Text("Renamed to “\(newName)” · Sync Name")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(AppTheme.accent)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            } else if node.isSyncingNow {
                FlatStatusTag(text: "Syncing", showDot: true, accentText: true)
            }

            Spacer(minLength: 12)

            Text("\(node.tracks.count) song\(node.tracks.count == 1 ? "" : "s")")
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)

            Text("·")
                .font(.system(size: 11.5))
                .foregroundStyle(AppTheme.textSecondary)

            Text(AppTheme.formatBytes(node.totalBytes))
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(rowBackground)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onToggleExpand()
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            if !node.tracks.isEmpty {
                Button("Play Playlist") { onPlayPlaylist() }
                Button("Back Up Playlist to Mac (Keep on iPod)…") { onExportPlaylist() }
                Button("Back Up & Offload Playlist from iPod…") { onExportAndOffloadPlaylist() }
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
                if let newName = node.upstreamChangedSpotifyName, let onSyncUpstreamName {
                    Button("Sync Name from Spotify (“\(newName)”)") { onSyncUpstreamName() }
                }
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

// MARK: - Flat iPod Track Row

private struct IPodTrackRow: View {
    let number: Int
    let track: IPodTrack
    let coverURL: URL?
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
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .frame(width: 22)

            Button(action: onPlayTrack) {
                ZStack {
                    if isHovered {
                        Circle()
                            .fill(isNowPlaying ? AppTheme.accent : AppTheme.bgActive)
                            .frame(width: 24, height: 24)
                        Image(systemName: isAudioPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(isNowPlaying ? AppTheme.accentFg : AppTheme.textPrimary)
                            .offset(x: isAudioPlaying ? 0 : 0.7)
                    } else if isNowPlaying {
                        AnimatedNowPlayingBars(
                            isPlaying: isAudioPlaying,
                            color: AppTheme.accent
                        )
                    } else {
                        Text("\(number)")
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .frame(width: 30, height: 24)
            }
            .buttonStyle(.plain)
            .help(isAudioPlaying ? "Pause" : "Play \(track.title ?? "Track")")

            CoverThumbnail(
                url: coverURL,
                titleSeed: track.album ?? track.title ?? "",
                isPodcast: track.isPodcast,
                size: 32,
                cornerRadius: 4
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(track.title ?? "Untitled")
                        .font(.system(size: 13, weight: isNowPlaying ? .bold : .medium))
                        .foregroundStyle(isNowPlaying ? AppTheme.accent : AppTheme.textPrimary)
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
                        Text("· Resumes at \(AppTheme.formatDuration(ms: Int(track.bookmarkTimeMs)))")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.accent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(track.album ?? "—")
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .frame(width: 175, alignment: .leading)

            Text(AppTheme.formatBytes(Int64(track.fileSize)))
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 72, alignment: .trailing)

            Text(AppTheme.formatDuration(ms: Int(track.durationMs)))
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(isNowPlaying ? AppTheme.accent : AppTheme.textSecondary)
                .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    isNowPlaying || isSelected
                        ? AppTheme.bgActive
                        : (isHovered ? AppTheme.bgHover : Color.clear)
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
