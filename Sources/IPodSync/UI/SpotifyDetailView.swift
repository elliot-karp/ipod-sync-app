import SwiftUI
import IPodCore
import SpotifyAudioKit

// MARK: - Spotify Connect Onboarding View

struct SpotifyConnectView: View {
    @EnvironmentObject var app: AppCoordinator
    @State private var showAdvancedClientID = false

    var body: some View {
        ZStack {
            // Moody emerald radial backdrop
            RadialGradient(
                colors: [AppTheme.emerald.opacity(0.18), AppTheme.canvas],
                center: .top,
                startRadius: 20,
                endRadius: 520
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                ZStack {
                    Circle()
                        .fill(AppTheme.emerald.opacity(0.14))
                        .frame(width: 88, height: 88)
                        .overlay(
                            Circle().strokeBorder(AppTheme.emerald.opacity(0.38), lineWidth: 1.2)
                        )
                        .shadow(color: AppTheme.emerald.opacity(0.28), radius: 20)

                    Image(systemName: "waveform.badge.plus")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(AppTheme.emeraldSoft)
                }

                VStack(spacing: 10) {
                    Text("Connect Your Spotify Library")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)

                    Text("Browse your Liked Songs and playlists directly inside iPod Sync,\nthen mirror full playlists or cherry-pick songs straight onto your 4th Gen iPod.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .frame(maxWidth: 480)
                }

                PrimaryEmeraldButton(
                    title: app.isAuthenticatingSpotify ? "Waiting for Browser Sign-In…" : "Sign In with Spotify",
                    icon: "arrow.up.forward.app.fill",
                    isLoading: app.isAuthenticatingSpotify
                ) {
                    app.connectSpotify()
                }

                // Subtle features row
                HStack(spacing: 24) {
                    featurePill(icon: "lock.shield.fill", text: "Read-Only PKCE Login")
                    featurePill(icon: "checkmark.seal.fill", text: "Skips Songs Already on iPod")
                    featurePill(icon: "hifispeaker.fill", text: "4th-Gen 192 kbps MP3 Audio")
                }
                .padding(.top, 8)

                // Collapsible Custom Client ID override if ever needed
                VStack(spacing: 10) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showAdvancedClientID.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showAdvancedClientID ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                            Text("Developer Client ID Settings")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(AppTheme.textMuted)
                    }
                    .buttonStyle(.plain)

                    if showAdvancedClientID {
                        HStack(spacing: 8) {
                            TextField("Optional custom Spotify Client ID (leave blank for built-in)", text: $app.customClientIDInput)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(AppTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(AppTheme.cardElevated)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(AppTheme.hairline, lineWidth: 1)
                                )
                                .frame(width: 340)

                            GlassActionButton(title: "Save") {
                                app.saveCustomClientID()
                            }
                        }
                        Text("Redirect URI: http://127.0.0.1:8888/callback")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(AppTheme.textMuted)
                    }
                }
                .padding(.top, 10)
            }
            .padding(36)
        }
    }

    private func featurePill(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppTheme.emeraldSoft)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.white.opacity(0.04)))
        .overlay(Capsule().strokeBorder(AppTheme.hairline, lineWidth: 0.8))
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

    var body: some View {
        VStack(spacing: 0) {
            heroHeader
            Divider().overlay(AppTheme.hairline)

            if isLoading && allTracks.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    ProgressView().controlSize(.regular)
                    Text("Loading tracks from Spotify…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            } else if allTracks.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 28))
                        .foregroundStyle(AppTheme.textMuted)
                    Text("No songs in this playlist")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            } else {
                tableHeaderBar
                Divider().overlay(AppTheme.hairline)

                ScrollView(.vertical) {
                    LazyVStack(spacing: 1) {
                        let syncedIPodQueue = filteredTracks.compactMap { app.matchingIPodTrack(for: $0) }
                        ForEach(Array(filteredTracks.enumerated()), id: \.element.id) { index, track in
                            let matchedIPod = app.matchingIPodTrack(for: track)
                            let isPlayingThis = matchedIPod != nil && app.player.currentTrack?.dbid == matchedIPod?.dbid
                            SpotifyTrackRow(
                                number: index + 1,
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
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .padding(.bottom, (app.activeSync != nil ? 86 : 16) + (app.player.currentTrack != nil ? 86 : 0))
                }
            }
        }
        .background(AppTheme.canvas)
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
        }
    }

    // MARK: - Ambient Hero Header

    private var heroHeader: some View {
        ZStack(alignment: .bottomLeading) {
            // Ambient blurred cover backdrop
            ZStack {
                if let url = playlist.imageURL {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .scaledToFill()
                                .blur(radius: 68)
                                .opacity(0.38)
                        }
                    }
                } else {
                    LinearGradient(
                        colors: playlist.isLikedSongs
                            ? [Color(red: 0.25, green: 0.14, blue: 0.72).opacity(0.45), AppTheme.canvas]
                            : [AppTheme.emerald.opacity(0.24), AppTheme.canvas],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }

                LinearGradient(
                    colors: [Color.black.opacity(0.18), AppTheme.canvas],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(height: 214)
            .clipped()

            // Foreground Hero Content
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom, spacing: 20) {
                    CoverThumbnail(
                        url: playlist.imageURL,
                        titleSeed: playlist.name,
                        isLikedSongs: playlist.isLikedSongs,
                        size: 118,
                        cornerRadius: 12
                    )
                    .shadow(color: .black.opacity(0.55), radius: 18, y: 8)

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            Text(playlist.isLikedSongs ? "SPOTIFY LIBRARY" : "SPOTIFY PLAYLIST")
                                .font(.system(size: 10.5, weight: .bold))
                                .tracking(1.1)
                                .foregroundStyle(AppTheme.emeraldSoft)

                            if app.isSpotifyPlaylistLinked(playlist) {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 9.5, weight: .bold))
                                    Text("MIRRORED ON IPOD")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .tracking(0.6)
                                }
                                .foregroundStyle(AppTheme.emeraldSoft)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(AppTheme.emerald.opacity(0.16)))
                            }
                        }

                        Text(playlist.name)
                            .font(.system(size: 28, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(2)

                        HStack(spacing: 6) {
                            Text("By \(playlist.ownerName)")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary.opacity(0.85))
                            Text("•")
                                .foregroundStyle(AppTheme.textMuted)
                            Text("\(allTracks.isEmpty ? playlist.trackCount : allTracks.count) songs")
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppTheme.textSecondary)
                            if app.activeDevice != nil && !allTracks.isEmpty {
                                Text("•")
                                    .foregroundStyle(AppTheme.textMuted)
                                Text("\(alreadyOnIPodCount) already on iPod")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(alreadyOnIPodCount > 0 ? AppTheme.emeraldSoft : AppTheme.textSecondary)
                            }
                        }
                    }

                    Spacer()
                }

                // Action Bar
                HStack(spacing: 10) {
                    let syncLabel: String = {
                        let verb = app.activeSync != nil ? "Queue Full Playlist" : "Sync Full Playlist"
                        if allTracks.isEmpty { return verb }
                        if missingCount == 0 {
                            return app.isSpotifyPlaylistLinked(playlist) ? "Up to Date • Re-Sync Order" : "Mirror Playlist (\(allTracks.count) on iPod)"
                        }
                        return "\(verb) (\(missingCount) new)"
                    }()

                    PrimaryEmeraldButton(
                        title: syncLabel,
                        icon: app.activeSync != nil ? "text.append" : "arrow.down.to.line.circle.fill",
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
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 12, weight: .bold))
                                Text("Add \(chosen.count) Selected…")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(AppTheme.iceAccent.opacity(0.24)))
                            .overlay(Capsule().strokeBorder(AppTheme.iceAccent.opacity(0.5), lineWidth: 0.9))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(app.activeDevice == nil)
                    }

                    GlassActionButton(title: "Refresh", icon: "arrow.clockwise") {
                        app.loadTracksIfNeeded(for: playlist, forceReload: true)
                    }

                    Spacer()

                    // Search field
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted)
                        TextField("Filter tracks…", text: $searchText)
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
                    .frame(width: 210)
                    .background(Capsule().fill(Color.white.opacity(0.07)))
                    .overlay(Capsule().strokeBorder(AppTheme.hairline, lineWidth: 0.8))
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
            .padding(.top, 26)
        }
        .frame(height: 214)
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
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(allFilteredSelected ? AppTheme.emerald : AppTheme.textMuted)
            }
            .buttonStyle(.plain)
            .frame(width: 26)

            Text("#")
                .frame(width: 26, alignment: .trailing)

            Text("TITLE")
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("ALBUM")
                .frame(width: 190, alignment: .leading)

            Text("STATUS")
                .frame(width: 115, alignment: .trailing)

            Image(systemName: "clock")
                .frame(width: 50, alignment: .trailing)
        }
        .font(.system(size: 10.5, weight: .bold))
        .tracking(0.8)
        .foregroundStyle(AppTheme.textMuted)
        .padding(.horizontal, 26)
        .padding(.vertical, 9)
        .background(AppTheme.canvas.opacity(0.95))
    }

    // MARK: - New Custom Playlist Sheet

    private var newCustomPlaylistModal: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Custom iPod Playlist")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)

            Text("Creates an independent custom playlist on your iPod containing the \(selectedTrackIDs.count) selected song(s). Future Spotify full-playlist syncs won't overwrite it.")
                .font(.system(size: 12.5))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Playlist name", text: $newCustomPlaylistName)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                GlassActionButton(title: "Cancel") {
                    showNewCustomPlaylistPrompt = false
                }
                PrimaryEmeraldButton(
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
        .padding(22)
        .frame(width: 400)
        .background(AppTheme.cardBg)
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
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isChecked ? AppTheme.emerald : (isHovered ? AppTheme.textSecondary : AppTheme.textMuted.opacity(0.65)))
            }
            .buttonStyle(.plain)
            .frame(width: 26)

            if isOnIPod {
                Button(action: onPlayOnIPod) {
                    ZStack {
                        if isHovered {
                            Circle()
                                .fill(AppTheme.emerald)
                                .frame(width: 24, height: 24)
                            Image(systemName: isAudioPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 9.5, weight: .black))
                                .foregroundStyle(.black)
                                .offset(x: isAudioPlaying ? 0 : 0.7)
                        } else if isNowPlaying {
                            AnimatedNowPlayingBars(isPlaying: isAudioPlaying, color: AppTheme.emeraldSoft)
                        } else {
                            Text("\(number)")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    }
                    .frame(width: 26, height: 24)
                }
                .buttonStyle(.plain)
                .help("Play downloaded copy from iPod")
            } else {
                Text("\(number)")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(AppTheme.textMuted)
                    .frame(width: 26, alignment: .trailing)
            }

            CoverThumbnail(
                url: track.albumArtURL,
                titleSeed: track.album,
                size: 34,
                cornerRadius: 6
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(track.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    if track.explicit {
                        Text("E")
                            .font(.system(size: 8.5, weight: .heavy))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 2.5).fill(Color.white.opacity(0.55)))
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
                .frame(width: 190, alignment: .leading)

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                statusCell
            }
            .frame(width: 115, alignment: .trailing)

            Text(track.durationFormatted)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(AppTheme.textMuted)
                .frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isChecked
                        ? AppTheme.emerald.opacity(0.11)
                        : (isHovered ? Color.white.opacity(0.045) : Color.clear)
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
                    .foregroundStyle(AppTheme.textMuted)
            case .matching:
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Matching")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.iceAccent)
                }
            case .downloading(let p):
                Text("\(Int(p * 100))%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(AppTheme.emeraldSoft)
            case .tagging:
                Text("Tagging…")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AppTheme.emeraldSoft)
            case .completed:
                OnIPodBadge()
            case .failed(let msg):
                Button(action: onRetryTrack) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Retry")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(AppTheme.coralDanger)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(AppTheme.coralDanger.opacity(0.14)))
                    .overlay(Capsule().strokeBorder(AppTheme.coralDanger.opacity(0.35), lineWidth: 0.8))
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
