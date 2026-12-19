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
                        let syncedIPodQueue = filteredTracks.compactMap { app.matchingIPodTrack(for: $0) }
                        let indexedFiltered = Array(filteredTracks.enumerated())
                        let syncingRows = indexedFiltered.filter { app.isSpotifyTrackActivelySyncing($0.element.id) }
                        let normalRows = indexedFiltered.filter { !app.isSpotifyTrackActivelySyncing($0.element.id) }
                        let displayRows = syncingRows + normalRows
                        let triggerThreshold = max(0, filteredTracks.count - 15)

                        ForEach(displayRows, id: \.element.id) { originalIndex, track in
                            let matchedIPod = app.matchingIPodTrack(for: track)
                            let isPlayingThis = matchedIPod != nil && app.player.currentTrack?.dbid == matchedIPod?.dbid
                            SpotifyTrackRow(
                                number: originalIndex + 1,
                                track: track,
                                isChecked: selectedTrackIDs.contains(track.id),
                                matchedIPodTrack: matchedIPod,
                                isNowPlaying: isPlayingThis,
                                isAudioPlaying: isPlayingThis && app.player.isPlaying,
                                downloadStage: app.perTrackStages[track.id],
                                onPlayOnIPod: {
                                    if let matchedIPod {
                                        app.playIPodTrack(matchedIPod, in: syncedIPodQueue)
                                    }
                                },
                                onRetryTrack: {
                                    app.retryFailedTrack(track.id)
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
        .onChange(of: playlist.id) { _, _ in
            selectedTrackIDs.removeAll()
            searchText = ""
            app.loadTracksIfNeeded(for: playlist)
        }
        .onAppear {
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
                                .foregroundStyle(alreadyOnIPodCount > 0 ? AppTheme.accent : AppTheme.textSecondary)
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

            // Row 2: Flat Action Toolbar (Zero Wrapping)
            HStack(spacing: 8) {
                let syncLabel: String = {
                    let verb = app.activeSync != nil ? "Queue" : "Sync"
                    if allTracks.isEmpty { return "\(verb) Playlist" }
                    if hasMorePages {
                        return "\(verb) All \(totalPlaylistTrackCount) Songs"
                    }
                    if missingCount == 0 {
                        return app.isSpotifyPlaylistLinked(playlist) ? "Re-Sync Order" : "Mirror Playlist"
                    }
                    return "\(verb) Playlist (\(missingCount) new)"
                }()

                PrimaryActionButton(
                    title: syncLabel,
                    icon: app.activeSync != nil ? "text.append" : "arrow.down.to.line",
                    isDisabled: app.activeDevice == nil || allTracks.isEmpty
                ) {
                    app.syncFullSpotifyPlaylist(playlist)
                }

                if !selectedTrackIDs.isEmpty {
                    let chosen = allTracks.filter { selectedTrackIDs.contains($0.id) }
                    Menu {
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
                    } label: {
                        Label("Add \(chosen.count)", systemImage: "plus")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .tint(AppTheme.textPrimary)
                    .foregroundStyle(AppTheme.textPrimary)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(height: 29)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(AppTheme.bgMain)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(AppTheme.border, lineWidth: 1)
                    )
                    .disabled(app.activeDevice == nil)
                }

                SecondaryActionButton(title: "Refresh", icon: "arrow.clockwise") {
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
        .tracking(0.7)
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

// MARK: - Single Spotify Track Row

private struct SpotifyTrackRow: View {
    let number: Int
    let track: SpotifyTrack
    let isChecked: Bool
    let matchedIPodTrack: IPodTrack?
    let isNowPlaying: Bool
    let isAudioPlaying: Bool
    let downloadStage: TrackDownloadStage?
    let onPlayOnIPod: () -> Void
    let onRetryTrack: () -> Void
    let toggleCheck: () -> Void

    @State private var isHovered = false
    private var isOnIPod: Bool { matchedIPodTrack != nil }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggleCheck) {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isChecked ? AppTheme.accent : AppTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .frame(width: 24)

            if isOnIPod {
                Button(action: onPlayOnIPod) {
                    ZStack {
                        if isHovered {
                            Circle()
                                .fill(AppTheme.accent)
                                .frame(width: 22, height: 22)
                            Image(systemName: isAudioPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(AppTheme.accentFg)
                                .offset(x: isAudioPlaying ? 0 : 0.7)
                        } else if isNowPlaying {
                            AnimatedNowPlayingBars(isPlaying: isAudioPlaying, color: AppTheme.accent)
                        } else {
                            Text("\(number)")
                                .font(.system(size: 11.5))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .frame(width: 26, height: 22)
                }
                .buttonStyle(.plain)
                .help("Play downloaded copy from iPod")
            } else {
                Text("\(number)")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 26, alignment: .trailing)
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

            Text(track.album)
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .frame(width: 175, alignment: .leading)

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
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var statusCell: some View {
        if isOnIPod {
            OnIPodBadge()
        } else if let stage = downloadStage {
            switch stage {
            case .queued:
                Text("Queued")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
            case .matching:
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Matching")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            case .downloading(let p):
                Text("\(Int(p * 100))%")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.accent)
            case .tagging:
                Text("Tagging…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
            case .completed:
                OnIPodBadge()
            case .failed(let msg):
                Button(action: onRetryTrack) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Retry")
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(AppTheme.danger)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(AppTheme.bgSidebar)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(AppTheme.danger.opacity(0.6), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("Failed: \(msg) — Click to retry")
            }
        } else {
            Color.clear
                .frame(height: 1)
        }
    }
}
