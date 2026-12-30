import SwiftUI
import IPodCore
import SpotifyAudioKit

// MARK: - Spotify Connect Onboarding View (Flat, Zero Gradients)

struct SpotifyConnectView: View {
    @EnvironmentObject var app: AppCoordinator
    @State private var showAdvancedClientID = false

    var body: some View {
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

            VStack(spacing: 20) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AppTheme.bgSidebar)
                        .frame(width: 72, height: 72)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(AppTheme.border, lineWidth: 1)
                        )

                    Image(systemName: "waveform.badge.plus")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                }

                VStack(spacing: 8) {
                    Text("Connect Your Spotify Library")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)

                    Text("Browse your Liked Songs and playlists inside iPod Sync, then mirror full playlists or pick individual tracks onto your iPod.")
                        .font(.system(size: 13))
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .frame(maxWidth: 460)
                }

                PrimaryActionButton(
                    title: app.isAuthenticatingSpotify ? "Waiting for Browser Sign-In…" : "Sign In with Spotify",
                    icon: "arrow.up.forward.app",
                    isLoading: app.isAuthenticatingSpotify
                ) {
                    app.connectSpotify()
                }

                HStack(spacing: 12) {
                    featurePill(icon: "lock.shield", text: "Read-Only PKCE")
                    featurePill(icon: "checkmark.seal", text: "Skips Existing Tracks")
                    featurePill(icon: "hifispeaker", text: "192 kbps MP3")
                }
                .padding(.top, 4)

                VStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showAdvancedClientID.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showAdvancedClientID ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Developer Client ID Settings")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(AppTheme.textSecondary)
                    }
                    .buttonStyle(.plain)

                    if showAdvancedClientID {
                        HStack(spacing: 8) {
                            TextField("Optional custom Spotify Client ID", text: $app.customClientIDInput)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(AppTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(AppTheme.bgSidebar)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(AppTheme.border, lineWidth: 1)
                                )
                                .frame(width: 310)

                            SecondaryActionButton(title: "Save") {
                                app.saveCustomClientID()
                            }
                        }
                        Text("Redirect URI: http://127.0.0.1:8888/callback")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(.top, 6)
            }
            .padding(32)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.bgMain)
    }

    private func featurePill(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(AppTheme.accent)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(AppTheme.bgSidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(AppTheme.border, lineWidth: 1)
        )
    }
}

// MARK: - Spotify Playlist / Liked Songs Browser

struct SpotifyPlaylistDetailView: View {
    @EnvironmentObject var app: AppCoordinator
    let playlist: SpotifyPlaylist

    @State private var searchText: String = ""
    @State private var selectedTrackIDs: Set<String> = []
    @State private var showNewCustomPlaylistPrompt: Bool = false
    @State private var newCustomPlaylistName: String = ""

    private var allTracks: [SpotifyTrack] {
        app.tracksByPlaylistID[playlist.id] ?? []
    }

    private var filteredTracks: [SpotifyTrack] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allTracks }
        return allTracks.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || $0.album.lowercased().contains(q)
        }
    }

    private var alreadyOnIPodCount: Int {
        allTracks.filter { app.isSpotifyTrackOnIPod($0) }.count
    }

    private var cachedOnMacNotOnIPodCount: Int {
        allTracks.filter { !app.isSpotifyTrackOnIPod($0) && app.isSpotifyTrackCachedOnMac($0) }.count
    }

    private var missingCount: Int {
        max(0, allTracks.count - alreadyOnIPodCount)
    }

    private var isLoading: Bool {
        app.loadingPlaylistIDs.contains(playlist.id)
    }

    private var isLoadingMore: Bool {
        app.loadingMorePlaylistIDs.contains(playlist.id)
    }

    private var hasMorePages: Bool {
        app.hasMoreTracksToLoad(for: playlist)
    }

    private var totalPlaylistTrackCount: Int {
        max(allTracks.count, app.totalTracksByPlaylistID[playlist.id] ?? playlist.trackCount)
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeaderPane

            Rectangle()
                .fill(AppTheme.border)
                .frame(height: 1)

            if isLoading && allTracks.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    ProgressView().controlSize(.regular)
                    Text("Loading tracks from Spotify…")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            } else if allTracks.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 26))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text("No songs in this playlist")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            } else {
                tableHeaderBar

                Rectangle()
                    .fill(AppTheme.border)
                    .frame(height: 1)

                ScrollView(.vertical) {
                    LazyVStack(spacing: 1) {
                        let indexedFiltered = Array(filteredTracks.enumerated())
                        let syncingRows = indexedFiltered.filter { app.isSpotifyTrackActivelySyncing($0.element.id) }
                        let normalRows = indexedFiltered.filter { !app.isSpotifyTrackActivelySyncing($0.element.id) }
                        let displayRows = syncingRows + normalRows
                        let triggerThreshold = max(0, filteredTracks.count - 15)

                        ForEach(displayRows, id: \.offset) { originalIndex, track in
                            let matchedIPod = app.matchingIPodTrack(for: track)
                            let isCachedOnMac = app.isSpotifyTrackCachedOnMac(track)
                            let isPlayingIPod = matchedIPod != nil && app.player.currentTrack?.dbid == matchedIPod?.dbid
                            let isPlayingMacCache = matchedIPod == nil && isCachedOnMac && app.player.currentTrack?.dbid == AppCoordinator.syntheticMacPreviewDBID(for: track.id)
                            let isPlayingThis = isPlayingIPod || isPlayingMacCache

                            SpotifyTrackRow(
                                number: originalIndex + 1,
                                track: track,
                                isChecked: selectedTrackIDs.contains(track.id),
                                matchedIPodTrack: matchedIPod,
                                isCachedOnMac: isCachedOnMac,
                                isNowPlaying: isPlayingThis,
                                isAudioPlaying: isPlayingThis && app.player.isPlaying,
                                downloadStage: app.perTrackStages[track.id],
                                onPlayOnIPod: {
                                    app.playSpotifyTrackLocally(track, in: filteredTracks)
                                },
                                onRetryTrack: {
                                    app.retryFailedTrack(track.id)
                                },
                                onOpenAlbum: track.albumID.map { albumID in
                                    {
                                        app.openSpotifyAlbum(
                                            id: albumID,
                                            previewTitle: track.album,
                                            previewArtist: track.albumArtist ?? track.primaryArtist,
                                            previewArtURL: track.albumArtURL,
                                            from: .spotifyPlaylist(playlist.id)
                                        )
                                    }
                                },
                                onSaveToMac: {
                                    app.saveSelectedSpotifyTracksToMac([track])
                                }
                            ) {
                                if selectedTrackIDs.contains(track.id) {
                                    selectedTrackIDs.remove(track.id)
                                } else {
                                    selectedTrackIDs.insert(track.id)
                                }
                            }
                            .onAppear {
                                if hasMorePages && originalIndex >= triggerThreshold {
                                    app.loadMoreTracksIfNeeded(for: playlist)
                                }
                            }
                        }

                        if hasMorePages {
                            HStack(spacing: 10) {
                                if isLoadingMore {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Loading next 100 songs (\(allTracks.count) of \(totalPlaylistTrackCount))…")
                                        .font(.system(size: 12, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textSecondary)
                                } else {
                                    Button {
                                        app.loadMoreTracksIfNeeded(for: playlist)
                                    } label: {
                                        Text("Load next 100 (\(allTracks.count) of \(totalPlaylistTrackCount) loaded)")
                                            .font(.system(size: 12, weight: .medium))
                                            .monospacedDigit()
                                            .foregroundStyle(AppTheme.textPrimary)
                                    }
                                    .buttonStyle(.plain)

                                    Text("·")
                                        .foregroundStyle(AppTheme.textSecondary)

                                    Button {
                                        app.loadAllRemainingTracks(for: playlist)
                                    } label: {
                                        Text("Load All")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(AppTheme.accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .onAppear {
                                app.loadMoreTracksIfNeeded(for: playlist)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .themedOverlayScrollbars()
                }
            }
        }
        .background(AppTheme.bgMain)
        .onChange(of: playlist.id) { _ in
            selectedTrackIDs.removeAll()
            searchText = ""
            app.refreshCachedMacTrackIDs()
            app.loadTracksIfNeeded(for: playlist)
        }
        .onAppear {
            app.refreshCachedMacTrackIDs()
            app.loadTracksIfNeeded(for: playlist)
        }
        .sheet(isPresented: $showNewCustomPlaylistPrompt) {
            newCustomPlaylistModal
                .preferredColorScheme(app.themePreference.preferredColorScheme)
        }
    }

    // MARK: - Flat Top Header Pane (Zero Gradients, Zero Blurred Wash)

    private var topHeaderPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Row 1: Artwork + Metadata + Header-Docked Queue Button
            HStack(alignment: .top, spacing: 14) {
                CoverThumbnail(
                    url: playlist.imageURL,
                    titleSeed: playlist.name,
                    isLikedSongs: playlist.isLikedSongs,
                    size: 58,
                    cornerRadius: 8
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(playlist.name)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)

                        FlatStatusTag(text: playlist.isLikedSongs ? "Spotify Library" : "Spotify")

                        if app.isSpotifyPlaylistLinked(playlist) {
                            FlatStatusTag(text: "Mirrored", showDot: true, accentText: true)
                        }
                    }

                    HStack(spacing: 6) {
                        Text("By \(playlist.ownerName)")
                        Text("·")
                        if hasMorePages && !allTracks.isEmpty {
                            Text("\(allTracks.count) of \(totalPlaylistTrackCount) songs loaded")
                                .monospacedDigit()
                        } else {
                            Text("\(allTracks.isEmpty ? playlist.trackCount : allTracks.count) songs")
                                .monospacedDigit()
                        }
                        if app.activeDevice != nil && !allTracks.isEmpty {
                            Text("·")
                            Text("\(alreadyOnIPodCount) on iPod")
                                .monospacedDigit()
                                .foregroundStyle(alreadyOnIPodCount > 0 ? AppTheme.statusGreen : AppTheme.textSecondary)
                        }
                        if cachedOnMacNotOnIPodCount > 0 {
                            Text("·")
                            Text("\(cachedOnMacNotOnIPodCount) downloaded on Mac")
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.statusOrange)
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

            // Row 2: Minimalist Capsule Pill Toolbar (Zero Wrapping)
            HStack(spacing: 8) {
                let notOnMacCount = allTracks.filter { !app.isSpotifyTrackCachedOnMac($0) }.count
                let syncLabel: String = {
                    if app.activeDevice == nil {
                        if allTracks.isEmpty { return "Save to Mac" }
                        if hasMorePages {
                            return "Save to Mac · \(totalPlaylistTrackCount) songs"
                        }
                        if notOnMacCount == 0 {
                            return "Saved on Mac"
                        }
                        return "Save to Mac · \(notOnMacCount)"
                    }
                    let verb = app.activeSync != nil ? "Queue" : "Sync"
                    if allTracks.isEmpty { return verb }
                    if hasMorePages {
                        return "\(verb) · \(totalPlaylistTrackCount) songs"
                    }
                    if missingCount == 0 {
                        return app.isSpotifyPlaylistLinked(playlist) ? "Re-Sync" : "Mirror"
                    }
                    if cachedOnMacNotOnIPodCount == missingCount {
                        return "\(verb) · \(missingCount) on Mac"
                    }
                    if cachedOnMacNotOnIPodCount > 0 {
                        return "\(verb) · \(cachedOnMacNotOnIPodCount) Mac + \(missingCount - cachedOnMacNotOnIPodCount) new"
                    }
                    return "\(verb) · \(missingCount) new"
                }()

                PrimaryActionButton(
                    title: syncLabel,
                    vectorIcon: app.activeDevice == nil ? .archiveBox : .syncArrows,
                    isDisabled: allTracks.isEmpty
                ) {
                    if app.activeDevice == nil {
                        app.saveSpotifyPlaylistToMac(playlist)
                    } else {
                        app.syncFullSpotifyPlaylist(playlist)
                    }
                }

                if !selectedTrackIDs.isEmpty {
                    let chosen = allTracks.filter { selectedTrackIDs.contains($0.id) }
                    Menu {
                        if app.activeDevice != nil {
                            Button("Add \(chosen.count) Song(s) to All Songs Only") {
                                app.syncSelectedSpotifyTracks(chosen)
                                selectedTrackIDs.removeAll()
                            }

                            let customLists = app.snapshot.userPlaylists.filter { app.linkedSpotifyID(for: $0) == nil }
                            if !customLists.isEmpty {
                                Divider()
                                ForEach(customLists) { customPL in
                                    Button("Add to Custom Playlist “\(customPL.name)”") {
                                        app.syncSelectedSpotifyTracks(chosen, targetCustomPlaylistID: customPL.id)
                                        selectedTrackIDs.removeAll()
                                    }
                                }
                            }

                            Divider()
                            Button("New Custom Playlist with Selection…") {
                                newCustomPlaylistName = "\(playlist.name) Picks"
                                showNewCustomPlaylistPrompt = true
                            }

                            Divider()
                        }

                        Button("Save \(chosen.count) Song(s) to Mac Library") {
                            app.saveSelectedSpotifyTracksToMac(chosen)
                            selectedTrackIDs.removeAll()
                        }
                    } label: {
                        HStack(spacing: 5.5) {
                            CrispVectorIcon(kind: .plus, color: AppTheme.textPrimary, size: 11.5)
                            Text("Add \(chosen.count)")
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
                }

                CircularIconActionButton(
                    icon: .refreshCW,
                    helpText: "Refresh playlist from Spotify"
                ) {
                    app.loadTracksIfNeeded(for: playlist, forceReload: true)
                }

                Spacer(minLength: 6)

                FlatSearchField(placeholder: "Filter tracks…", text: $searchText)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .background(AppTheme.bgSidebar)
    }

    // MARK: - Table Header

    private var tableHeaderBar: some View {
        let allFilteredSelected = !filteredTracks.isEmpty && filteredTracks.allSatisfy { selectedTrackIDs.contains($0.id) }
        return HStack(spacing: 12) {
            Button {
                if allFilteredSelected {
                    for t in filteredTracks { selectedTrackIDs.remove(t.id) }
                } else {
                    for t in filteredTracks { selectedTrackIDs.insert(t.id) }
                }
            } label: {
                Image(systemName: allFilteredSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(allFilteredSelected ? AppTheme.accent : AppTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .frame(width: 24)

            Text("#")
                .frame(width: 26, alignment: .trailing)

            Text("TITLE")
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("ALBUM")
                .frame(width: 175, alignment: .leading)

            Text("STATUS")
                .frame(width: 105, alignment: .trailing)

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

    // MARK: - New Custom Playlist Sheet

    private var newCustomPlaylistModal: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Custom iPod Playlist")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)

            Text("Creates an independent custom playlist on your iPod containing the \(selectedTrackIDs.count) selected song(s). Future Spotify full-playlist syncs won't overwrite it.")
                .font(.system(size: 12.5))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Playlist name", text: $newCustomPlaylistName)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(AppTheme.bgMain)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(AppTheme.border, lineWidth: 1)
                )

            HStack {
                Spacer()
                SecondaryActionButton(title: "Cancel") {
                    showNewCustomPlaylistPrompt = false
                }
                PrimaryActionButton(
                    title: "Create & Sync",
                    isDisabled: newCustomPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    let chosen = allTracks.filter { selectedTrackIDs.contains($0.id) }
                    let targetName = newCustomPlaylistName
                    showNewCustomPlaylistPrompt = false
                    selectedTrackIDs.removeAll()
                    app.syncSelectedSpotifyTracks(chosen, newCustomPlaylistName: targetName)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
        .background(AppTheme.bgSidebar)
    }
}

// MARK: - Spotify Album Browser

struct SpotifyAlbumDetailView: View {
    @EnvironmentObject var app: AppCoordinator
    let album: SpotifyAlbum

    @State private var searchText: String = ""
    @State private var selectedTrackIDs: Set<String> = []
    @State private var showNewCustomPlaylistPrompt: Bool = false
    @State private var newCustomPlaylistName: String = ""

    private var allTracks: [SpotifyTrack] {
        app.tracksByAlbumID[album.id] ?? []
    }

    private var filteredTracks: [SpotifyTrack] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allTracks }
        return allTracks.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
        }
    }

    private var alreadyOnIPodCount: Int {
        allTracks.filter { app.isSpotifyTrackOnIPod($0) }.count
    }

    private var cachedOnMacCount: Int {
        allTracks.filter { app.isSpotifyTrackCachedOnMac($0) }.count
    }

    private var cachedOnMacNotOnIPodCount: Int {
        allTracks.filter { !app.isSpotifyTrackOnIPod($0) && app.isSpotifyTrackCachedOnMac($0) }.count
    }

    private var missingFromIPodCount: Int {
        max(0, allTracks.count - alreadyOnIPodCount)
    }

    private var missingFromMacCount: Int {
        max(0, allTracks.count - cachedOnMacCount)
    }

    private var isLoading: Bool {
        app.loadingAlbumIDs.contains(album.id)
    }

    private var hasMultipleDiscs: Bool {
        Set(allTracks.map(\.discNumber)).count > 1
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeaderPane

            Rectangle()
                .fill(AppTheme.border)
                .frame(height: 1)

            if isLoading && allTracks.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    ProgressView().controlSize(.regular)
                    Text("Loading album from Spotify…")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            } else if allTracks.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "square.stack")
                        .font(.system(size: 26))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text("No tracks found on this album")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            } else {
                tableHeaderBar

                Rectangle()
                    .fill(AppTheme.border)
                    .frame(height: 1)

                ScrollView(.vertical) {
                    LazyVStack(spacing: 1) {
                        let indexedFiltered = Array(filteredTracks.enumerated())
                        let syncingRows = indexedFiltered.filter { app.isSpotifyTrackActivelySyncing($0.element.id) }
                        let normalRows = indexedFiltered.filter { !app.isSpotifyTrackActivelySyncing($0.element.id) }
                        let displayRows = syncingRows + normalRows

                        ForEach(Array(displayRows.enumerated()), id: \.element.element.id) { displayIdx, pair in
                            let track = pair.element
                            let prevDisc: Int? = displayIdx > 0 ? displayRows[displayIdx - 1].element.discNumber : nil
                            if hasMultipleDiscs && syncingRows.isEmpty && (prevDisc == nil || prevDisc != track.discNumber) {
                                HStack(spacing: 6) {
                                    Image(systemName: "opticaldisc")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Text("DISC \(track.discNumber)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .tracking(0.8)
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.top, displayIdx == 0 ? 4 : 12)
                                .padding(.bottom, 4)
                            }

                            let matchedIPod = app.matchingIPodTrack(for: track)
                            let isCachedOnMac = app.isSpotifyTrackCachedOnMac(track)
                            let isPlayingIPod = matchedIPod != nil && app.player.currentTrack?.dbid == matchedIPod?.dbid
                            let isPlayingMacCache = matchedIPod == nil && isCachedOnMac && app.player.currentTrack?.dbid == AppCoordinator.syntheticMacPreviewDBID(for: track.id)
                            let isPlayingThis = isPlayingIPod || isPlayingMacCache

                            SpotifyTrackRow(
                                number: track.trackNumber,
                                track: track,
                                showAlbumColumn: false,
                                isChecked: selectedTrackIDs.contains(track.id),
                                matchedIPodTrack: matchedIPod,
                                isCachedOnMac: isCachedOnMac,
                                isNowPlaying: isPlayingThis,
                                isAudioPlaying: isPlayingThis && app.player.isPlaying,
                                downloadStage: app.perTrackStages[track.id],
                                onPlayOnIPod: {
                                    app.playSpotifyTrackLocally(track, in: filteredTracks)
                                },
                                onRetryTrack: {
                                    app.retryFailedTrack(track.id)
                                },
                                onOpenAlbum: nil,
                                onSaveToMac: {
                                    app.saveSelectedSpotifyTracksToMac([track], albumContext: album)
                                }
                            ) {
                                if selectedTrackIDs.contains(track.id) {
                                    selectedTrackIDs.remove(track.id)
                                } else {
                                    selectedTrackIDs.insert(track.id)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .themedOverlayScrollbars()
                }
            }
        }
        .background(AppTheme.bgMain)
        .onChange(of: album.id) { _ in
            selectedTrackIDs.removeAll()
            searchText = ""
            app.refreshCachedMacTrackIDs()
            app.loadAlbumTracksIfNeeded(for: album)
        }
        .onAppear {
            app.refreshCachedMacTrackIDs()
            app.loadAlbumTracksIfNeeded(for: album)
        }
        .sheet(isPresented: $showNewCustomPlaylistPrompt) {
            newCustomPlaylistModal
                .preferredColorScheme(app.themePreference.preferredColorScheme)
        }
    }

    private var topHeaderPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            if app.previousSelectionBeforeAlbum != nil {
                Button {
                    app.navigateBackFromAlbum()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            HStack(alignment: .top, spacing: 14) {
                CoverThumbnail(
                    url: album.imageURL,
                    titleSeed: album.name,
                    size: 58,
                    cornerRadius: 8
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(album.name)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)

                        FlatStatusTag(text: album.displayTypeLabel)

                        if app.activeDevice != nil && !allTracks.isEmpty && missingFromIPodCount == 0 {
                            FlatStatusTag(text: "On iPod", showDot: true, accentText: true)
                        } else if !allTracks.isEmpty && missingFromMacCount == 0 {
                            FlatStatusTag(text: "Saved on Mac")
                        }
                    }

                    HStack(spacing: 6) {
                        Text(album.artist)
                        if let year = album.releaseYear {
                            Text("·")
                            Text(String(year))
                                .monospacedDigit()
                        }
                        Text("·")
                        Text("\(allTracks.isEmpty ? album.trackCount : allTracks.count) songs")
                            .monospacedDigit()
                        if app.activeDevice != nil && !allTracks.isEmpty {
                            Text("·")
                            Text("\(alreadyOnIPodCount) on iPod")
                                .monospacedDigit()
                                .foregroundStyle(alreadyOnIPodCount > 0 ? AppTheme.statusGreen : AppTheme.textSecondary)
                        }
                        if cachedOnMacNotOnIPodCount > 0 {
                            Text("·")
                            Text("\(cachedOnMacNotOnIPodCount) saved on Mac")
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.statusOrange)
                        } else if app.activeDevice == nil && cachedOnMacCount > 0 {
                            Text("·")
                            Text("\(cachedOnMacCount) saved on Mac")
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.statusOrange)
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

            HStack(spacing: 8) {
                let primaryLabel: String = {
                    if app.activeDevice == nil {
                        if allTracks.isEmpty { return "Save Album" }
                        if missingFromMacCount == 0 { return "Saved on Mac" }
                        return "Save to Mac · \(missingFromMacCount)"
                    }
                    let verb = app.activeSync != nil ? "Queue" : "Sync Album"
                    if allTracks.isEmpty { return verb }
                    if missingFromIPodCount == 0 { return "Synced" }
                    if cachedOnMacNotOnIPodCount == missingFromIPodCount {
                        return "\(verb) · \(missingFromIPodCount) on Mac"
                    }
                    if cachedOnMacNotOnIPodCount > 0 {
                        return "\(verb) · \(cachedOnMacNotOnIPodCount) Mac + \(missingFromIPodCount - cachedOnMacNotOnIPodCount) new"
                    }
                    return "\(verb) · \(missingFromIPodCount)"
                }()

                PrimaryActionButton(
                    title: primaryLabel,
                    vectorIcon: app.activeDevice == nil ? .archiveBox : .syncArrows,
                    isDisabled: allTracks.isEmpty
                ) {
                    if app.activeDevice == nil {
                        app.saveSpotifyAlbumToMac(album)
                    } else {
                        app.syncSpotifyAlbum(album, asPlaylist: false)
                    }
                }

                if app.activeDevice != nil && !allTracks.isEmpty {
                    SecondaryActionButton(
                        title: "Save as Playlist",
                        vectorIcon: .plus
                    ) {
                        app.syncSpotifyAlbum(album, asPlaylist: true)
                    }
                }

                if !selectedTrackIDs.isEmpty {
                    let chosen = allTracks.filter { selectedTrackIDs.contains($0.id) }
                    Menu {
                        if app.activeDevice != nil {
                            Button("Add \(chosen.count) Song(s) to All Songs Only") {
                                app.syncSelectedSpotifyTracks(chosen)
                                selectedTrackIDs.removeAll()
                            }

                            let customLists = app.snapshot.userPlaylists.filter { app.linkedSpotifyID(for: $0) == nil }
                            if !customLists.isEmpty {
                                Divider()
                                ForEach(customLists) { customPL in
                                    Button("Add to Custom Playlist “\(customPL.name)”") {
                                        app.syncSelectedSpotifyTracks(chosen, targetCustomPlaylistID: customPL.id)
                                        selectedTrackIDs.removeAll()
                                    }
                                }
                            }

                            Divider()
                            Button("New Custom Playlist with Selection…") {
                                newCustomPlaylistName = album.name
                                showNewCustomPlaylistPrompt = true
                            }

                            Divider()
                        }

                        Button("Save \(chosen.count) Song(s) to Mac Library") {
                            app.saveSelectedSpotifyTracksToMac(chosen, albumContext: album)
                            selectedTrackIDs.removeAll()
                        }
                    } label: {
                        HStack(spacing: 5.5) {
                            CrispVectorIcon(kind: .plus, color: AppTheme.textPrimary, size: 11.5)
                            Text("Add \(chosen.count)")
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
                }

                CircularIconActionButton(
                    icon: .refreshCW,
                    helpText: "Refresh album from Spotify"
                ) {
                    app.loadAlbumTracksIfNeeded(for: album, forceReload: true)
                }

                Spacer(minLength: 6)

                FlatSearchField(placeholder: "Filter tracks…", text: $searchText)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .background(AppTheme.bgSidebar)
    }

    private var tableHeaderBar: some View {
        let allFilteredSelected = !filteredTracks.isEmpty && filteredTracks.allSatisfy { selectedTrackIDs.contains($0.id) }
        return HStack(spacing: 12) {
            Button {
                if allFilteredSelected {
                    for t in filteredTracks { selectedTrackIDs.remove(t.id) }
                } else {
                    for t in filteredTracks { selectedTrackIDs.insert(t.id) }
                }
            } label: {
                Image(systemName: allFilteredSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(allFilteredSelected ? AppTheme.accent : AppTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .frame(width: 24)

            Text("#")
                .frame(width: 26, alignment: .trailing)

            Text("TITLE")
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("STATUS")
                .frame(width: 105, alignment: .trailing)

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

    private var newCustomPlaylistModal: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Custom iPod Playlist")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)

            Text("Creates an independent custom playlist on your iPod containing the \(selectedTrackIDs.count) selected song(s).")
                .font(.system(size: 12.5))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Playlist name", text: $newCustomPlaylistName)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(AppTheme.bgMain)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(AppTheme.border, lineWidth: 1)
                )

            HStack {
                Spacer()
                SecondaryActionButton(title: "Cancel") {
                    showNewCustomPlaylistPrompt = false
                }
                PrimaryActionButton(
                    title: "Create & Sync",
                    isDisabled: newCustomPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    let chosen = allTracks.filter { selectedTrackIDs.contains($0.id) }
                    let targetName = newCustomPlaylistName
                    showNewCustomPlaylistPrompt = false
                    selectedTrackIDs.removeAll()
                    app.syncSelectedSpotifyTracks(chosen, newCustomPlaylistName: targetName)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
        .background(AppTheme.bgSidebar)
    }
}

// MARK: - Single Spotify Track Row

private struct SpotifyTrackRow: View {
    let number: Int
    let track: SpotifyTrack
    var showAlbumColumn: Bool = true
    let isChecked: Bool
    let matchedIPodTrack: IPodTrack?
    let isCachedOnMac: Bool
    let isNowPlaying: Bool
    let isAudioPlaying: Bool
    let downloadStage: TrackDownloadStage?
    let onPlayOnIPod: () -> Void
    let onRetryTrack: () -> Void
    var onOpenAlbum: (() -> Void)? = nil
    var onSaveToMac: (() -> Void)? = nil
    let toggleCheck: () -> Void

    @State private var isHovered = false
    @State private var isAlbumHovered = false
    private var isOnIPod: Bool { matchedIPodTrack != nil }
    private var isPlayableLocally: Bool { isOnIPod || isCachedOnMac }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggleCheck) {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isChecked ? AppTheme.accent : AppTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .frame(width: 24)

            if isPlayableLocally {
                Button(action: onPlayOnIPod) {
                    ZStack(alignment: .trailing) {
                        if isHovered {
                            Circle()
                                .fill(AppTheme.accent)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    Image(systemName: isAudioPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(AppTheme.accentFg)
                                        .offset(x: isAudioPlaying ? 0 : 0.7)
                                }
                                .frame(width: 26, height: 22, alignment: .trailing)
                        } else if isNowPlaying {
                            AnimatedNowPlayingBars(isPlaying: isAudioPlaying, color: AppTheme.accent)
                                .frame(width: 26, height: 22, alignment: .trailing)
                        } else {
                            Text("\(number)")
                                .font(.system(size: 11.5))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 26, alignment: .trailing)
                        }
                    }
                    .frame(width: 26, height: 22, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .help(isOnIPod ? "Play copy on iPod" : "Play cached MP3 on Mac")
            } else {
                Text("\(number)")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 26, height: 22, alignment: .trailing)
            }

            CoverThumbnail(
                url: track.albumArtURL,
                titleSeed: track.album,
                size: 32,
                cornerRadius: 4
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(track.title)
                        .font(.system(size: 13, weight: isNowPlaying ? .bold : .medium))
                        .foregroundStyle(isNowPlaying ? AppTheme.accent : AppTheme.textPrimary)
                        .lineLimit(1)

                    if track.explicit {
                        Text("E")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 2.5)
                                    .fill(AppTheme.bgHover)
                            )
                    }
                }

                Text(track.artist)
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showAlbumColumn {
                if let onOpenAlbum {
                    Button(action: onOpenAlbum) {
                        Text(track.album)
                            .font(.system(size: 12))
                            .underline(isAlbumHovered)
                            .foregroundStyle(isAlbumHovered ? AppTheme.accent : AppTheme.textSecondary)
                            .lineLimit(1)
                            .frame(width: 175, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .onHover { isAlbumHovered = $0 }
                    .help("Open album “\(track.album)”")
                } else {
                    Text(track.album)
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                        .frame(width: 175, alignment: .leading)
                }
            }

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                statusCell
            }
            .frame(width: 105, alignment: .trailing)

            Text(track.durationFormatted)
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    isChecked || isNowPlaying
                        ? AppTheme.bgActive
                        : (isHovered ? AppTheme.bgHover : Color.clear)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            toggleCheck()
        }
        .contextMenu {
            if let onOpenAlbum {
                Button("Open Album “\(track.album)”") {
                    onOpenAlbum()
                }
            }
            if isPlayableLocally {
                Button(isAudioPlaying ? "Pause" : "Play") {
                    onPlayOnIPod()
                }
            }
            if let onSaveToMac, !isCachedOnMac {
                Button("Save Song to Mac Library") {
                    onSaveToMac()
                }
            }
        }
        .onHover { isHovered = $0 }
    }

    private var rowKnockoutColor: Color {
        if isChecked || isNowPlaying { return AppTheme.bgActive }
        if isHovered { return AppTheme.bgHover }
        return AppTheme.bgMain
    }

    private var statusCell: some View {
        TrackSyncStatusBadge(
            stage: downloadStage,
            isAlreadyOnIPod: isOnIPod,
            isCachedOnMac: isCachedOnMac,
            knockoutColor: rowKnockoutColor,
            onRetry: onRetryTrack
        )
    }
}
