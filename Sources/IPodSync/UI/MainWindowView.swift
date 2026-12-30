import SwiftUI
import IPodCore
import SpotifyAudioKit

struct MainWindowView: View {
    @EnvironmentObject var app: AppCoordinator

    var body: some View {
        MainWindowInnerView(player: app.player)
    }
}

private struct MainWindowInnerView: View {
    @EnvironmentObject var app: AppCoordinator
    @ObservedObject var player: AudioPlayerManager

    var body: some View {
        Group {
            if app.shouldShowOnboardingLanding {
                ZStack(alignment: .bottomTrailing) {
                    OnboardingLandingView()

                    if let toast = app.toast {
                        ToastBannerView(toast: toast) {
                            withAnimation(.easeOut(duration: 0.15)) {
                                app.toast = nil
                            }
                        }
                        .padding(.trailing, 16)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            } else {
                workspaceShell
            }
        }
        .overlay {
            if app.isSettingsPresented {
                SettingsOverlayModal(updater: app.updater)
                    .transition(.opacity)
            }
        }
        .background(AppTheme.bgMain)
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $app.showNewPlaylistSheet) {
            playlistEditorSheet(
                title: "New Custom iPod Playlist",
                subtitle: "Create a custom playlist directly on your iPod. Spotify full-playlist syncs won't affect it.",
                confirmTitle: "Create Playlist",
                initialText: ""
            ) { name in
                app.createCustomPlaylist(name: name)
            }
        }
        .sheet(isPresented: $app.showOpenSpotifyAlbumSheet) {
            playlistEditorSheet(
                title: "Open Spotify Album",
                subtitle: "Paste a Spotify album link (open.spotify.com/album/…) or URI to view and save the full album.",
                confirmTitle: "Open Album",
                initialText: "",
                placeholder: "https://open.spotify.com/album/…"
            ) { input in
                app.openSpotifyAlbum(fromInput: input)
            }
        }
        .sheet(item: $app.renamePlaylistTarget) { target in
            playlistEditorSheet(
                title: "Rename Playlist",
                subtitle: "Enter a new name for “\(target.name)”.",
                confirmTitle: "Save Name",
                initialText: target.name
            ) { newName in
                app.renamePlaylist(id: target.id, newName: newName)
            }
        }
        .sheet(isPresented: $app.showRestoreFromMacLibrarySheet) {
            RestoreFromMacLibraryModal()
                .environmentObject(app)
                .preferredColorScheme(app.themePreference.preferredColorScheme)
        }
        .confirmationDialog(
            "Delete “\(app.confirmDeletePlaylistWithSongs?.name ?? "")” and permanently delete its \(app.confirmDeletePlaylistWithSongs?.memberDBIDs.count ?? 0) song(s) from the iPod?",
            isPresented: Binding(
                get: { app.confirmDeletePlaylistWithSongs != nil },
                set: { if !$0 { app.confirmDeletePlaylistWithSongs = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Playlist & Songs from iPod", role: .destructive) {
                if let target = app.confirmDeletePlaylistWithSongs {
                    app.confirmDeletePlaylistWithSongs = nil
                    app.deletePlaylistAndTracks(id: target.id)
                }
            }
            Button("Delete Playlist Only (Keep Songs)") {
                if let target = app.confirmDeletePlaylistWithSongs {
                    app.confirmDeletePlaylistWithSongs = nil
                    app.deletePlaylist(id: target.id)
                }
            }
            Button("Cancel", role: .cancel) {
                app.confirmDeletePlaylistWithSongs = nil
            }
        } message: {
            Text("Removes the playlist and deletes its audio files off the iPod drive.")
        }
    }

    @ViewBuilder
    private var workspaceShell: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SidebarView()

                Rectangle()
                    .fill(AppTheme.border)
                    .frame(width: 1)

                VStack(spacing: 0) {
                    if let prompt = app.pendingMirroredSyncPrompt {
                        MirroredSyncPromptBanner(
                            prompt: prompt,
                            onSyncNow: { app.acceptPendingMirroredSyncPrompt() },
                            onDismiss: { app.dismissPendingMirroredSyncPrompt() }
                        )
                        Rectangle()
                            .fill(AppTheme.border)
                            .frame(height: 1)
                    }

                    if !app.pendingPlaylistRenames.isEmpty {
                        PlaylistRenamePromptBanner(
                            items: app.pendingPlaylistRenames,
                            onSyncNames: { app.syncMirroredPlaylistNames() },
                            onDismiss: { app.dismissPendingPlaylistRenames() }
                        )
                        Rectangle()
                            .fill(AppTheme.border)
                            .frame(height: 1)
                    }

                    ZStack(alignment: .bottomTrailing) {
                        detailContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if let toast = app.toast {
                            ToastBannerView(toast: toast) {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    app.toast = nil
                                }
                            }
                            .padding(.trailing, 14)
                            .padding(.bottom, 12)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }

                    if let backup = app.activeBackup {
                        Rectangle()
                            .fill(AppTheme.border)
                            .frame(height: 1)
                        BackupProgressDrawerView(state: backup)
                    }

                    if let sync = app.activeSync, !app.isSyncQueuePanelExpanded {
                        Rectangle()
                            .fill(AppTheme.border)
                            .frame(height: 1)
                        SyncDrawerView(state: sync)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if app.isSyncQueuePanelExpanded {
                    Rectangle()
                        .fill(AppTheme.border)
                        .frame(width: 1)

                    SyncQueueSidebarView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Docked bottom player bar anchored flush to the bottom edge
            if let currentTrack = player.currentTrack {
                Rectangle()
                    .fill(AppTheme.border)
                    .frame(height: 1)

                NowPlayingBarView(player: player, track: currentTrack)
            }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch app.selection {
        case .ipodAllSongs:
            IPodDetailView(mode: .allSongs)
        case .ipodPodcasts:
            IPodDetailView(mode: .podcasts)
        case .ipodPlaylist(let id):
            IPodDetailView(mode: .playlist(id))
        case .spotifyConnect:
            SpotifyConnectView()
        case .spotifyPlaylist(let spID):
            if let playlist = app.spotifyPlaylists.first(where: { $0.id == spID }) {
                SpotifyPlaylistDetailView(playlist: playlist)
            } else {
                SpotifyConnectView()
            }
        case .spotifyAlbum(let albumID):
            if let album = app.resolvedSpotifyAlbum(for: albumID) {
                SpotifyAlbumDetailView(album: album)
            } else {
                SpotifyConnectView()
            }
        }
    }

    private func playlistEditorSheet(
        title: String,
        subtitle: String,
        confirmTitle: String,
        initialText: String,
        placeholder: String = "Playlist name",
        onCommit: @escaping (String) -> Void
    ) -> some View {
        PlaylistPromptModal(
            title: title,
            subtitle: subtitle,
            confirmTitle: confirmTitle,
            initialText: initialText,
            placeholder: placeholder,
            onCancel: {
                app.showNewPlaylistSheet = false
                app.showOpenSpotifyAlbumSheet = false
                app.renamePlaylistTarget = nil
            },
            onCommit: { name in
                app.showNewPlaylistSheet = false
                app.showOpenSpotifyAlbumSheet = false
                app.renamePlaylistTarget = nil
                onCommit(name)
            }
        )
        .preferredColorScheme(app.themePreference.preferredColorScheme)
    }
}

private struct MirroredSyncPromptBanner: View {
    let prompt: PendingMirroredSyncPrompt
    let onSyncNow: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.accent)

            HStack(spacing: 5) {
                let count = prompt.totalUniqueMissingSongs
                Text("\(count) new song\(count == 1 ? "" : "s") in \(prompt.playlistListSummary)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            PrimaryActionButton(
                title: "Sync Now",
                icon: "arrow.down.to.line"
            ) {
                onSyncNow()
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(AppTheme.bgSidebar)
    }
}

private struct PlaylistRenamePromptBanner: View {
    let items: [PendingPlaylistRenameItem]
    let onSyncNames: () -> Void
    let onDismiss: () -> Void

    private var messageText: String {
        if items.count == 1, let first = items.first {
            return "Spotify playlist “\(first.currentIPodName)” was renamed to “\(first.upstreamSpotifyName)”."
        }
        let pairs = items.prefix(2).map { "“\($0.currentIPodName)” → “\($0.upstreamSpotifyName)”" }
        let suffix = items.count > 2 ? " +\(items.count - 2) more" : ""
        return "\(items.count) mirrored playlists renamed on Spotify: \(pairs.joined(separator: ", "))\(suffix)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil.line")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.accent)

            Text(messageText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 8)

            SecondaryActionButton(
                title: items.count == 1 ? "Sync Name" : "Sync Names",
                icon: "arrow.triangle.2.circlepath"
            ) {
                onSyncNames()
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Keep current iPod playlist name")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(AppTheme.bgSidebar)
    }
}

private struct PlaylistPromptModal: View {
    let title: String
    let subtitle: String
    let confirmTitle: String
    let placeholder: String
    @State var text: String
    let onCancel: () -> Void
    let onCommit: (String) -> Void

    init(
        title: String,
        subtitle: String,
        confirmTitle: String,
        initialText: String,
        placeholder: String = "Playlist name",
        onCancel: @escaping () -> Void,
        onCommit: @escaping (String) -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.confirmTitle = confirmTitle
        self.placeholder = placeholder
        self._text = State(initialValue: initialText)
        self.onCancel = onCancel
        self.onCommit = onCommit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)

            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField(placeholder, text: $text)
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
                .onSubmit {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { onCommit(trimmed) }
                }

            HStack {
                Spacer()
                SecondaryActionButton(title: "Cancel", action: onCancel)
                PrimaryActionButton(
                    title: confirmTitle,
                    isDisabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    onCommit(text)
                }
            }
        }
        .padding(20)
        .frame(width: 390)
        .background(AppTheme.bgSidebar)
    }
}

private struct RestoreFromMacLibraryModal: View {
    @EnvironmentObject var app: AppCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var availablePlaylists: [MacAudioCacheStore.RestorablePlaylistSummary] = []
    @State private var selectedNames: Set<String> = []
    @State private var searchText: String = ""

    private var filteredPlaylists: [MacAudioCacheStore.RestorablePlaylistSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return availablePlaylists }
        return availablePlaylists.filter { $0.name.lowercased().contains(q) }
    }

    private func isAlreadyOnIPod(_ item: MacAudioCacheStore.RestorablePlaylistSummary) -> Bool {
        if let spID = item.linkedSpotifyPlaylistID,
           let ipodID = app.snapshot.meta.spotifyPlaylistToID[spID],
           app.snapshot.userPlaylists.contains(where: { $0.id == ipodID }) {
            return true
        }
        return app.snapshot.userPlaylists.contains(where: {
            $0.name.caseInsensitiveCompare(item.name) == .orderedSame && $0.memberDBIDs.count >= item.trackCount
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Restore from Mac Library")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(app.macLibraryDirectory.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                FlatSearchField(placeholder: "Filter playlists…", text: $searchText)
            }

            if availablePlaylists.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 24))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text("No backed-up playlists found in your Mac Library yet.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                HStack(spacing: 10) {
                    let notOnIPod = filteredPlaylists.filter { !isAlreadyOnIPod($0) }
                    Button("Select Missing (\(notOnIPod.count))") {
                        for item in notOnIPod {
                            selectedNames.insert(item.name)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.accent)

                    Text("·").foregroundStyle(AppTheme.textSecondary)

                    Button("Select All (\(filteredPlaylists.count))") {
                        for item in filteredPlaylists {
                            selectedNames.insert(item.name)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)

                    if !selectedNames.isEmpty {
                        Text("·").foregroundStyle(AppTheme.textSecondary)
                        Button("Clear") {
                            selectedNames.removeAll()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    }

                    Spacer()

                    Text("\(selectedNames.count) selected")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                }

                ScrollView(.vertical) {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredPlaylists) { item in
                            let checked = selectedNames.contains(item.name)
                            let onIPod = isAlreadyOnIPod(item)
                            Button {
                                if checked {
                                    selectedNames.remove(item.name)
                                } else {
                                    selectedNames.insert(item.name)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(checked ? AppTheme.accent : AppTheme.textSecondary)

                                    Text(item.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)

                                    if item.linkedSpotifyPlaylistID != nil {
                                        FlatStatusTag(text: "Spotify")
                                    }

                                    Spacer()

                                    DownloadedAndIPodStatusIcons(
                                        isDownloaded: true,
                                        isSyncedToIPod: onIPod,
                                        slashKnockoutColor: checked ? AppTheme.bgActive : AppTheme.bgMain,
                                        iconSize: 11.5
                                    )

                                    Text("\(item.trackCount)")
                                        .font(.system(size: 11.5))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .frame(width: 36, alignment: .trailing)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(checked ? AppTheme.bgActive : AppTheme.bgMain)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(AppTheme.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                }
                .frame(height: 300)
            }

            HStack {
                Button("Choose Another Folder…") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        app.promptAndRestoreFromMacBackup()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)

                Spacer()

                SecondaryActionButton(title: "Cancel") {
                    dismiss()
                }

                PrimaryActionButton(
                    title: selectedNames.isEmpty ? "Restore Selected" : "Restore \(selectedNames.count) Playlist\(selectedNames.count == 1 ? "" : "s")",
                    icon: "arrow.down.to.line",
                    isDisabled: selectedNames.isEmpty
                ) {
                    let chosen = selectedNames
                    dismiss()
                    app.restorePlaylistsFromUnifiedMacLibrary(chosen)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(AppTheme.bgSidebar)
        .onAppear {
            availablePlaylists = MacAudioCacheStore.shared.availableMacPlaylists()
        }
    }
}
