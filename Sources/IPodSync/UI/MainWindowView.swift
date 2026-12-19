import SwiftUI
import IPodCore
import SpotifyAudioKit

struct MainWindowView: View {
    @EnvironmentObject var app: AppCoordinator
    @ObservedObject private var player: AudioPlayerManager
    @State private var playlistNameDraft: String = ""

    init() {
        // Temporary dummy until environmentObject is injected; see inner body wrapper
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
        HStack(spacing: 0) {
            SidebarView()

            Rectangle()
                .fill(AppTheme.hairline)
                .frame(width: 1)

            ZStack(alignment: .bottom) {
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 10) {
                    if let backup = app.activeBackup {
                        BackupProgressDrawerView(state: backup)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if let sync = app.activeSync, !app.isSyncQueuePanelExpanded {
                        SyncDrawerView(state: sync)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if let currentTrack = player.currentTrack {
                        NowPlayingBarView(player: player, track: currentTrack)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 14)
            }
            .overlay(alignment: .topTrailing) {
                if !app.isSyncQueuePanelExpanded {
                    collapsedQueueTogglePill
                        .padding(.top, 14)
                        .padding(.trailing, 16)
                }
            }
            .overlay(alignment: .top) {
                if let toast = app.toast {
                    ToastBannerView(toast: toast)
                        .padding(.top, 14)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }

            if app.isSyncQueuePanelExpanded {
                Rectangle()
                    .fill(AppTheme.hairline)
                    .frame(width: 1)

                SyncQueueSidebarView()
                    .transition(.move(edge: .trailing))
            }
        }
        .overlay {
            if app.isSettingsPresented {
                SettingsOverlayModal(updater: app.updater)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .background(AppTheme.canvas)
        .preferredColorScheme(.dark)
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
    private var collapsedQueueTogglePill: some View {
        Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                app.isSyncQueuePanelExpanded = true
            }
        } label: {
            HStack(spacing: 6) {
                if app.activeSync != nil {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "sidebar.trailing")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                if let sync = app.activeSync {
                    Text("Queue \(min(sync.completedCount + 1, sync.totalCount))/\(sync.totalCount)")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                } else {
                    Text(app.syncQueueTracks.isEmpty ? "Queue" : "Queue (\(app.syncQueueTracks.count))")
                        .font(.system(size: 11.5, weight: .semibold))
                }
            }
            .foregroundStyle(app.activeSync != nil ? AppTheme.emeraldSoft : AppTheme.textSecondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(AppTheme.cardElevated.opacity(0.94)))
            .overlay(
                Capsule()
                    .strokeBorder(
                        app.activeSync != nil ? AppTheme.emerald.opacity(0.42) : AppTheme.hairline,
                        lineWidth: 0.8
                    )
            )
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .help("Show Sync Queue Sidebar")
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
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)

            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Playlist name", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { onCommit(trimmed) }
                }

            HStack {
                Spacer()
                GlassActionButton(title: "Cancel", action: onCancel)
                PrimaryEmeraldButton(
                    title: confirmTitle,
                    isDisabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    onCommit(text)
                }
            }
        }
        .padding(22)
        .frame(width: 390)
        .background(AppTheme.cardBg)
        .preferredColorScheme(.dark)
    }
}
