import SwiftUI
import IPodCore
import SpotifyAudioKit

struct MainWindowView: View {
    @EnvironmentObject var app: AppCoordinator
    @ObservedObject private var player: AudioPlayerManager

    init() {
        self._player = ObservedObject(wrappedValue: AudioPlayerManager())
    }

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
        }
    }

    private func playlistEditorSheet(
        title: String,
        subtitle: String,
        confirmTitle: String,
        initialText: String,
        onCommit: @escaping (String) -> Void
    ) -> some View {
        PlaylistPromptModal(
            title: title,
            subtitle: subtitle,
            confirmTitle: confirmTitle,
            initialText: initialText,
            onCancel: {
                app.showNewPlaylistSheet = false
                app.renamePlaylistTarget = nil
            },
            onCommit: { name in
                app.showNewPlaylistSheet = false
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
    @State var text: String
    let onCancel: () -> Void
    let onCommit: (String) -> Void

    init(
        title: String,
        subtitle: String,
        confirmTitle: String,
        initialText: String,
        onCancel: @escaping () -> Void,
        onCommit: @escaping (String) -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.confirmTitle = confirmTitle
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

            TextField("Playlist name", text: $text)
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
