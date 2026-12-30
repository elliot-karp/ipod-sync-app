import Foundation
import SwiftUI
import AppKit
import Combine
import IPodCore
import SpotifyAudioKit

enum SidebarSelection: Hashable {
    case ipodAllSongs
    case ipodPodcasts
    case ipodPlaylist(UInt64)
    case spotifyConnect
    case spotifyPlaylist(String)
    case spotifyAlbum(String)
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance = "Appearance"
    case ipod = "iPod"
    case spotify = "Spotify"
    case updates = "Updates"
    case storage = "Storage"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .appearance: return "circle.lefthalf.filled"
        case .ipod: return "ipod"
        case .spotify: return "waveform"
        case .updates: return "arrow.triangle.2.circlepath"
        case .storage: return "folder"
        }
    }
}

struct ToastMessage: Identifiable, Equatable {
    enum Kind { case success, info, error }
    let id = UUID()
    let kind: Kind
    let text: String
}

struct ActiveSyncState {
    var headline: String
    var subheadline: String
    var currentCoverURL: URL?
    var completedCount: Int
    var totalCount: Int
    var trackProgress: Double

    var overallFraction: Double {
        guard totalCount > 0 else { return 0 }
        let base = Double(completedCount) + min(1.0, max(0.0, trackProgress))
        return min(1.0, max(0.0, base / Double(totalCount)))
    }
}

struct ActiveBackupState {
    var destinationName: String
    var currentTrackTitle: String
    var completedCount: Int
    var totalCount: Int

    var fraction: Double {
        guard totalCount > 0 else { return 0 }
        return min(1.0, max(0.0, Double(completedCount) / Double(totalCount)))
    }
}

struct PendingMirroredSyncPrompt: Equatable {
    struct PlaylistDelta: Equatable, Identifiable {
        let playlist: SpotifyPlaylist
        let missingCount: Int
        var id: String { playlist.id }
    }

    let playlists: [PlaylistDelta]
    let totalUniqueMissingSongs: Int

    /// e.g. `"“On spruce st.” (2), “bee” (1)"`
    var playlistListSummary: String {
        let formatted = playlists.prefix(3).map { "“\($0.playlist.name)” (\($0.missingCount))" }
        if playlists.count <= 3 {
            return formatted.joined(separator: ", ")
        }
        return formatted.joined(separator: ", ") + " +\(playlists.count - 3) more"
    }
}

struct PendingPlaylistRenameItem: Equatable, Identifiable {
    let ipodPlaylistID: UInt64
    let spotifyPlaylistID: String
    let currentIPodName: String
    let upstreamSpotifyName: String

    var id: UInt64 { ipodPlaylistID }
}

@MainActor
final class AppCoordinator: ObservableObject {
    // MARK: - Services
    let deviceMonitor: DeviceMonitor
    let spotifyClient = SpotifyClient()
    let downloader = YouTubeAudioDownloader()
    let player = AudioPlayerManager()
    let updater = AppUpdateManager()

    // MARK: - Navigation & UI State
    static let onboardingDismissedKey = "ipodsync.hasDismissedOnboarding"
    static let syncAlbumArtworkPrefixKey = "ipodsync.syncAlbumArtwork."

    @Published var selection: SidebarSelection = .ipodAllSongs
    @Published var hasCheckedInitialSpotifySession: Bool = false
    @Published var hasDismissedOnboarding: Bool = UserDefaults.standard.bool(forKey: AppCoordinator.onboardingDismissedKey)
    @Published var themePreference: ThemePreference = {
        let raw = UserDefaults.standard.string(forKey: ThemePreference.defaultsKey) ?? ThemePreference.system.rawValue
        return ThemePreference(rawValue: raw) ?? .system
    }() {
        didSet {
            UserDefaults.standard.set(themePreference.rawValue, forKey: ThemePreference.defaultsKey)
            NSApplication.shared.appearance = themePreference.nsAppearance
        }
    }
    @Published var isSettingsPresented: Bool = false
    @Published var selectedSettingsTab: SettingsTab = .appearance
    @Published var toast: ToastMessage?
    @Published var showNewPlaylistSheet: Bool = false
    @Published var showOpenSpotifyAlbumSheet: Bool = false
    @Published var showRestoreFromMacLibrarySheet: Bool = false
    @Published var previousSelectionBeforeAlbum: SidebarSelection?
    @Published var renamePlaylistTarget: IPodPlaylist?
    @Published var confirmDeletePlaylistWithSongs: IPodPlaylist?
    @Published var pendingMirroredSyncPrompt: PendingMirroredSyncPrompt?
    @Published var pendingPlaylistRenames: [PendingPlaylistRenameItem] = []
    private var lastPromptedDeviceAndMissingSignature: String?
    private var dismissedRenameSignatures: Set<String> = []

    // MARK: - iPod State
    @Published private(set) var activeDevice: IPodDevice?
    @Published private(set) var snapshot: IPodLibrarySnapshot = IPodLibrarySnapshot()
    @Published private(set) var isLoadingIPod: Bool = false
    @Published private(set) var isSyncingColorArtworkDB: Bool = false
    @Published private(set) var inMemoryArtworkByDBID: [UInt64: URL] = [:]
    @Published private(set) var cachedMacTrackIDs: Set<String> = []
    @Published private(set) var cachedMacArtistTitleKeys: Set<String> = []
    @Published private(set) var downloadedMacPlaylistIDs: Set<String> = []
    @Published private(set) var downloadedMacPlaylistCounts: [String: Int] = [:]
    @Published private(set) var downloadedMacAlbumIDs: Set<String> = []
    @Published private(set) var downloadedMacAlbumCounts: [String: Int] = [:]
    @Published private(set) var macLibraryDirectory: URL = MacAudioCacheStore.shared.rootDirectory

    // MARK: - Spotify State
    @Published private(set) var spotifyUser: SpotifyUser?
    @Published private(set) var spotifyPlaylists: [SpotifyPlaylist] = []
    @Published private(set) var spotifyAlbums: [SpotifyAlbum] = []
    @Published private(set) var albumDetailsByID: [String: SpotifyAlbum] = [:]
    @Published private(set) var tracksByPlaylistID: [String: [SpotifyTrack]] = [:]
    @Published private(set) var tracksByAlbumID: [String: [SpotifyTrack]] = [:]
    @Published private(set) var nextTrackPageURLByPlaylistID: [String: URL] = [:]
    @Published private(set) var totalTracksByPlaylistID: [String: Int] = [:]
    @Published private(set) var loadingPlaylistIDs: Set<String> = []
    @Published private(set) var loadingAlbumIDs: Set<String> = []
    @Published private(set) var loadingMorePlaylistIDs: Set<String> = []
    @Published private(set) var isAuthenticatingSpotify: Bool = false
    @Published private(set) var isLoadingSpotifyPlaylists: Bool = false
    @Published private(set) var isLoadingSpotifyAlbums: Bool = false
    @Published var customClientIDInput: String = UserDefaults.standard.string(forKey: SpotifyPKCEAuth.customClientIDDefaultsKey) ?? ""

    // MARK: - Sync & Download Progress State
    @Published private(set) var activeSync: ActiveSyncState?
    @Published private(set) var activeBackup: ActiveBackupState?
    @Published private(set) var perTrackStages: [String: TrackDownloadStage] = [:]
    @Published private(set) var syncQueueTracks: [SpotifyTrack] = []
    @Published private(set) var preExistingQueueIDs: Set<String> = []
    @Published var isSyncQueuePanelExpanded: Bool = false
    @Published private(set) var isUpdatingDownloader: Bool = false

    private var syncTask: Task<Void, Never>?
    private var backupTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private let demoSpotifyMode: Bool

    // Live 2-Stage Appendable Pipeline State (8 parallel matchers -> 6 parallel downloaders)
    private enum QueuedPlaylistIntent {
        case mirrorSpotify(playlist: SpotifyPlaylist, orderedTrackIDs: [String])
        case saveAlbum(album: SpotifyAlbum, orderedTrackIDs: [String], asPlaylist: Bool)
        case createCustom(name: String, orderedTrackIDs: [String])
        case appendCustom(playlistID: UInt64, orderedTrackIDs: [String])
    }
    private let maxConcurrentMatchers = 12
    private let maxConcurrentDownloaders = 8
    private var pipelineTracksByID: [String: SpotifyTrack] = [:]
    private var pendingMatchQueue: [String] = []
    private var activeMatchTasks: [String: Task<Void, Never>] = [:]
    private var pendingDownloadQueue: [(String, [YouTubeSearchCandidate])] = []
    private var activeDownloadTasks: [String: Task<Void, Never>] = [:]
    private var completedFileByTrackID: [String: URL] = [:]
    private var uncommittedTrackIDs: [String] = []
    private var pendingPlaylistIntents: [QueuedPlaylistIntent] = []
    private var historicalPlaylistIntents: [QueuedPlaylistIntent] = []
    private var isFlushingToIPod: Bool = false
    private var macOnlySyncSession: Bool = false

    init(snapshotMode: Bool = false) {
        let args = CommandLine.arguments
        self.demoSpotifyMode = args.contains("--demo-spotify")
        self.deviceMonitor = DeviceMonitor(simulatedFolderURL: nil, startObservingWorkspace: !snapshotMode)

        guard !snapshotMode else { return }

        NSApplication.shared.appearance = themePreference.nsAppearance
        refreshCachedMacTrackIDs()

        deviceMonitor.$activeDevice
            .receive(on: RunLoop.main)
            .sink { [weak self] dev in
                guard let self else { return }
                if self.activeDevice?.id != dev?.id {
                    self.player.stop()
                }
                self.activeDevice = dev
                self.reloadIPodLibrary()
            }
            .store(in: &cancellables)

        Task {
            await bootstrapSpotify()
            await performStartupAutoUpdatesIfEnabled()
        }
    }

    var shouldShowOnboardingLanding: Bool {
        hasCheckedInitialSpotifySession && spotifyUser == nil && !hasDismissedOnboarding
    }

    func skipOnboarding() {
        hasDismissedOnboarding = true
        UserDefaults.standard.set(true, forKey: Self.onboardingDismissedKey)
        selection = .ipodAllSongs
    }

    func applySnapshotFixture(
        device: IPodDevice?,
        snapshot: IPodLibrarySnapshot,
        spotifyUser: SpotifyUser?,
        spotifyPlaylists: [SpotifyPlaylist],
        tracksByPlaylistID: [String: [SpotifyTrack]],
        spotifyAlbums: [SpotifyAlbum] = [],
        tracksByAlbumID: [String: [SpotifyTrack]] = [:],
        activeSync: ActiveSyncState? = nil,
        activeBackup: ActiveBackupState? = nil,
        syncQueueTracks: [SpotifyTrack] = [],
        perTrackStages: [String: TrackDownloadStage] = [:],
        showOnboarding: Bool = false
    ) {
        self.activeDevice = device
        self.snapshot = snapshot
        self.spotifyUser = spotifyUser
        self.spotifyPlaylists = spotifyPlaylists
        self.tracksByPlaylistID = tracksByPlaylistID
        self.spotifyAlbums = spotifyAlbums
        self.albumDetailsByID = Dictionary(uniqueKeysWithValues: spotifyAlbums.map { ($0.id, $0) })
        self.tracksByAlbumID = tracksByAlbumID
        self.activeSync = activeSync
        self.activeBackup = activeBackup
        self.syncQueueTracks = syncQueueTracks
        self.perTrackStages = perTrackStages
        self.hasCheckedInitialSpotifySession = true
        self.hasDismissedOnboarding = !showOnboarding
    }

    // MARK: - Toast Helper

    func showToast(_ text: String, kind: ToastMessage.Kind = .info) {
        let msg = ToastMessage(kind: kind, text: text)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            self.toast = msg
        }
        Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if self.toast?.id == msg.id {
                withAnimation(.easeOut(duration: 0.25)) {
                    self.toast = nil
                }
            }
        }
    }

    // MARK: - iPod Operations

    func reloadIPodLibrary() {
        guard let device = activeDevice else {
            snapshot = IPodLibrarySnapshot()
            pendingMirroredSyncPrompt = nil
            pendingPlaylistRenames = []
            return
        }
        isLoadingIPod = true
        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .userInitiated) {
            let result = Result { try store.load() }
            await MainActor.run {
                self.isLoadingIPod = false
                switch result {
                case .success(let snap):
                    self.snapshot = snap
                    self.runBackgroundMirroredPlaylistCheck()
                case .failure(let err):
                    self.showToast("Could not read iPod database: \(err.localizedDescription)", kind: .error)
                }
            }
        }
    }

    func playIPodTrack(_ track: IPodTrack, in queue: [IPodTrack]) {
        guard let device = activeDevice else { return }
        player.play(track: track, in: queue, mountPoint: device.mountPoint) { [weak self] errMsg in
            self?.showToast(errMsg, kind: .error)
        }
    }

    func matchingIPodTrack(for spotifyTrack: SpotifyTrack) -> IPodTrack? {
        guard let dbid = snapshot.meta.isTrackOnIPod(
            spotifyTrackID: spotifyTrack.id,
            title: spotifyTrack.title,
            artist: spotifyTrack.artist,
            snapshot: snapshot
        ) else { return nil }
        return snapshot.trackByDBID[dbid]
    }

    func ejectActiveIPod() {
        guard let device = activeDevice else { return }
        guard activeSync == nil && activeBackup == nil else {
            showToast("Wait for current sync or backup to finish before ejecting", kind: .error)
            return
        }
        player.stop()
        Task {
            do {
                try await deviceMonitor.eject(device)
                showToast("Safe to unplug \(device.displayName)", kind: .success)
            } catch {
                showToast("Eject failed: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    func isSpotifyTrackOnIPod(_ track: SpotifyTrack) -> Bool {
        snapshot.meta.isTrackOnIPod(
            spotifyTrackID: track.id,
            title: track.title,
            artist: track.artist,
            snapshot: snapshot
        ) != nil
    }

    func linkedSpotifyID(for playlist: IPodPlaylist) -> String? {
        snapshot.meta.spotifyPlaylistToID.first(where: { $0.value == playlist.id })?.key
    }

    // MARK: - Album Artwork Resolution (Mac Cache + Color-Screen iPod `ArtworkDB`)

    /// Resolves cover artwork URL for an `IPodTrack` (for Mac UI song rows & Now Playing bar).
    func artworkURL(for ipodTrack: IPodTrack) -> URL? {
        if let urlStr = snapshot.meta.artworkURLByDBID[String(ipodTrack.dbid)],
           let url = URL(string: urlStr) {
            return url
        }
        if let mem = inMemoryArtworkByDBID[ipodTrack.dbid] {
            return mem
        }
        return nil
    }

    /// Per-device preference: defaults to `true` automatically for color-screen iPods (iPod Color/Photo/Video/Classic/Nano)
    /// and `false` for monochrome 4th Gen iPods (`M9268` / `A1059`).
    var shouldSyncAlbumArtworkToIPod: Bool {
        guard let dev = activeDevice else { return true }
        let key = Self.syncAlbumArtworkPrefixKey + dev.id
        if UserDefaults.standard.object(forKey: key) != nil {
            return UserDefaults.standard.bool(forKey: key)
        }
        return dev.supportsArtwork
    }

    func setSyncAlbumArtworkToIPod(_ enabled: Bool) {
        guard let dev = activeDevice else { return }
        let key = Self.syncAlbumArtworkPrefixKey + dev.id
        UserDefaults.standard.set(enabled, forKey: key)
        objectWillChange.send()
        applyColorArtworkSyncNow(enabled: enabled)
    }

    /// Estimated space added on the iPod for `ArtworkDB` + `.ithmb` thumbnail packs across current music tracks (deduplicated by album).
    var estimatedArtworkBytesOnActiveIPod: Int64 {
        let gen = activeDevice?.generation ?? .photo
        let perUniqueAlbum = IPodArtworkFormatSpec.estimatedBytesPerSong(for: gen)
        let music = snapshot.musicTracks
        guard !music.isEmpty else { return perUniqueAlbum * 100 } // Helpful baseline when 0 songs
        let uniqueAlbums = Set(music.map { ($0.album ?? $0.title ?? "\($0.dbid)").lowercased() })
        let mhiiHeaders = Int64(music.count) * 420
        return Int64(max(1, uniqueAlbums.count)) * perUniqueAlbum + mhiiHeaders
    }

    /// Harvests cover art URLs from any loaded Spotify tracks matching tracks currently on the iPod,
    /// saves them into `ipodsync-meta.json`, and warms the local Mac disk cache in the background!
    func harvestArtworkForLoadedSpotifyTracks(_ tracks: [SpotifyTrack]) {
        guard let device = activeDevice, !tracks.isEmpty else { return }
        let snap = self.snapshot
        guard !snap.tracks.isEmpty else { return }

        var newlyDiscovered: [UInt64: String] = [:]
        var urlsToWarm: [URL] = []

        for spTrack in tracks {
            guard let artURL = spTrack.albumArtURL else { continue }
            if let dbid = snap.meta.isTrackOnIPod(
                spotifyTrackID: spTrack.id,
                title: spTrack.title,
                artist: spTrack.artist,
                snapshot: snap
            ) {
                if inMemoryArtworkByDBID[dbid] != artURL {
                    inMemoryArtworkByDBID[dbid] = artURL
                }
                let urlStr = artURL.absoluteString
                if snap.meta.artworkURLByDBID[String(dbid)] != urlStr {
                    newlyDiscovered[dbid] = urlStr
                }
                urlsToWarm.append(artURL)
            }
        }

        if !urlsToWarm.isEmpty {
            let uniqueURLs = Array(Set(urlsToWarm))
            Task.detached(priority: .utility) {
                for url in uniqueURLs {
                    _ = await ArtworkDiskCache.shared.ensureCachedFile(for: url)
                }
            }
        }

        guard !newlyDiscovered.isEmpty else { return }
        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .utility) {
            if let updatedSnap = try? store.backfillArtworkURLs(newlyDiscovered) {
                await MainActor.run {
                    // Only apply meta update if no active sync mutated tracks in the meantime
                    if self.activeSync == nil {
                        self.snapshot = updatedSnap
                    }
                }
            }
        }
    }

    /// Builds or removes `iPod_Control/Artwork/ArtworkDB` + `.ithmb` on the connected iPod right now.
    func applyColorArtworkSyncNow(enabled: Bool) {
        guard let device = activeDevice, activeSync == nil else { return }
        guard !isSyncingColorArtworkDB else { return }
        isSyncingColorArtworkDB = true

        let currentSnap = self.snapshot
        let memArt = self.inMemoryArtworkByDBID
        let store = IPodLibraryStore(device: device)

        Task {
            defer { self.isSyncingColorArtworkDB = false }
            var remoteByDBID: [UInt64: URL] = [:]
            if enabled {
                for track in currentSnap.musicTracks {
                    if let str = currentSnap.meta.artworkURLByDBID[String(track.dbid)], let u = URL(string: str) {
                        remoteByDBID[track.dbid] = u
                    } else if let mem = memArt[track.dbid] {
                        remoteByDBID[track.dbid] = mem
                    }
                }
            }

            let res = await Task.detached(priority: .userInitiated) { () -> Result<IPodLibrarySnapshot, Error> in
                do {
                    var fileByDBID: [UInt64: URL] = [:]
                    if enabled {
                        for (dbid, remote) in remoteByDBID {
                            if let local = await ArtworkDiskCache.shared.ensureCachedFile(for: remote) {
                                fileByDBID[dbid] = local
                            }
                        }
                    }
                    let snap = try store.syncColorIPodArtworkDatabase(imageFileByDBID: fileByDBID, enabled: enabled)
                    return .success(snap)
                } catch {
                    return .failure(error)
                }
            }.value

            switch res {
            case .success(let snap):
                self.snapshot = snap
                self.deviceMonitor.rescan()
                if enabled {
                    let count = snap.musicTracks.filter { $0.hasArtwork == 0x01 }.count
                    self.showToast("Synced album artwork to \(device.displayName) (\(count) song\(count == 1 ? "" : "s"))", kind: .success)
                } else {
                    self.showToast("Removed on-device album artwork from \(device.displayName)", kind: .info)
                }
            case .failure(let err):
                self.showToast("Artwork sync failed: \(err.localizedDescription)", kind: .error)
            }
        }
    }

    func isSpotifyPlaylistLinked(_ playlist: SpotifyPlaylist) -> Bool {
        guard let ipodID = snapshot.meta.spotifyPlaylistToID[playlist.id] else { return false }
        return snapshot.userPlaylists.contains(where: { $0.id == ipodID })
    }

    /// Summary of a Spotify playlist's Mac playlist-folder download state and connected-iPod sync state for sidebar status icons.
    /// Matches strictly playlist-by-playlist: a playlist ONLY shows as downloaded when THAT playlist itself has a downloaded
    /// playlist folder on this Mac (or is mirrored on the connected iPod) — never just because another playlist shares 1 song!
    struct SpotifyPlaylistSyncSummary: Equatable {
        let isDownloadedOnMac: Bool
        let isSyncedToIPod: Bool
        let cachedOnMacCount: Int
        let onIPodCount: Int
        let totalCount: Int
    }

    func syncSummary(for playlist: SpotifyPlaylist) -> SpotifyPlaylistSyncSummary {
        let isLinkedOnIPod = activeDevice != nil && isSpotifyPlaylistLinked(playlist)
        let isDownloadedPlaylistOnMac = downloadedMacPlaylistIDs.contains(playlist.id)
        let loaded = tracksByPlaylistID[playlist.id] ?? []
        let total = max(loaded.count, totalTracksByPlaylistID[playlist.id] ?? playlist.trackCount)

        guard isDownloadedPlaylistOnMac || isLinkedOnIPod else {
            return SpotifyPlaylistSyncSummary(
                isDownloadedOnMac: false,
                isSyncedToIPod: false,
                cachedOnMacCount: 0,
                onIPodCount: 0,
                totalCount: total
            )
        }

        if !loaded.isEmpty {
            let onIPod = activeDevice != nil ? loaded.filter { isSpotifyTrackOnIPod($0) }.count : 0
            let onMac = loaded.filter { isSpotifyTrackCachedOnMac($0) }.count
            let fullyOnIPod = isLinkedOnIPod
                && nextTrackPageURLByPlaylistID[playlist.id] == nil
                && onIPod == loaded.count
            return SpotifyPlaylistSyncSummary(
                isDownloadedOnMac: true,
                isSyncedToIPod: fullyOnIPod,
                cachedOnMacCount: max(onMac, max(onIPod, downloadedMacPlaylistCounts[playlist.id] ?? 0)),
                onIPodCount: onIPod,
                totalCount: total
            )
        }

        let folderCount = downloadedMacPlaylistCounts[playlist.id] ?? total
        return SpotifyPlaylistSyncSummary(
            isDownloadedOnMac: true,
            isSyncedToIPod: isLinkedOnIPod,
            cachedOnMacCount: max(folderCount, isLinkedOnIPod ? total : 0),
            onIPodCount: isLinkedOnIPod ? total : 0,
            totalCount: total
        )
    }

    func resolvedSpotifyAlbum(for id: String) -> SpotifyAlbum? {
        albumDetailsByID[id] ?? spotifyAlbums.first(where: { $0.id == id })
    }

    func syncSummary(for album: SpotifyAlbum) -> SpotifyPlaylistSyncSummary {
        let isDownloadedAlbumOnMac = downloadedMacAlbumIDs.contains(album.id)
        let loaded = tracksByAlbumID[album.id] ?? []
        let total = max(loaded.count, album.trackCount)

        if !loaded.isEmpty {
            let onIPod = activeDevice != nil ? loaded.filter { isSpotifyTrackOnIPod($0) }.count : 0
            let onMac = loaded.filter { isSpotifyTrackCachedOnMac($0) }.count
            let allOnMac = onMac >= loaded.count && !loaded.isEmpty
            let allOnIPod = activeDevice != nil && onIPod >= loaded.count && !loaded.isEmpty
            guard isDownloadedAlbumOnMac || allOnMac || allOnIPod else {
                return SpotifyPlaylistSyncSummary(
                    isDownloadedOnMac: false,
                    isSyncedToIPod: false,
                    cachedOnMacCount: onMac,
                    onIPodCount: onIPod,
                    totalCount: total
                )
            }
            return SpotifyPlaylistSyncSummary(
                isDownloadedOnMac: isDownloadedAlbumOnMac || allOnMac || allOnIPod,
                isSyncedToIPod: allOnIPod,
                cachedOnMacCount: max(onMac, max(onIPod, downloadedMacAlbumCounts[album.id] ?? 0)),
                onIPodCount: onIPod,
                totalCount: total
            )
        }

        // Also check iPod tracks by album name + artist when album tracks aren't loaded yet
        let ipodAlbumMatches: Int = {
            guard activeDevice != nil else { return 0 }
            let targetAlbum = album.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !targetAlbum.isEmpty else { return 0 }
            return snapshot.musicTracks.filter { tr in
                (tr.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == targetAlbum
            }.count
        }()
        let allOnIPodByMeta = activeDevice != nil && total > 0 && ipodAlbumMatches >= total

        guard isDownloadedAlbumOnMac || allOnIPodByMeta else {
            return SpotifyPlaylistSyncSummary(
                isDownloadedOnMac: false,
                isSyncedToIPod: false,
                cachedOnMacCount: 0,
                onIPodCount: ipodAlbumMatches,
                totalCount: total
            )
        }

        let folderCount = downloadedMacAlbumCounts[album.id] ?? 0
        return SpotifyPlaylistSyncSummary(
            isDownloadedOnMac: true,
            isSyncedToIPod: allOnIPodByMeta,
            cachedOnMacCount: max(folderCount, allOnIPodByMeta ? total : 0),
            onIPodCount: ipodAlbumMatches,
            totalCount: total
        )
    }

    // MARK: - Custom Playlists & Track Management

    func createCustomPlaylist(name: String, initialTrackDBIDs: [UInt64] = []) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let device = activeDevice else { return }
        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .userInitiated) {
            let res = Result { try store.createCustomPlaylist(name: trimmed, trackDBIDs: initialTrackDBIDs) }
            await MainActor.run {
                switch res {
                case .success(let snap):
                    self.snapshot = snap
                    if let created = snap.userPlaylists.last {
                        self.selection = .ipodPlaylist(created.id)
                    }
                    self.showToast("Created playlist “\(trimmed)”", kind: .success)
                case .failure(let err):
                    self.showToast("Could not create playlist: \(err.localizedDescription)", kind: .error)
                }
            }
        }
    }

    func renamePlaylist(id: UInt64, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let device = activeDevice else { return }
        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .userInitiated) {
            let res = Result { try store.updatePlaylist(id: id, name: trimmed, trackDBIDs: nil) }
            await MainActor.run {
                switch res {
                case .success(let snap):
                    self.snapshot = snap
                    self.evaluatePlaylistRenamePrompts()
                    self.showToast("Renamed playlist to “\(trimmed)”", kind: .success)
                case .failure(let err):
                    self.showToast("Rename failed: \(err.localizedDescription)", kind: .error)
                }
            }
        }
    }

    func deletePlaylist(id: UInt64) {
        guard let device = activeDevice else { return }
        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .userInitiated) {
            let res = Result { try store.deletePlaylist(id: id) }
            await MainActor.run {
                switch res {
                case .success(let snap):
                    self.snapshot = snap
                    if case .ipodPlaylist(let selectedID) = self.selection, selectedID == id {
                        self.selection = .ipodAllSongs
                    }
                    self.showToast("Removed playlist from iPod", kind: .info)
                case .failure(let err):
                    self.showToast("Delete failed: \(err.localizedDescription)", kind: .error)
                }
            }
        }
    }

    func addTracksToCustomPlaylist(trackDBIDs: [UInt64], playlistID: UInt64) {
        guard let device = activeDevice,
              let pl = snapshot.userPlaylists.first(where: { $0.id == playlistID }) else { return }
        var combined = pl.memberDBIDs
        let existing = Set(combined)
        for id in trackDBIDs where !existing.contains(id) {
            combined.append(id)
        }
        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .userInitiated) {
            let res = Result { try store.updatePlaylist(id: playlistID, name: nil, trackDBIDs: combined) }
            await MainActor.run {
                switch res {
                case .success(let snap):
                    self.snapshot = snap
                    self.showToast("Added to “\(pl.name)”", kind: .success)
                case .failure(let err):
                    self.showToast("Update failed: \(err.localizedDescription)", kind: .error)
                }
            }
        }
    }

    func removeTracksFromPlaylist(trackDBIDs: Set<UInt64>, playlistID: UInt64) {
        guard let device = activeDevice,
              let pl = snapshot.userPlaylists.first(where: { $0.id == playlistID }) else { return }
        let remaining = pl.memberDBIDs.filter { !trackDBIDs.contains($0) }
        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .userInitiated) {
            let res = Result { try store.updatePlaylist(id: playlistID, name: nil, trackDBIDs: remaining) }
            await MainActor.run {
                switch res {
                case .success(let snap):
                    self.snapshot = snap
                    self.showToast("Removed \(trackDBIDs.count) song(s) from “\(pl.name)”", kind: .info)
                case .failure(let err):
                    self.showToast("Update failed: \(err.localizedDescription)", kind: .error)
                }
            }
        }
    }

    func deleteTracksFromIPod(dbids: Set<UInt64>) {
        guard !dbids.isEmpty, let device = activeDevice else { return }
        if let current = player.currentTrack, dbids.contains(current.dbid) {
            player.stop()
        }
        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .userInitiated) {
            let res = Result { try store.removeTracks(dbids: dbids) }
            await MainActor.run {
                switch res {
                case .success(let snap):
                    self.snapshot = snap
                    self.deviceMonitor.rescan()
                    self.showToast("Deleted \(dbids.count) item(s) from iPod", kind: .info)
                case .failure(let err):
                    self.showToast("Delete failed: \(err.localizedDescription)", kind: .error)
                }
            }
        }
    }

    // MARK: - Local File Import (Music & Dateline Podcasts) & Mac Backup Export

    func promptAndImportLocalFiles(asPodcast: Bool, targetPlaylistID: UInt64? = nil) {
        let panel = NSOpenPanel()
        panel.title = asPodcast ? "Add Podcast Episodes (Bookmarked)" : "Add Audio Files or Folders"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            importLocalURLs(panel.urls, asPodcast: asPodcast, targetPlaylistID: targetPlaylistID)
        }
    }

    func importLocalURLs(_ urls: [URL], asPodcast: Bool, targetPlaylistID: UInt64? = nil) {
        guard let device = activeDevice else {
            showToast("Plug in an iPod first to add files", kind: .error)
            return
        }
        guard activeSync == nil else {
            showToast("Another sync is currently in progress", kind: .error)
            return
        }

        // Expand directories recursively into audio files
        var audioURLs: [URL] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil) {
                    for case let fileURL as URL in enumerator where LocalAudioProber.isSupportedAudioFile(fileURL) {
                        audioURLs.append(fileURL)
                    }
                }
            } else if LocalAudioProber.isSupportedAudioFile(url) {
                audioURLs.append(url)
            }
        }

        guard !audioURLs.isEmpty else {
            showToast("No supported audio files found (MP3, M4A, FLAC, WAV, AAC)", kind: .error)
            return
        }

        let items = audioURLs.sorted { $0.lastPathComponent < $1.lastPathComponent }.map {
            TrackImportItem(sourceFileURL: $0, isPodcast: asPodcast)
        }
        activeSync = ActiveSyncState(
            headline: asPodcast ? "Adding Podcasts to iPod…" : "Copying Audio to iPod…",
            subheadline: "\(items.count) file(s)",
            currentCoverURL: nil,
            completedCount: 0,
            totalCount: items.count,
            trackProgress: 0
        )

        let store = IPodLibraryStore(device: device)
        syncTask = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<(ImportBatchResult, IPodLibrarySnapshot), Error> in
                do {
                    let batch = try store.importTracks(items) { idx, total, name in
                        Task { @MainActor in
                            self.activeSync?.completedCount = max(0, idx - 1)
                            self.activeSync?.totalCount = total
                            self.activeSync?.subheadline = name
                        }
                    }
                    var finalSnap = batch.snapshot
                    if let plID = targetPlaylistID,
                       let pl = finalSnap.userPlaylists.first(where: { $0.id == plID }) {
                        var merged = pl.memberDBIDs
                        let existing = Set(merged)
                        for dbid in batch.allResolvedDBIDs where !existing.contains(dbid) {
                            merged.append(dbid)
                        }
                        finalSnap = try store.updatePlaylist(id: plID, name: nil, trackDBIDs: merged)
                    }
                    return .success((batch, finalSnap))
                } catch {
                    return .failure(error)
                }
            }.value

            self.activeSync = nil
            self.syncTask = nil

            switch result {
            case .success(let (batch, finalSnap)):
                self.snapshot = finalSnap
                self.deviceMonitor.rescan()
                let noun = asPodcast ? "podcast episode(s)" : "song(s)"
                self.showToast("Added \(batch.addedTracks.count) \(noun) (\(batch.existingTracks.count) already on iPod)", kind: .success)
            case .failure(let err):
                self.showToast("Import failed: \(err.localizedDescription)", kind: .error)
            }
        }
    }

    /// Exports tracks directly into the unified Mac Library (`~/Music/iPod Sync/` by default, or prompts when `chooseCustomDestination == true`),
    /// organizing songs into their playlist folders, updating `ipodsync-backup-manifest.json`, and optionally offloading from the iPod.
    func exportTracksToMac(
        _ tracks: [IPodTrack],
        singlePlaylistName: String? = nil,
        singlePlaylistID: UInt64? = nil,
        offloadAfterBackup: Bool = false,
        chooseCustomDestination: Bool = false
    ) {
        guard !tracks.isEmpty, let device = activeDevice else { return }
        guard activeBackup == nil && activeSync == nil else {
            showToast("Wait for the active sync or backup to finish first", kind: .info)
            return
        }

        let destDir: URL
        if chooseCustomDestination {
            let panel = NSOpenPanel()
            panel.title = offloadAfterBackup
                ? "Choose Mac Folder to Back Up & Offload From iPod"
                : "Choose Export Folder on Your Mac"
            panel.prompt = offloadAfterBackup ? "Back Up & Offload" : "Export Here"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let picked = panel.url else { return }
            destDir = picked
        } else {
            let root = MacAudioCacheStore.shared.rootDirectory
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            destDir = root
        }

        if offloadAfterBackup, let current = player.currentTrack, tracks.contains(where: { $0.dbid == current.dbid }) {
            player.stop()
        }

        let currentSnap = self.snapshot
        let memArt = self.inMemoryArtworkByDBID
        let deviceName = device.displayName

        // Reverse map dbid -> spotifyTrackID
        var spotifyTrackByDBID: [UInt64: String] = [:]
        for (spID, dbid) in currentSnap.meta.spotifyTrackToDBID {
            spotifyTrackByDBID[dbid] = spID
        }

        // Build DBID -> [Playlist Folder Name] mapping from current iPod snapshot
        var foldersByDBID: [UInt64: [String]] = [:]
        if let single = singlePlaylistName?.trimmingCharacters(in: .whitespacesAndNewlines), !single.isEmpty {
            let folder = Self.safeFilename(single)
            for t in tracks {
                foldersByDBID[t.dbid] = [folder]
            }
        } else if tracks.count > 1 {
            for pl in currentSnap.userPlaylists {
                let plFolder = Self.safeFilename(pl.name)
                for memberID in pl.memberDBIDs {
                    if !(foldersByDBID[memberID]?.contains(plFolder) ?? false) {
                        foldersByDBID[memberID, default: []].append(plFolder)
                    }
                }
            }
        }

        // Capture playlists covered by this backup (for `ipodsync-backup-manifest.json` + Spotify re-link on restore!)
        let exportedDBIDSet = Set(tracks.map(\.dbid))
        let relevantPlaylists: [IPodPlaylist] = {
            if let pid = singlePlaylistID, let pl = currentSnap.userPlaylists.first(where: { $0.id == pid }) {
                return [pl]
            }
            return currentSnap.userPlaylists.filter { pl in
                pl.memberDBIDs.contains(where: { exportedDBIDSet.contains($0) })
            }
        }()
        let spotifyIDByPlaylistID: [UInt64: String] = {
            var map: [UInt64: String] = [:]
            for (spID, ipodID) in currentSnap.meta.spotifyPlaylistToID {
                map[ipodID] = spID
            }
            return map
        }()

        let organizeIntoSubfolders = singlePlaylistName != nil || tracks.count > 1

        // Fast pre-check when keeping on iPod (`!offloadAfterBackup`): if every target song is already backed up
        // in its target folder on disk, tell the user immediately without flashing a backup progress drawer!
        if !offloadAfterBackup {
            let fm = FileManager.default
            let allAlreadyPresent = tracks.allSatisfy { track in
                let artist = Self.safeFilename(track.artist ?? "Unknown Artist")
                let title = Self.safeFilename(track.title ?? "")
                guard !title.isEmpty else { return false }
                let ext = (track.ipodPath as NSString).pathExtension.isEmpty ? "mp3" : (track.ipodPath as NSString).pathExtension
                let fileName = "\(artist) - \(title).\(ext)"
                let dirs: [URL]
                if !organizeIntoSubfolders {
                    dirs = [destDir]
                } else if track.isPodcast {
                    dirs = [destDir.appendingPathComponent("Podcasts", isDirectory: true)]
                } else if let assigned = foldersByDBID[track.dbid], !assigned.isEmpty {
                    let base = destDir.appendingPathComponent("Playlists", isDirectory: true)
                    dirs = assigned.map { base.appendingPathComponent($0, isDirectory: true) }
                } else {
                    dirs = [destDir.appendingPathComponent("Unsorted Songs", isDirectory: true)]
                }
                return dirs.allSatisfy { dir in
                    let candidate = dir.appendingPathComponent(fileName)
                    guard fm.fileExists(atPath: candidate.path) else { return false }
                    let existingSize = (try? fm.attributesOfItem(atPath: candidate.path)[.size] as? UInt64) ?? 0
                    return track.fileSize == 0 || existingSize == UInt64(track.fileSize)
                }
            }
            if allAlreadyPresent {
                if let single = singlePlaylistName, !single.isEmpty {
                    showToast("“\(single)” is already backed up in Mac Library (\(tracks.count) song\(tracks.count == 1 ? "" : "s"))", kind: .info)
                } else if tracks.count == 1, let only = tracks.first {
                    showToast("“\(only.title ?? "Song")” is already backed up in Mac Library", kind: .info)
                } else {
                    showToast("All \(tracks.count) song(s) are already backed up in Mac Library", kind: .info)
                }
                return
            }
        }

        let folderName = destDir.lastPathComponent
        activeBackup = ActiveBackupState(
            destinationName: folderName,
            currentTrackTitle: "Preparing \(tracks.count) track(s)…",
            completedCount: 0,
            totalCount: tracks.count
        )

        let mount = device.mountPoint
        let store = IPodLibraryStore(device: device)
        let weakCoordinator = self

        backupTask = Task.detached(priority: .userInitiated) { [weak weakCoordinator] in
            var newlyCopiedCount = 0
            var alreadyBackedUpCount = 0
            var safelyBackedUpDBIDs = Set<UInt64>()
            var relPathByDBID: [UInt64: String] = [:]
            var manifestTracks: [MacBackupManifest.TrackRecord] = []
            let total = tracks.count
            let fm = FileManager.default
            let existingManifest = MacBackupManifest.load(from: destDir)
            let existingRelBySpotifyID: [String: String] = {
                guard let m = existingManifest else { return [:] }
                var map: [String: String] = [:]
                for tr in m.tracks {
                    if let sp = tr.spotifyTrackID, !sp.isEmpty {
                        map[sp] = tr.relativePath
                    }
                }
                return map
            }()

            for (index, track) in tracks.enumerated() {
                if Task.isCancelled { break }
                let displayTitle = [track.artist, track.title]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " — ")

                if index == 0 || index % 3 == 0 || index == total - 1 {
                    await MainActor.run { [weakCoordinator] in
                        weakCoordinator?.activeBackup = ActiveBackupState(
                            destinationName: folderName,
                            currentTrackTitle: displayTitle.isEmpty ? "Track \(index + 1)" : displayTitle,
                            completedCount: index,
                            totalCount: total
                        )
                    }
                }

                guard let src = track.fileURL(mountPoint: mount), fm.fileExists(atPath: src.path) else { continue }
                let srcSize = (try? fm.attributesOfItem(atPath: src.path)[.size] as? UInt64) ?? UInt64(track.fileSize)
                let spTrackID = spotifyTrackByDBID[track.dbid]
                let artist = Self.safeFilename(track.artist ?? "Unknown Artist")
                let title = Self.safeFilename(track.title ?? src.deletingPathExtension().lastPathComponent)
                let ext = src.pathExtension.isEmpty ? "mp3" : src.pathExtension

                let targetSubfolders: [URL]
                if !organizeIntoSubfolders {
                    targetSubfolders = [destDir]
                } else if track.isPodcast {
                    targetSubfolders = [destDir.appendingPathComponent("Podcasts", isDirectory: true)]
                } else if let assigned = foldersByDBID[track.dbid], !assigned.isEmpty {
                    let playlistsBase = destDir.appendingPathComponent("Playlists", isDirectory: true)
                    targetSubfolders = assigned.map { playlistsBase.appendingPathComponent($0, isDirectory: true) }
                } else {
                    targetSubfolders = [destDir.appendingPathComponent("Unsorted Songs", isDirectory: true)]
                }

                var firstWrittenURL: URL?
                var copiedThisTrackNow = false
                let basePrefix = destDir.standardizedFileURL.path + "/"

                for subDir in targetSubfolders {
                    try? fm.createDirectory(at: subDir, withIntermediateDirectories: true)
                    var target = subDir.appendingPathComponent("\(artist) - \(title).\(ext)")
                    var reusedExistingTarget = false
                    var suffix = 2

                    while fm.fileExists(atPath: target.path) {
                        let existingSize = (try? fm.attributesOfItem(atPath: target.path)[.size] as? UInt64) ?? 0
                        let fullTarget = target.standardizedFileURL.path
                        let candRel = fullTarget.hasPrefix(basePrefix)
                            ? String(fullTarget.dropFirst(basePrefix.count))
                            : target.lastPathComponent
                        let sameSpotifyTrack = spTrackID != nil && existingRelBySpotifyID[spTrackID!] == candRel
                        if sameSpotifyTrack || (srcSize > 0 && existingSize == srcSize) {
                            reusedExistingTarget = true
                            break
                        }
                        target = subDir.appendingPathComponent("\(artist) - \(title) (\(suffix)).\(ext)")
                        suffix += 1
                    }

                    if reusedExistingTarget {
                        if firstWrittenURL == nil {
                            firstWrittenURL = target
                        }
                    } else if let first = firstWrittenURL {
                        if (try? fm.linkItem(at: first, to: target)) == nil {
                            try? fm.copyItem(at: first, to: target)
                        }
                        copiedThisTrackNow = true
                    } else if let sp = spTrackID,
                              let existingRel = existingRelBySpotifyID[sp],
                              fm.fileExists(atPath: destDir.appendingPathComponent(existingRel).path) {
                        // Already in another folder inside `~/Music/iPod Sync/` — instant APFS link instead of reading over USB!
                        let existingMacCopy = destDir.appendingPathComponent(existingRel)
                        if (try? fm.linkItem(at: existingMacCopy, to: target)) == nil {
                            try? fm.copyItem(at: existingMacCopy, to: target)
                        }
                        firstWrittenURL = target
                        copiedThisTrackNow = true
                    } else if (try? fm.copyItem(at: src, to: target)) != nil {
                        firstWrittenURL = target
                        copiedThisTrackNow = true
                    }
                }

                if let written = firstWrittenURL, fm.fileExists(atPath: written.path) {
                    if copiedThisTrackNow {
                        newlyCopiedCount += 1
                    } else {
                        alreadyBackedUpCount += 1
                    }
                    safelyBackedUpDBIDs.insert(track.dbid)
                    let fullWritten = written.standardizedFileURL.path
                    let rel = fullWritten.hasPrefix(basePrefix)
                        ? String(fullWritten.dropFirst(basePrefix.count))
                        : written.lastPathComponent
                    relPathByDBID[track.dbid] = rel

                    let artStr = currentSnap.meta.artworkURLByDBID[String(track.dbid)]
                        ?? memArt[track.dbid]?.absoluteString
                    manifestTracks.append(
                        MacBackupManifest.TrackRecord(
                            relativePath: rel,
                            title: track.title,
                            artist: track.artist,
                            album: track.album,
                            albumArtist: track.albumArtist,
                            genre: track.genre,
                            trackNumber: track.trackNumber,
                            trackCount: track.trackCount,
                            discNumber: track.discNumber,
                            year: track.year,
                            durationMS: track.durationMs,
                            isPodcast: track.isPodcast,
                            spotifyTrackID: spotifyTrackByDBID[track.dbid],
                            artworkURL: artStr
                        )
                    )
                }
            }

            let wasCancelled = Task.isCancelled
            let finalCopied = newlyCopiedCount
            let finalAlreadyBackedUp = alreadyBackedUpCount
            var offloadSummary: (removedTracks: Int, offloadedPlaylists: Int, snapshot: IPodLibrarySnapshot)?
            var offloadError: Error?

            if !wasCancelled && !manifestTracks.isEmpty {
                let manifestPlaylists: [MacBackupManifest.PlaylistRecord] = relevantPlaylists.compactMap { pl in
                    let orderedPaths = pl.memberDBIDs.compactMap { relPathByDBID[$0] }
                    guard !orderedPaths.isEmpty else { return nil }
                    let orderedSpTracks = pl.memberDBIDs.compactMap { spotifyTrackByDBID[$0] }
                    return MacBackupManifest.PlaylistRecord(
                        name: pl.name,
                        linkedSpotifyPlaylistID: spotifyIDByPlaylistID[pl.id],
                        orderedRelativePaths: orderedPaths,
                        orderedSpotifyTrackIDs: orderedSpTracks.isEmpty ? nil : orderedSpTracks
                    )
                }

                let newManifest = MacBackupManifest(
                    sourceIPodName: deviceName,
                    wasOffloaded: offloadAfterBackup,
                    tracks: manifestTracks,
                    playlists: manifestPlaylists
                )
                let mergedManifest = newManifest.merged(into: existingManifest)
                try? mergedManifest.save(to: destDir)

                if offloadAfterBackup && !safelyBackedUpDBIDs.isEmpty {
                    let explicitPLs: Set<UInt64> = {
                        if let pid = singlePlaylistID { return [pid] }
                        return []
                    }()
                    do {
                        offloadSummary = try store.offloadBackedUpTracks(
                            dbids: safelyBackedUpDBIDs,
                            explicitPlaylistIDs: explicitPLs
                        )
                    } catch {
                        offloadError = error
                    }
                }
            }

            let finalOffloadSummary = offloadSummary
            let finalOffloadError = offloadError

            await MainActor.run { [weakCoordinator] in
                guard let coord = weakCoordinator else { return }
                coord.activeBackup = nil
                coord.backupTask = nil
                MacAudioCacheStore.shared.reloadFromDisk()
                coord.refreshCachedMacTrackIDs()
                if wasCancelled {
                    coord.showToast("Backup cancelled (\(finalCopied) new track(s) copied to “\(folderName)”)", kind: .info)
                } else if let err = finalOffloadError {
                    coord.showToast("Backed up, but offload failed: \(err.localizedDescription)", kind: .error)
                } else if let off = finalOffloadSummary {
                    coord.snapshot = off.snapshot
                    coord.deviceMonitor.rescan()
                    if let pid = singlePlaylistID, case .ipodPlaylist(let sel) = coord.selection, sel == pid {
                        coord.selection = .ipodAllSongs
                    }
                    coord.evaluateMirroredSyncPrompt()
                    coord.evaluatePlaylistRenamePrompts()
                    let plNote = off.offloadedPlaylists > 0
                        ? " & paused \(off.offloadedPlaylists) playlist\(off.offloadedPlaylists == 1 ? "" : "s") until restored"
                        : ""
                    coord.showToast("Offloaded \(off.removedTracks) song(s) (safely stored in “\(folderName)”)\(plNote)", kind: .success)
                } else if finalCopied == 0 && finalAlreadyBackedUp > 0 {
                    if let single = singlePlaylistName, !single.isEmpty {
                        coord.showToast("“\(single)” is already backed up in Mac Library (\(finalAlreadyBackedUp) song\(finalAlreadyBackedUp == 1 ? "" : "s"))", kind: .info)
                    } else {
                        coord.showToast("All \(finalAlreadyBackedUp) song\(finalAlreadyBackedUp == 1 ? "" : "s") are already backed up in Mac Library", kind: .info)
                    }
                } else if finalAlreadyBackedUp > 0 {
                    coord.showToast("Backed up \(finalCopied) new song(s) into “\(folderName)” (\(finalAlreadyBackedUp) already backed up)", kind: .success)
                } else {
                    coord.showToast("Backed up \(finalCopied) song(s) into “\(folderName)”", kind: .success)
                }
            }
        }
    }

    /// Opens the 1-click playlist picker modal for restoring playlists from the unified `~/Music/iPod Sync/` Mac Library.
    func openRestoreFromMacLibraryPicker() {
        guard activeDevice != nil else {
            showToast("Plug in an iPod first to restore playlists from your Mac Library", kind: .error)
            return
        }
        guard activeSync == nil && activeBackup == nil else {
            showToast("Wait for the active sync or backup to finish first", kind: .info)
            return
        }
        MacAudioCacheStore.shared.reloadFromDisk()
        refreshCachedMacTrackIDs()
        showRestoreFromMacLibrarySheet = true
    }

    /// Restores selected playlists directly from the unified `~/Music/iPod Sync/` Mac Library onto the connected iPod.
    func restorePlaylistsFromUnifiedMacLibrary(_ playlistNames: Set<String>) {
        guard !playlistNames.isEmpty else { return }
        restoreFromBackupDirectory(
            MacAudioCacheStore.shared.rootDirectory,
            onlyPlaylistNames: playlistNames
        )
    }

    /// Prompts the user to pick an external Mac backup folder (if importing from another folder outside `~/Music/iPod Sync/`).
    func promptAndRestoreFromMacBackup() {
        guard activeDevice != nil else {
            showToast("Plug in an iPod first to restore from a backup", kind: .error)
            return
        }
        guard activeSync == nil && activeBackup == nil else {
            showToast("Wait for the active sync or backup to finish first", kind: .info)
            return
        }

        let panel = NSOpenPanel()
        panel.title = "Choose Mac Backup Folder (Full Backup or Single Playlist Folder)"
        panel.prompt = "Restore to iPod"
        panel.directoryURL = MacAudioCacheStore.shared.rootDirectory
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let folderURL = panel.url else { return }
        restoreFromBackupDirectory(folderURL, onlyPlaylistNames: nil)
    }

    private func restoreFromBackupDirectory(_ folderURL: URL, onlyPlaylistNames: Set<String>?) {
        guard let device = activeDevice else { return }
        let folderName = folderURL.lastPathComponent
        let headline: String = {
            if let names = onlyPlaylistNames, names.count == 1, let single = names.first {
                return "Restoring “\(single)” to iPod…"
            }
            if let names = onlyPlaylistNames {
                return "Restoring \(names.count) Playlists to iPod…"
            }
            return "Restoring “\(folderName)” to iPod…"
        }()
        activeSync = ActiveSyncState(
            headline: headline,
            subheadline: "Scanning Mac Library…",
            currentCoverURL: nil,
            completedCount: 0,
            totalCount: 1,
            trackProgress: 0
        )

        let knownSpotify = spotifyPlaylists
            .filter { !$0.isLikedSongs }
            .map { (id: $0.id, name: $0.name) }
        let store = IPodLibraryStore(device: device)
        let weakCoordinator = self

        syncTask = Task { [weak weakCoordinator] in
            let result = await Task.detached(priority: .userInitiated) { [weak weakCoordinator] () -> Result<(addedTracks: Int, restoredPlaylists: Int, relinkedSpotifyPlaylists: Int, snapshot: IPodLibrarySnapshot), Error> in
                do {
                    let restored = try store.restoreFromMacBackup(
                        folderURL: folderURL,
                        knownSpotifyPlaylists: knownSpotify,
                        onlyPlaylistNames: onlyPlaylistNames
                    ) { idx, total, label in
                        if idx == 0 || idx % 4 == 0 || idx == total {
                            Task { @MainActor [weakCoordinator] in
                                weakCoordinator?.activeSync?.completedCount = min(idx, total)
                                weakCoordinator?.activeSync?.totalCount = max(1, total)
                                weakCoordinator?.activeSync?.subheadline = label
                            }
                        }
                    }
                    return .success(restored)
                } catch {
                    return .failure(error)
                }
            }.value

            self.activeSync = nil
            self.syncTask = nil

            switch result {
            case .success(let res):
                self.snapshot = res.snapshot
                self.deviceMonitor.rescan()
                // Warm Mac artwork cache for any restored cover art URLs
                let artURLs = res.snapshot.meta.artworkURLByDBID.values.compactMap(URL.init(string:))
                if !artURLs.isEmpty {
                    Task.detached(priority: .utility) {
                        for u in Set(artURLs) {
                            _ = await ArtworkDiskCache.shared.ensureCachedFile(for: u)
                        }
                    }
                }
                // Re-enable color iPod ArtworkDB if active device uses artwork
                if self.shouldSyncAlbumArtworkToIPod {
                    self.applyColorArtworkSyncNow(enabled: true)
                }
                // Immediately check newly re-linked Spotify playlists for any new songs added on Spotify while offloaded!
                self.runBackgroundMirroredPlaylistCheck()

                let relinkMsg = res.relinkedSpotifyPlaylists > 0
                    ? " · re-linked \(res.relinkedSpotifyPlaylists) to Spotify"
                    : ""
                self.showToast(
                    "Restored \(res.addedTracks) song(s) & \(res.restoredPlaylists) playlist(s) from “\(folderName)”\(relinkMsg)",
                    kind: .success
                )
            case .failure(let err):
                self.showToast("Restore failed: \(err.localizedDescription)", kind: .error)
            }
        }
    }

    func cancelActiveBackup() {
        backupTask?.cancel()
        backupTask = nil
    }

    private nonisolated static func safeFilename(_ raw: String) -> String {
        let cleaned = raw.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Untitled" : String(cleaned.prefix(90))
    }

    // MARK: - Spotify Auth & Browsing

    func bootstrapSpotify() async {
        defer { self.hasCheckedInitialSpotifySession = true }
        if demoSpotifyMode {
            populateDemoSpotify()
            self.hasDismissedOnboarding = true
            return
        }
        if let user = await spotifyClient.restoreSession() {
            self.spotifyUser = user
            self.hasDismissedOnboarding = true
            UserDefaults.standard.set(true, forKey: Self.onboardingDismissedKey)
            await refreshSpotifyPlaylists()
        }
    }

    func saveCustomClientID() {
        let trimmed = customClientIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: SpotifyPKCEAuth.customClientIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: SpotifyPKCEAuth.customClientIDDefaultsKey)
        }
        showToast("Saved Spotify Client ID setting", kind: .info)
    }

    func connectSpotify() {
        guard !isAuthenticatingSpotify else { return }
        saveCustomClientID()
        isAuthenticatingSpotify = true
        Task {
            defer { self.isAuthenticatingSpotify = false }
            do {
                let user = try await spotifyClient.signIn()
                self.spotifyUser = user
                self.hasDismissedOnboarding = true
                UserDefaults.standard.set(true, forKey: Self.onboardingDismissedKey)
                showToast("Connected Spotify as \(user.displayName)", kind: .success)
                await refreshSpotifyPlaylists()
                if let first = self.spotifyPlaylists.first {
                    self.selection = .spotifyPlaylist(first.id)
                }
            } catch {
                showToast(error.localizedDescription, kind: .error)
            }
        }
    }

    func disconnectSpotify() {
        Task {
            await spotifyClient.signOut()
            self.spotifyUser = nil
            self.spotifyPlaylists = []
            self.spotifyAlbums = []
            self.albumDetailsByID = [:]
            self.tracksByPlaylistID = [:]
            self.tracksByAlbumID = [:]
            self.nextTrackPageURLByPlaylistID = [:]
            self.totalTracksByPlaylistID = [:]
            self.loadingAlbumIDs = []
            self.loadingMorePlaylistIDs = []
            self.previousSelectionBeforeAlbum = nil
            self.pendingMirroredSyncPrompt = nil
            self.pendingPlaylistRenames = []
            switch selection {
            case .spotifyPlaylist, .spotifyAlbum:
                selection = .spotifyConnect
            default:
                break
            }
            showToast("Disconnected Spotify account", kind: .info)
        }
    }

    func refreshSpotifyPlaylists() async {
        if demoSpotifyMode { return }
        guard spotifyUser != nil else { return }
        isLoadingSpotifyPlaylists = true
        isLoadingSpotifyAlbums = true
        defer {
            isLoadingSpotifyPlaylists = false
            isLoadingSpotifyAlbums = false
        }
        do {
            let lists = try await spotifyClient.fetchPlaylists()
            self.spotifyPlaylists = lists
            evaluatePlaylistRenamePrompts()
            // Preload track lists for mirrored playlists & playlists in the background so missing counts show immediately on iPod views
            prefetchPlaylistTracksForMissingCounts(lists)
        } catch {
            showToast("Spotify playlist refresh failed: \(error.localizedDescription)", kind: .error)
        }

        do {
            let albums = try await spotifyClient.fetchSavedAlbums()
            self.spotifyAlbums = albums
            for al in albums {
                self.albumDetailsByID[al.id] = al
            }
        } catch {
            // Keep playlists usable even if saved albums fails transiently
            if self.spotifyAlbums.isEmpty {
                showToast("Could not load saved albums: \(error.localizedDescription)", kind: .info)
            }
        }
    }

    func loadAlbumTracksIfNeeded(for album: SpotifyAlbum, forceReload: Bool = false) {
        if demoSpotifyMode { return }
        if !forceReload, tracksByAlbumID[album.id] != nil { return }
        guard !loadingAlbumIDs.contains(album.id) else { return }

        loadingAlbumIDs.insert(album.id)
        Task {
            defer { self.loadingAlbumIDs.remove(album.id) }
            do {
                let (fullAlbum, tracks) = try await spotifyClient.fetchAlbumWithTracks(id: album.id)
                self.albumDetailsByID[fullAlbum.id] = fullAlbum
                self.tracksByAlbumID[fullAlbum.id] = tracks
                self.harvestArtworkForLoadedSpotifyTracks(tracks)
            } catch {
                showToast("Could not load “\(album.name)”: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    func openSpotifyAlbum(
        id: String,
        previewTitle: String? = nil,
        previewArtist: String? = nil,
        previewArtURL: URL? = nil,
        from sourceSelection: SidebarSelection? = nil
    ) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let sourceSelection, sourceSelection != .spotifyAlbum(trimmed) {
            self.previousSelectionBeforeAlbum = sourceSelection
        } else if sourceSelection == nil {
            self.previousSelectionBeforeAlbum = nil
        }

        if let existing = resolvedSpotifyAlbum(for: trimmed) {
            self.selection = .spotifyAlbum(trimmed)
            loadAlbumTracksIfNeeded(for: existing)
            return
        }

        // Seed immediate placeholder while full album details + tracklist load from Spotify
        let placeholder = SpotifyAlbum(
            id: trimmed,
            name: previewTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? previewTitle! : "Loading Album…",
            artist: previewArtist?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? previewArtist! : "Spotify",
            trackCount: 0,
            imageURL: previewArtURL
        )
        self.albumDetailsByID[trimmed] = placeholder
        self.selection = .spotifyAlbum(trimmed)
        loadAlbumTracksIfNeeded(for: placeholder, forceReload: true)
    }

    func openSpotifyAlbum(fromInput input: String) {
        guard let albumID = SpotifyAlbum.extractAlbumID(from: input) else {
            showToast("Paste a Spotify album link (open.spotify.com/album/…) or URI", kind: .error)
            return
        }
        openSpotifyAlbum(id: albumID, from: selection)
    }

    func navigateBackFromAlbum() {
        if let prev = previousSelectionBeforeAlbum {
            selection = prev
            previousSelectionBeforeAlbum = nil
        }
    }

    private func prefetchPlaylistTracksForMissingCounts(_ playlists: [SpotifyPlaylist]) {
        refreshCachedMacTrackIDs()
        // Preload tracks only for playlists actually mirrored on the iPod or downloaded in `DownloadedPlaylists/` on this Mac
        let candidates = playlists.filter { pl in
            guard !pl.isLikedSongs, pl.trackCount > 0, pl.trackCount <= 500, tracksByPlaylistID[pl.id] == nil else { return false }
            return isSpotifyPlaylistLinked(pl) || downloadedMacPlaylistIDs.contains(pl.id)
        }
        if candidates.isEmpty {
            for (_, loaded) in tracksByPlaylistID {
                harvestArtworkForLoadedSpotifyTracks(loaded)
            }
            evaluateMirroredSyncPrompt()
            return
        }
        Task {
            var batch: [String: [SpotifyTrack]] = [:]
            for pl in candidates {
                if loadingPlaylistIDs.contains(pl.id) { continue }
                loadingPlaylistIDs.insert(pl.id)
                let fetched = try? await spotifyClient.fetchTracks(for: pl)
                loadingPlaylistIDs.remove(pl.id)
                if let fetched {
                    batch[pl.id] = fetched
                }
            }
            if !batch.isEmpty {
                for (k, v) in batch {
                    self.tracksByPlaylistID[k] = v
                    self.totalTracksByPlaylistID[k] = v.count
                    self.nextTrackPageURLByPlaylistID.removeValue(forKey: k)
                    self.harvestArtworkForLoadedSpotifyTracks(v)
                }
            }
            self.evaluateMirroredSyncPrompt()
        }
    }

    /// Background check triggered on boot (and whenever an iPod is plugged in) to inspect all mirrored Spotify playlists
    /// and surface a 1-click "New songs in X, Y, Z — Sync Now?" banner if any tracks are missing on the iPod.
    func runBackgroundMirroredPlaylistCheck() {
        guard activeDevice != nil, spotifyUser != nil, !spotifyPlaylists.isEmpty else { return }
        evaluatePlaylistRenamePrompts()
        prefetchPlaylistTracksForMissingCounts(spotifyPlaylists)
    }

    /// Detects any mirrored playlists whose upstream Spotify title differs from the current iPod playlist name.
    func evaluatePlaylistRenamePrompts() {
        guard let device = activeDevice, spotifyUser != nil, !spotifyPlaylists.isEmpty else {
            pendingPlaylistRenames = []
            return
        }

        let spotifyByID = Dictionary(uniqueKeysWithValues: spotifyPlaylists.map { ($0.id, $0) })
        var items: [PendingPlaylistRenameItem] = []

        for pl in snapshot.userPlaylists {
            guard let spID = linkedSpotifyID(for: pl),
                  let sp = spotifyByID[spID] else { continue }
            let ipodTrimmed = pl.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let upstreamTrimmed = sp.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !upstreamTrimmed.isEmpty, ipodTrimmed != upstreamTrimmed else { continue }

            let sig = "\(device.id)::\(pl.id)::\(ipodTrimmed)->\(upstreamTrimmed)"
            if dismissedRenameSignatures.contains(sig) { continue }

            items.append(
                PendingPlaylistRenameItem(
                    ipodPlaylistID: pl.id,
                    spotifyPlaylistID: spID,
                    currentIPodName: ipodTrimmed,
                    upstreamSpotifyName: upstreamTrimmed
                )
            )
        }

        if pendingPlaylistRenames != items {
            withAnimation(.easeInOut(duration: 0.16)) {
                pendingPlaylistRenames = items
            }
        }
    }

    /// Returns the upstream Spotify name when a mirrored iPod playlist has been renamed upstream on Spotify (even if banner was dismissed).
    func upstreamChangedSpotifyName(for playlist: IPodPlaylist) -> String? {
        guard let spID = linkedSpotifyID(for: playlist),
              let sp = spotifyPlaylists.first(where: { $0.id == spID }) else { return nil }
        let ipodTrimmed = playlist.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let upstreamTrimmed = sp.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!upstreamTrimmed.isEmpty && ipodTrimmed != upstreamTrimmed) ? upstreamTrimmed : nil
    }

    func syncMirroredPlaylistNames(_ items: [PendingPlaylistRenameItem]? = nil) {
        guard let device = activeDevice else { return }
        let targets = items ?? pendingPlaylistRenames
        guard !targets.isEmpty else { return }

        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .userInitiated) {
            let res = Result { () -> IPodLibrarySnapshot in
                var latest = try store.load()
                for item in targets {
                    latest = try store.updatePlaylist(id: item.ipodPlaylistID, name: item.upstreamSpotifyName, trackDBIDs: nil)
                }
                return latest
            }
            await MainActor.run {
                switch res {
                case .success(let snap):
                    self.snapshot = snap
                    self.evaluatePlaylistRenamePrompts()
                    if targets.count == 1, let first = targets.first {
                        self.showToast("Synced playlist name to “\(first.upstreamSpotifyName)”", kind: .success)
                    } else {
                        self.showToast("Synced \(targets.count) playlist names with Spotify", kind: .success)
                    }
                case .failure(let err):
                    self.showToast("Could not sync playlist name: \(err.localizedDescription)", kind: .error)
                }
            }
        }
    }

    func dismissPendingPlaylistRenames() {
        if let device = activeDevice {
            for item in pendingPlaylistRenames {
                let sig = "\(device.id)::\(item.ipodPlaylistID)::\(item.currentIPodName)->\(item.upstreamSpotifyName)"
                dismissedRenameSignatures.insert(sig)
            }
        }
        withAnimation(.easeOut(duration: 0.15)) {
            pendingPlaylistRenames = []
        }
    }

    // MARK: - Active Sync Helpers for Floating Playlists & Songs to Top

    /// Returns `true` when `trackID` is actively queued/matching/downloading/tagging in the live sync pipeline.
    func isSpotifyTrackActivelySyncing(_ trackID: String) -> Bool {
        guard activeSync != nil, !preExistingQueueIDs.contains(trackID) else { return false }
        guard let stage = perTrackStages[trackID] else { return false }
        switch stage {
        case .queued, .matching, .matched, .downloading, .tagging:
            return true
        case .completed, .failed:
            return false
        }
    }

    /// Set of Spotify playlist IDs currently being synced in the active pipeline.
    var activelySyncingSpotifyPlaylistIDs: Set<String> {
        guard activeSync != nil else { return [] }
        var ids = Set<String>()
        for intent in historicalPlaylistIntents {
            if case .mirrorSpotify(let pl, let trackIDs) = intent {
                let stillActive = pendingPlaylistIntents.contains(where: {
                    if case .mirrorSpotify(let p, _) = $0 { return p.id == pl.id }
                    return false
                }) || trackIDs.contains(where: { isSpotifyTrackActivelySyncing($0) })
                if stillActive {
                    ids.insert(pl.id)
                }
            }
        }
        return ids
    }

    /// Set of Spotify album IDs currently being synced/saved in the active pipeline.
    var activelySyncingSpotifyAlbumIDs: Set<String> {
        guard activeSync != nil else { return [] }
        var ids = Set<String>()
        for intent in historicalPlaylistIntents {
            if case .saveAlbum(let al, let trackIDs, _) = intent {
                let stillActive = pendingPlaylistIntents.contains(where: {
                    if case .saveAlbum(let a, _, _) = $0 { return a.id == al.id }
                    return false
                }) || trackIDs.contains(where: { isSpotifyTrackActivelySyncing($0) })
                if stillActive {
                    ids.insert(al.id)
                }
            }
        }
        return ids
    }

    /// Set of iPod playlist IDs currently being synced (either mirrored from Spotify or custom playlist target).
    var activelySyncingIPodPlaylistIDs: Set<UInt64> {
        guard activeSync != nil else { return [] }
        var ids = Set<UInt64>()
        let activeSp = activelySyncingSpotifyPlaylistIDs
        for spID in activeSp {
            if let ipodID = snapshot.meta.spotifyPlaylistToID[spID] {
                ids.insert(ipodID)
            }
        }
        for intent in historicalPlaylistIntents {
            if case .appendCustom(let plID, let trackIDs) = intent {
                let stillActive = pendingPlaylistIntents.contains(where: {
                    if case .appendCustom(let pID, _) = $0 { return pID == plID }
                    return false
                }) || trackIDs.contains(where: { isSpotifyTrackActivelySyncing($0) })
                if stillActive {
                    ids.insert(plID)
                }
            }
        }
        return ids
    }

    func evaluateMirroredSyncPrompt() {
        guard let device = activeDevice, spotifyUser != nil, activeSync == nil else {
            if activeDevice == nil || activeSync != nil {
                pendingMirroredSyncPrompt = nil
            }
            return
        }

        let linked = spotifyPlaylists.filter { !$0.isLikedSongs && isSpotifyPlaylistLinked($0) }
        guard !linked.isEmpty else {
            pendingMirroredSyncPrompt = nil
            return
        }

        var deltas: [PendingMirroredSyncPrompt.PlaylistDelta] = []
        var uniqueMissingIDs = Set<String>()

        for pl in linked {
            guard nextTrackPageURLByPlaylistID[pl.id] == nil,
                  let tracks = tracksByPlaylistID[pl.id] else {
                // Wait until all linked playlists finish prefetching before prompting so the list is complete
                return
            }
            let missingInPlaylist = tracks.filter { !isSpotifyTrackOnIPod($0) }
            if !missingInPlaylist.isEmpty {
                deltas.append(.init(playlist: pl, missingCount: missingInPlaylist.count))
                for t in missingInPlaylist {
                    uniqueMissingIDs.insert(t.id)
                }
            }
        }

        guard !deltas.isEmpty else {
            pendingMirroredSyncPrompt = nil
            return
        }

        let sig = "\(device.id)::" + deltas.map { "\($0.playlist.id)=\($0.missingCount)" }.sorted().joined(separator: "|")
        guard sig != lastPromptedDeviceAndMissingSignature else { return }
        lastPromptedDeviceAndMissingSignature = sig

        withAnimation(.easeInOut(duration: 0.18)) {
            pendingMirroredSyncPrompt = PendingMirroredSyncPrompt(
                playlists: deltas,
                totalUniqueMissingSongs: uniqueMissingIDs.count
            )
        }
    }

    func acceptPendingMirroredSyncPrompt() {
        guard let prompt = pendingMirroredSyncPrompt else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            pendingMirroredSyncPrompt = nil
        }
        for item in prompt.playlists {
            syncFullSpotifyPlaylist(item.playlist)
        }
    }

    func dismissPendingMirroredSyncPrompt() {
        withAnimation(.easeOut(duration: 0.15)) {
            pendingMirroredSyncPrompt = nil
        }
    }

    /// Returns exact missing track count when all tracks in the playlist are loaded, or `nil` while still loading/paged.
    func missingTrackCount(for playlist: SpotifyPlaylist) -> Int? {
        guard activeDevice != nil,
              nextTrackPageURLByPlaylistID[playlist.id] == nil,
              let tracks = tracksByPlaylistID[playlist.id] else { return nil }
        return tracks.reduce(0) { count, track in
            count + (isSpotifyTrackOnIPod(track) ? 0 : 1)
        }
    }

    /// Total unique missing songs across all mirrored Spotify playlists currently linked to the iPod.
    var totalMissingAcrossMirroredPlaylists: (linkedCount: Int, missingTrackCount: Int, allLoaded: Bool) {
        let linked = spotifyPlaylists.filter { isSpotifyPlaylistLinked($0) }
        guard activeDevice != nil, !linked.isEmpty else {
            return (linked.count, 0, true)
        }
        var seenMissingIDs = Set<String>()
        var allLoaded = true
        for pl in linked {
            if nextTrackPageURLByPlaylistID[pl.id] == nil, let tracks = tracksByPlaylistID[pl.id] {
                for t in tracks where !isSpotifyTrackOnIPod(t) {
                    seenMissingIDs.insert(t.id)
                }
            } else {
                allLoaded = false
            }
        }
        return (linked.count, seenMissingIDs.count, allLoaded)
    }

    func hasMoreTracksToLoad(for playlist: SpotifyPlaylist) -> Bool {
        nextTrackPageURLByPlaylistID[playlist.id] != nil
    }

    func loadTracksIfNeeded(for playlist: SpotifyPlaylist, forceReload: Bool = false) {
        if demoSpotifyMode { return }
        if !forceReload, tracksByPlaylistID[playlist.id] != nil { return }
        guard !loadingPlaylistIDs.contains(playlist.id) else { return }

        loadingPlaylistIDs.insert(playlist.id)
        loadingMorePlaylistIDs.remove(playlist.id)
        if forceReload {
            nextTrackPageURLByPlaylistID.removeValue(forKey: playlist.id)
        }

        Task {
            defer { self.loadingPlaylistIDs.remove(playlist.id) }
            do {
                // Load the first 100 songs immediately (~2 fast requests on Liked Songs, 1 on playlists)
                // so even a 5,400-song Liked Songs library renders in <0.5s, then infinite-scrolls 100 at a time!
                let batch = try await spotifyClient.fetchTrackBatch(
                    for: playlist,
                    nextPageURL: nil,
                    maxTracksToLoad: 100
                )
                self.tracksByPlaylistID[playlist.id] = batch.tracks
                self.totalTracksByPlaylistID[playlist.id] = max(batch.totalCount, batch.tracks.count)
                self.harvestArtworkForLoadedSpotifyTracks(batch.tracks)
                if let nextURL = batch.nextPageURL {
                    self.nextTrackPageURLByPlaylistID[playlist.id] = nextURL
                } else {
                    self.nextTrackPageURLByPlaylistID.removeValue(forKey: playlist.id)
                }
            } catch {
                showToast("Could not load “\(playlist.name)”: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    /// Loads the next 100 tracks when the user scrolls near the bottom of a large playlist / Liked Songs.
    func loadMoreTracksIfNeeded(for playlist: SpotifyPlaylist) {
        if demoSpotifyMode { return }
        guard !loadingPlaylistIDs.contains(playlist.id),
              !loadingMorePlaylistIDs.contains(playlist.id),
              let nextURL = nextTrackPageURLByPlaylistID[playlist.id] else {
            return
        }

        loadingMorePlaylistIDs.insert(playlist.id)
        Task {
            defer { self.loadingMorePlaylistIDs.remove(playlist.id) }
            do {
                let batch = try await spotifyClient.fetchTrackBatch(
                    for: playlist,
                    nextPageURL: nextURL,
                    maxTracksToLoad: 100
                )
                var merged = self.tracksByPlaylistID[playlist.id] ?? []
                var existingIDs = Set(merged.map(\.id))
                for t in batch.tracks where existingIDs.insert(t.id).inserted {
                    merged.append(t)
                }
                self.tracksByPlaylistID[playlist.id] = merged
                self.totalTracksByPlaylistID[playlist.id] = max(batch.totalCount, merged.count)
                self.harvestArtworkForLoadedSpotifyTracks(batch.tracks)
                if let cursor = batch.nextPageURL {
                    self.nextTrackPageURLByPlaylistID[playlist.id] = cursor
                } else {
                    self.nextTrackPageURLByPlaylistID.removeValue(forKey: playlist.id)
                }
            } catch {
                showToast("Could not load more songs: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    /// Fetches every remaining page of a partially loaded playlist on-demand (e.g. if the user clicks `Load All` or `Sync Full Playlist`).
    func loadAllRemainingTracks(for playlist: SpotifyPlaylist) {
        if demoSpotifyMode { return }
        guard !loadingPlaylistIDs.contains(playlist.id),
              !loadingMorePlaylistIDs.contains(playlist.id),
              let startURL = nextTrackPageURLByPlaylistID[playlist.id] else {
            return
        }

        loadingMorePlaylistIDs.insert(playlist.id)
        Task {
            defer { self.loadingMorePlaylistIDs.remove(playlist.id) }
            do {
                var cursor: URL? = startURL
                while let next = cursor {
                    let batch = try await spotifyClient.fetchTrackBatch(
                        for: playlist,
                        nextPageURL: next,
                        maxTracksToLoad: 250
                    )
                    var merged = self.tracksByPlaylistID[playlist.id] ?? []
                    var existingIDs = Set(merged.map(\.id))
                    for t in batch.tracks where existingIDs.insert(t.id).inserted {
                        merged.append(t)
                    }
                    self.tracksByPlaylistID[playlist.id] = merged
                    self.totalTracksByPlaylistID[playlist.id] = max(batch.totalCount, merged.count)
                    self.harvestArtworkForLoadedSpotifyTracks(batch.tracks)
                    cursor = batch.nextPageURL
                    if let cursor {
                        self.nextTrackPageURLByPlaylistID[playlist.id] = cursor
                    } else {
                        self.nextTrackPageURLByPlaylistID.removeValue(forKey: playlist.id)
                    }
                }
            } catch {
                showToast("Could not finish loading “\(playlist.name)”: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    // MARK: - Spotify -> YouTube -> 4th Gen iPod Sync Flows

    /// Syncs a Spotify playlist by loading its tracks on-demand if they aren't cached yet (used from iPod views).
    func fetchAndSyncSpotifyPlaylist(_ playlist: SpotifyPlaylist) {
        guard activeDevice != nil else {
            showToast("Plug in your iPod first to sync “\(playlist.name)”", kind: .error)
            return
        }
        if nextTrackPageURLByPlaylistID[playlist.id] == nil,
           let tracks = tracksByPlaylistID[playlist.id], !tracks.isEmpty {
            syncFullSpotifyPlaylist(playlist)
            return
        }
        showToast("Loading all songs in “\(playlist.name)” from Spotify…", kind: .info)
        Task {
            do {
                let tracks = try await spotifyClient.fetchTracks(for: playlist)
                self.tracksByPlaylistID[playlist.id] = tracks
                self.totalTracksByPlaylistID[playlist.id] = tracks.count
                self.nextTrackPageURLByPlaylistID.removeValue(forKey: playlist.id)
                if tracks.isEmpty {
                    showToast("“\(playlist.name)” has no songs", kind: .info)
                } else {
                    syncFullSpotifyPlaylist(playlist)
                }
            } catch {
                showToast("Could not load “\(playlist.name)”: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    /// Re-fetches and syncs every mirrored Spotify playlist currently linked on the iPod.
    func syncAllMirroredSpotifyPlaylists() {
        guard activeDevice != nil else {
            showToast("Plug in your iPod first to sync", kind: .error)
            return
        }
        let linked = spotifyPlaylists.filter { isSpotifyPlaylistLinked($0) }
        guard !linked.isEmpty else {
            showToast("Pick a playlist from “Sync from Spotify…” to mirror onto your iPod", kind: .info)
            return
        }
        showToast("Refreshing \(linked.count) mirrored playlist\(linked.count == 1 ? "" : "s") from Spotify…", kind: .info)
        Task {
            for pl in linked {
                do {
                    let tracks = try await spotifyClient.fetchTracks(for: pl)
                    self.tracksByPlaylistID[pl.id] = tracks
                    if !tracks.isEmpty {
                        syncFullSpotifyPlaylist(pl)
                    }
                } catch {
                    showToast("Could not refresh “\(pl.name)”: \(error.localizedDescription)", kind: .error)
                }
            }
        }
    }

    /// Deletes a playlist AND optionally removes its member tracks from the iPod drive (if you want to wipe old songs too).
    func deletePlaylistAndTracks(id: UInt64) {
        guard let device = activeDevice,
              let pl = snapshot.userPlaylists.first(where: { $0.id == id }) else { return }
        let memberSet = Set(pl.memberDBIDs)
        if let current = player.currentTrack, memberSet.contains(current.dbid) {
            player.stop()
        }
        let store = IPodLibraryStore(device: device)
        Task.detached(priority: .userInitiated) {
            let res = Result { () -> IPodLibrarySnapshot in
                _ = try store.deletePlaylist(id: id)
                if !memberSet.isEmpty {
                    return try store.removeTracks(dbids: memberSet)
                }
                return try store.load()
            }
            await MainActor.run {
                switch res {
                case .success(let snap):
                    self.snapshot = snap
                    self.deviceMonitor.rescan()
                    if case .ipodPlaylist(let selectedID) = self.selection, selectedID == id {
                        self.selection = .ipodAllSongs
                    }
                    self.showToast("Deleted “\(pl.name)” and \(memberSet.count) song(s) from iPod", kind: .info)
                case .failure(let err):
                    self.showToast("Delete failed: \(err.localizedDescription)", kind: .error)
                }
            }
        }
    }
    func syncFullSpotifyPlaylist(_ playlist: SpotifyPlaylist) {
        guard activeDevice != nil else {
            showToast("Plug in your iPod first to sync “\(playlist.name)”", kind: .error)
            return
        }
        if nextTrackPageURLByPlaylistID[playlist.id] != nil {
            fetchAndSyncSpotifyPlaylist(playlist)
            return
        }
        guard let tracks = tracksByPlaylistID[playlist.id], !tracks.isEmpty else {
            showToast("Playlist has no tracks loaded yet", kind: .info)
            return
        }

        enqueueSpotifyTracks(
            tracks,
            headline: "Syncing “\(playlist.name)”",
            coverURL: playlist.imageURL,
            intent: .mirrorSpotify(playlist: playlist, orderedTrackIDs: tracks.map(\.id))
        )
    }

    /// Saves a Spotify playlist's songs to the unified Mac Library (`~/Music/iPod Sync/Playlists/<Name>/`) even when no iPod is plugged in.
    func saveSpotifyPlaylistToMac(_ playlist: SpotifyPlaylist) {
        if nextTrackPageURLByPlaylistID[playlist.id] != nil {
            showToast("Loading all songs in “\(playlist.name)” from Spotify…", kind: .info)
            Task {
                do {
                    let tracks = try await spotifyClient.fetchTracks(for: playlist)
                    self.tracksByPlaylistID[playlist.id] = tracks
                    self.totalTracksByPlaylistID[playlist.id] = tracks.count
                    self.nextTrackPageURLByPlaylistID.removeValue(forKey: playlist.id)
                    if tracks.isEmpty {
                        showToast("“\(playlist.name)” has no songs", kind: .info)
                    } else {
                        enqueueSpotifyTracks(
                            tracks,
                            headline: "Saving “\(playlist.name)” to Mac",
                            coverURL: playlist.imageURL,
                            intent: .mirrorSpotify(playlist: playlist, orderedTrackIDs: tracks.map(\.id)),
                            macOnly: true
                        )
                    }
                } catch {
                    showToast("Could not load “\(playlist.name)”: \(error.localizedDescription)", kind: .error)
                }
            }
            return
        }
        guard let tracks = tracksByPlaylistID[playlist.id], !tracks.isEmpty else {
            showToast("Playlist has no tracks loaded yet", kind: .info)
            return
        }
        enqueueSpotifyTracks(
            tracks,
            headline: "Saving “\(playlist.name)” to Mac",
            coverURL: playlist.imageURL,
            intent: .mirrorSpotify(playlist: playlist, orderedTrackIDs: tracks.map(\.id)),
            macOnly: true
        )
    }

    /// Syncs a Spotify album to the connected iPod (or saves it to the Mac Library when unplugged).
    /// When `asPlaylist == true`, also creates/updates an iPod playlist named after the album.
    func syncSpotifyAlbum(_ album: SpotifyAlbum, asPlaylist: Bool = false) {
        let macOnly = (activeDevice == nil)
        if asPlaylist && macOnly {
            showToast("Plug in your iPod first to save “\(album.name)” as an iPod playlist", kind: .error)
            return
        }
        guard let tracks = tracksByAlbumID[album.id], !tracks.isEmpty else {
            showToast("Loading “\(album.name)” from Spotify…", kind: .info)
            Task {
                do {
                    let (fullAlbum, fetched) = try await spotifyClient.fetchAlbumWithTracks(id: album.id)
                    self.albumDetailsByID[fullAlbum.id] = fullAlbum
                    self.tracksByAlbumID[fullAlbum.id] = fetched
                    if fetched.isEmpty {
                        showToast("“\(fullAlbum.name)” has no tracks", kind: .info)
                    } else {
                        self.enqueueSpotifyTracks(
                            fetched,
                            headline: macOnly ? "Saving “\(fullAlbum.name)” to Mac" : "Syncing “\(fullAlbum.name)”",
                            coverURL: fullAlbum.imageURL,
                            intent: .saveAlbum(album: fullAlbum, orderedTrackIDs: fetched.map(\.id), asPlaylist: asPlaylist),
                            macOnly: macOnly
                        )
                    }
                } catch {
                    showToast("Could not load “\(album.name)”: \(error.localizedDescription)", kind: .error)
                }
            }
            return
        }

        enqueueSpotifyTracks(
            tracks,
            headline: macOnly ? "Saving “\(album.name)” to Mac" : "Syncing “\(album.name)”",
            coverURL: album.imageURL,
            intent: .saveAlbum(album: album, orderedTrackIDs: tracks.map(\.id), asPlaylist: asPlaylist),
            macOnly: macOnly
        )
    }

    /// Explicitly saves a Spotify album to the unified Mac Library (`~/Music/iPod Sync/Albums/<Artist - Album>/`).
    func saveSpotifyAlbumToMac(_ album: SpotifyAlbum) {
        guard let tracks = tracksByAlbumID[album.id], !tracks.isEmpty else {
            showToast("Album has no tracks loaded yet", kind: .info)
            return
        }
        enqueueSpotifyTracks(
            tracks,
            headline: "Saving “\(album.name)” to Mac",
            coverURL: album.imageURL,
            intent: .saveAlbum(album: album, orderedTrackIDs: tracks.map(\.id), asPlaylist: false),
            macOnly: true
        )
    }

    /// Saves selected Spotify tracks directly to the unified Mac Library (`~/Music/iPod Sync/`).
    func saveSelectedSpotifyTracksToMac(_ tracks: [SpotifyTrack], albumContext: SpotifyAlbum? = nil) {
        guard !tracks.isEmpty else { return }
        let intent: QueuedPlaylistIntent? = albumContext.map {
            .saveAlbum(album: $0, orderedTrackIDs: tracks.map(\.id), asPlaylist: false)
        }
        enqueueSpotifyTracks(
            tracks,
            headline: "Saving \(tracks.count) Song\(tracks.count == 1 ? "" : "s") to Mac",
            coverURL: albumContext?.imageURL ?? tracks.first?.albumArtURL,
            intent: intent,
            macOnly: true
        )
    }

    /// Cherry-picks selected Spotify songs onto the iPod (appends directly into the live queue even mid-sync).
    func syncSelectedSpotifyTracks(
        _ tracks: [SpotifyTrack],
        targetCustomPlaylistID: UInt64? = nil,
        newCustomPlaylistName: String? = nil
    ) {
        guard activeDevice != nil else {
            showToast("Plug in your iPod first to add selected songs", kind: .error)
            return
        }
        guard !tracks.isEmpty else { return }

        let intent: QueuedPlaylistIntent?
        if let name = newCustomPlaylistName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            intent = .createCustom(name: name, orderedTrackIDs: tracks.map(\.id))
        } else if let customID = targetCustomPlaylistID {
            intent = .appendCustom(playlistID: customID, orderedTrackIDs: tracks.map(\.id))
        } else {
            intent = nil
        }

        enqueueSpotifyTracks(
            tracks,
            headline: "Syncing \(tracks.count) Song\(tracks.count == 1 ? "" : "s")",
            coverURL: tracks.first?.albumArtURL,
            intent: intent
        )
    }

    var failedTrackIDsInQueue: [String] {
        syncQueueTracks.compactMap { track in
            if case .failed = perTrackStages[track.id] {
                return track.id
            }
            return nil
        }
    }

    func retryFailedTrack(_ trackID: String) {
        guard activeDevice != nil || macOnlySyncSession else {
            showToast("Plug in your iPod first to retry", kind: .error)
            return
        }
        guard let track = pipelineTracksByID[trackID] ?? syncQueueTracks.first(where: { $0.id == trackID }) else { return }
        pipelineTracksByID[trackID] = track
        perTrackStages[trackID] = .queued
        if !pendingMatchQueue.contains(trackID)
            && activeMatchTasks[trackID] == nil
            && activeDownloadTasks[trackID] == nil
            && !pendingDownloadQueue.contains(where: { $0.0 == trackID }) {
            pendingMatchQueue.append(trackID)
        }
        // Re-queue any playlist or album intent that referenced this track so folders & playlists update once it downloads
        for hist in historicalPlaylistIntents {
            switch hist {
            case .mirrorSpotify(_, let ids) where ids.contains(trackID):
                pendingPlaylistIntents.append(hist)
            case .saveAlbum(_, let ids, _) where ids.contains(trackID):
                pendingPlaylistIntents.append(hist)
            case .appendCustom(_, let ids) where ids.contains(trackID):
                pendingPlaylistIntents.append(hist)
            default:
                break
            }
        }
        refreshActiveSyncSummary(fallbackHeadline: "Retrying “\(track.title)”")
        pumpLivePipeline()
    }

    func retryAllFailedTracks() {
        let ids = failedTrackIDsInQueue
        guard !ids.isEmpty else { return }
        for id in ids {
            retryFailedTrack(id)
        }
    }

    func cancelActiveSync() {
        syncTask?.cancel()
        syncTask = nil
        for (_, t) in activeMatchTasks { t.cancel() }
        for (_, t) in activeDownloadTasks { t.cancel() }
        activeMatchTasks.removeAll()
        activeDownloadTasks.removeAll()
        pendingMatchQueue.removeAll()
        pendingDownloadQueue.removeAll()
        pendingPlaylistIntents.removeAll()
        uncommittedTrackIDs.removeAll()
        for track in syncQueueTracks {
            if let st = perTrackStages[track.id] {
                switch st {
                case .queued, .matching, .matched, .downloading, .tagging:
                    perTrackStages[track.id] = .failed(message: "Cancelled")
                default:
                    break
                }
            }
        }
        activeSync = nil
        showToast("Sync cancelled", kind: .info)
    }

    func clearFinishedSyncQueue() {
        guard activeSync == nil else { return }
        syncQueueTracks = []
        preExistingQueueIDs = []
        perTrackStages = [:]
        pipelineTracksByID = [:]
        completedFileByTrackID = [:]
        historicalPlaylistIntents = []
    }

    func refreshCachedMacTrackIDs() {
        let state = MacAudioCacheStore.shared.snapshotState()
        if macLibraryDirectory != MacAudioCacheStore.shared.rootDirectory {
            macLibraryDirectory = MacAudioCacheStore.shared.rootDirectory
        }
        if cachedMacTrackIDs != state.trackIDs {
            cachedMacTrackIDs = state.trackIDs
        }
        if cachedMacArtistTitleKeys != state.normalizedArtistTitleKeys {
            cachedMacArtistTitleKeys = state.normalizedArtistTitleKeys
        }
        if downloadedMacPlaylistIDs != state.spotifyPlaylistIDs {
            downloadedMacPlaylistIDs = state.spotifyPlaylistIDs
        }
        if downloadedMacPlaylistCounts != state.playlistTrackCounts {
            downloadedMacPlaylistCounts = state.playlistTrackCounts
        }
        if downloadedMacAlbumIDs != state.spotifyAlbumIDs {
            downloadedMacAlbumIDs = state.spotifyAlbumIDs
        }
        if downloadedMacAlbumCounts != state.albumTrackCounts {
            downloadedMacAlbumCounts = state.albumTrackCounts
        }
    }

    func chooseUnifiedMacLibraryDirectory() {
        let panel = NSOpenPanel()
        panel.title = "Choose Unified Mac Library Folder (Spotify Downloads & iPod Backups)"
        panel.prompt = "Use Folder"
        panel.directoryURL = MacAudioCacheStore.shared.rootDirectory
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        MacAudioCacheStore.shared.setLibraryDirectory(url)
        refreshCachedMacTrackIDs()
        showToast("Mac Library set to \(url.path)", kind: .success)
    }

    func isSpotifyTrackCachedOnMac(_ track: SpotifyTrack) -> Bool {
        if cachedMacTrackIDs.contains(track.id) {
            return true
        }
        if let key = SyncMetadataIndex.normalizedArtistTitleKey(artist: track.artist, title: track.title),
           cachedMacArtistTitleKeys.contains(key) {
            return true
        }
        return false
    }

    func isSpotifyTrackCachedOnMac(_ trackID: String) -> Bool {
        cachedMacTrackIDs.contains(trackID)
    }

    func cachedMacMP3URL(for spotifyTrack: SpotifyTrack) -> URL? {
        MacAudioCacheStore.shared.cachedAudioURL(
            for: spotifyTrack.id,
            title: spotifyTrack.title,
            artist: spotifyTrack.artist
        )
    }

    func cachedMacMP3URL(for spotifyTrackID: String) -> URL? {
        MacAudioCacheStore.shared.cachedAudioURL(for: spotifyTrackID)
    }

    /// Resolves which playlist folder(s) in `DownloadedPlaylists/` a queued track belongs to.
    private func targetCachePlaylists(for trackID: String) -> [(spotifyPlaylistID: String?, name: String)] {
        var out: [(spotifyPlaylistID: String?, name: String)] = []
        for intent in historicalPlaylistIntents {
            switch intent {
            case .mirrorSpotify(let playlist, let orderedIDs) where orderedIDs.contains(trackID):
                if !out.contains(where: { $0.spotifyPlaylistID == playlist.id }) {
                    out.append((playlist.id, playlist.name))
                }
            case .createCustom(let name, let orderedIDs) where orderedIDs.contains(trackID):
                if !out.contains(where: { $0.spotifyPlaylistID == nil && $0.name == name }) {
                    out.append((nil, name))
                }
            case .appendCustom(let plID, let orderedIDs) where orderedIDs.contains(trackID):
                if let customPL = snapshot.userPlaylists.first(where: { $0.id == plID }),
                   !out.contains(where: { $0.spotifyPlaylistID == nil && $0.name == customPL.name }) {
                    out.append((nil, customPL.name))
                }
            default:
                break
            }
        }
        return out
    }

    /// Resolves which album folder(s) in `Albums/` a queued track belongs to.
    private func targetCacheAlbums(for trackID: String) -> [(spotifyAlbumID: String, artist: String, name: String)] {
        var out: [(spotifyAlbumID: String, artist: String, name: String)] = []
        for intent in historicalPlaylistIntents {
            if case .saveAlbum(let album, let orderedIDs, _) = intent, orderedIDs.contains(trackID) {
                if !out.contains(where: { $0.spotifyAlbumID == album.id }) {
                    out.append((album.id, album.artist, album.name))
                }
            }
        }
        return out
    }

    /// Deterministic synthetic `dbid` for a Mac-cached Spotify track preview.
    static func syntheticMacPreviewDBID(for spotifyTrackID: String) -> UInt64 {
        var hasher = Hasher()
        hasher.combine("mac-cache")
        hasher.combine(spotifyTrackID)
        return UInt64(bitPattern: Int64(hasher.finalize())) | (1 << 63)
    }

    /// Plays a Spotify track from either the connected iPod or the unified `~/Music/iPod Sync/` Mac Library,
    /// building a full multi-song playback queue across EVERY locally playable song in `playlistContext` so
    /// Next / Previous / Auto-Advance work seamlessly even when an iPod isn't synced yet!
    func playSpotifyTrackLocally(_ targetTrack: SpotifyTrack, in playlistContext: [SpotifyTrack] = []) {
        var queueTracks: [IPodTrack] = []
        var localOverrides: [UInt64: URL] = [:]
        var targetResolved: IPodTrack?

        let sourceList = playlistContext.isEmpty ? [targetTrack] : playlistContext
        for sp in sourceList {
            if let ipodMatch = matchingIPodTrack(for: sp) {
                if let art = sp.albumArtURL, inMemoryArtworkByDBID[ipodMatch.dbid] == nil {
                    inMemoryArtworkByDBID[ipodMatch.dbid] = art
                }
                if !queueTracks.contains(where: { $0.dbid == ipodMatch.dbid }) {
                    queueTracks.append(ipodMatch)
                }
                // Also record Mac Library fallback URL if available so playback works even if iPod unmounts
                if let macURL = cachedMacMP3URL(for: sp) {
                    localOverrides[ipodMatch.dbid] = macURL
                }
                if sp.id == targetTrack.id {
                    targetResolved = ipodMatch
                }
            } else if let macURL = cachedMacMP3URL(for: sp) {
                let synID = Self.syntheticMacPreviewDBID(for: sp.id)
                var preview = IPodTrack(dbid: synID)
                preview.title = sp.title
                preview.artist = sp.artist
                preview.album = sp.album
                preview.durationMs = UInt32(max(0, sp.durationMS))
                if let art = sp.albumArtURL {
                    inMemoryArtworkByDBID[synID] = art
                }
                localOverrides[synID] = macURL
                if !queueTracks.contains(where: { $0.dbid == synID }) {
                    queueTracks.append(preview)
                }
                if sp.id == targetTrack.id {
                    targetResolved = preview
                }
            }
        }

        guard let targetResolved else { return }
        player.play(
            track: targetResolved,
            in: queueTracks,
            mountPoint: activeDevice?.mountPoint,
            localURLOverrides: localOverrides
        ) { [weak self] errMsg in
            self?.showToast(errMsg, kind: .error)
        }
    }

    func playMacCachedSpotifyTrack(_ spotifyTrack: SpotifyTrack) {
        playSpotifyTrackLocally(spotifyTrack, in: [spotifyTrack])
    }

    private func enqueueSpotifyTracks(
        _ tracks: [SpotifyTrack],
        headline: String,
        coverURL: URL?,
        intent: QueuedPlaylistIntent?,
        macOnly: Bool = false
    ) {
        let wasAlreadyRunning = activeSync != nil
        pendingMirroredSyncPrompt = nil
        // If previous queue had completely finished, start clean unless user is appending mid-run or has failed items
        if !wasAlreadyRunning && failedTrackIDsInQueue.isEmpty {
            syncQueueTracks = []
            preExistingQueueIDs = []
            perTrackStages = [:]
            completedFileByTrackID = [:]
            uncommittedTrackIDs = []
            historicalPlaylistIntents = []
            macOnlySyncSession = macOnly
        } else if !macOnly {
            // If user queues an iPod sync while a Mac-only download is running, promote the session to flush to iPod
            macOnlySyncSession = false
        }

        if let intent {
            pendingPlaylistIntents.append(intent)
            historicalPlaylistIntents.append(intent)
            // Ensure any already-cached tracks in this playlist or album are immediately linked inside its folder on Mac!
            switch intent {
            case .mirrorSpotify(let playlist, _):
                MacAudioCacheStore.shared.recordDownloadedPlaylist(
                    spotifyPlaylistID: playlist.id,
                    name: playlist.name,
                    tracks: tracks.map { ($0.id, $0.title, $0.artist) }
                )
            case .saveAlbum(let album, _, _):
                MacAudioCacheStore.shared.recordDownloadedAlbum(
                    spotifyAlbumID: album.id,
                    name: album.name,
                    artist: album.artist,
                    releaseYear: album.releaseYear,
                    artworkURL: album.imageURL,
                    tracks: tracks.map { ($0.id, $0.title, $0.artist) }
                )
            case .createCustom(let name, _):
                MacAudioCacheStore.shared.recordDownloadedPlaylist(
                    spotifyPlaylistID: nil,
                    name: name,
                    tracks: tracks.map { ($0.id, $0.title, $0.artist) }
                )
            case .appendCustom(let plID, _):
                if let customPL = snapshot.userPlaylists.first(where: { $0.id == plID }) {
                    MacAudioCacheStore.shared.recordDownloadedPlaylist(
                        spotifyPlaylistID: nil,
                        name: customPL.name,
                        tracks: tracks.map { ($0.id, $0.title, $0.artist) }
                    )
                }
            }
            refreshCachedMacTrackIDs()
        }

        let currentSnap = self.snapshot
        var existingQueueIDs = Set(syncQueueTracks.map(\.id))
        var newlyEnqueuedCount = 0

        for track in tracks {
            pipelineTracksByID[track.id] = track
            if existingQueueIDs.insert(track.id).inserted {
                syncQueueTracks.append(track)
            }

            if macOnly {
                if MacAudioCacheStore.shared.cachedAudioURL(
                    for: track.id,
                    title: track.title,
                    artist: track.artist
                ) != nil {
                    preExistingQueueIDs.insert(track.id)
                    continue
                }
            } else {
                // Skip if already on iPod
                if currentSnap.meta.isTrackOnIPod(
                    spotifyTrackID: track.id,
                    title: track.title,
                    artist: track.artist,
                    snapshot: currentSnap
                ) != nil {
                    preExistingQueueIDs.insert(track.id)
                    continue
                }
            }

            // Skip if already in-flight or completed in current queue
            if let stage = perTrackStages[track.id] {
                switch stage {
                case .queued, .matching, .matched, .downloading, .tagging, .completed:
                    continue
                case .failed:
                    // Re-queue previously failed track automatically if user re-syncs it!
                    break
                }
            }

            if let cachedURL = MacAudioCacheStore.shared.cachedAudioURL(
                for: track.id,
                title: track.title,
                artist: track.artist
            ) {
                completedFileByTrackID[track.id] = cachedURL
                if !uncommittedTrackIDs.contains(track.id) {
                    uncommittedTrackIDs.append(track.id)
                }
                perTrackStages[track.id] = .completed(fileURL: cachedURL)
                newlyEnqueuedCount += 1
            } else {
                perTrackStages[track.id] = .queued
                if !pendingMatchQueue.contains(track.id) {
                    pendingMatchQueue.append(track.id)
                    newlyEnqueuedCount += 1
                }
            }
        }

        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            isSyncQueuePanelExpanded = true
        }

        if wasAlreadyRunning && newlyEnqueuedCount > 0 {
            showToast("Appended \(newlyEnqueuedCount) song\(newlyEnqueuedCount == 1 ? "" : "s") to active queue", kind: .info)
        }

        refreshActiveSyncSummary(fallbackHeadline: headline, coverURL: coverURL)
        pumpLivePipeline()
    }

    private func refreshActiveSyncSummary(fallbackHeadline: String? = nil, coverURL: URL? = nil) {
        let nonPreExisting = syncQueueTracks.filter { !preExistingQueueIDs.contains($0.id) }
        let total = max(1, nonPreExisting.count)
        let doneCount = nonPreExisting.filter { track in
            guard let st = perTrackStages[track.id] else { return false }
            if case .completed = st { return true }
            if case .failed = st { return true }
            return false
        }.count

        let matchingNow = activeMatchTasks.count
        let downloadingNow = activeDownloadTasks.count
        let readyToDownload = pendingDownloadQueue.count
        let waitingCount = pendingMatchQueue.count
        let sub: String = {
            if isFlushingToIPod {
                return "Saving songs & playlists to iPod…"
            }
            var parts: [String] = []
            if downloadingNow > 0 { parts.append("\(downloadingNow) downloading") }
            if matchingNow > 0 { parts.append("\(matchingNow) searching YouTube") }
            if readyToDownload > 0 { parts.append("\(readyToDownload) matched") }
            if waitingCount > 0 && parts.count < 3 { parts.append("\(waitingCount) queued") }
            if !parts.isEmpty {
                return parts.joined(separator: " · ")
            }
            return "\(doneCount) of \(total) ready"
        }()

        if var current = activeSync {
            current.completedCount = doneCount
            current.totalCount = total
            current.subheadline = sub
            if let coverURL { current.currentCoverURL = coverURL }
            activeSync = current
        } else {
            activeSync = ActiveSyncState(
                headline: fallbackHeadline ?? "Syncing to iPod",
                subheadline: sub,
                currentCoverURL: coverURL ?? nonPreExisting.first?.albumArtURL,
                completedCount: doneCount,
                totalCount: total,
                trackProgress: 0
            )
        }
    }

    /// Drives Stage 1 (8 parallel ISRC/YouTube matchers) -> Stage 2 (6 parallel downloaders) -> iPod commit.
    private func pumpLivePipeline() {
        // 1. Fill Stage 1 Matcher slots (up to 8 parallel matchers!)
        while activeMatchTasks.count < maxConcurrentMatchers, !pendingMatchQueue.isEmpty {
            let trackID = pendingMatchQueue.removeFirst()
            guard let track = pipelineTracksByID[trackID] else { continue }
            perTrackStages[trackID] = .matching

            let downloader = self.downloader
            let task = Task { [weak self] in
                do {
                    let candidates = try await downloader.matchCandidates(for: track)
                    if Task.isCancelled { return }
                    await MainActor.run {
                        guard let self else { return }
                        self.activeMatchTasks.removeValue(forKey: trackID)
                        self.perTrackStages[trackID] = .matched
                        self.pendingDownloadQueue.append((trackID, candidates))
                        self.refreshActiveSyncSummary()
                        self.pumpLivePipeline()
                    }
                } catch is CancellationError {
                    return
                } catch {
                    let friendly = YouTubeAudioDownloader.friendlyFailureReason(from: error.localizedDescription)
                    await MainActor.run {
                        guard let self else { return }
                        self.activeMatchTasks.removeValue(forKey: trackID)
                        self.perTrackStages[trackID] = .failed(message: friendly)
                        self.refreshActiveSyncSummary()
                        self.pumpLivePipeline()
                    }
                }
            }
            activeMatchTasks[trackID] = task
        }

        // 2. Fill Stage 2 Audio Download + 4th-Gen 192 kbps MP3 Normalization slots
        let stripArtwork = !(activeDevice?.supportsArtwork ?? false)

        while activeDownloadTasks.count < maxConcurrentDownloaders, !pendingDownloadQueue.isEmpty {
            let (trackID, candidates) = pendingDownloadQueue.removeFirst()
            guard let track = pipelineTracksByID[trackID] else { continue }
            perTrackStages[trackID] = .downloading(progress: 0.0)
            let destPlaylists = targetCachePlaylists(for: trackID)
            let destAlbums = targetCacheAlbums(for: trackID)

            let downloader = self.downloader
            let weakCoordinator = self
            let task = Task { [weak self, weak weakCoordinator] in
                let workTempDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ipodsync-item-\(UUID().uuidString)", isDirectory: true)
                try? FileManager.default.createDirectory(at: workTempDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: workTempDir) }

                do {
                    let dl = try await downloader.downloadMatchedTrack(
                        track,
                        candidates: candidates,
                        destinationDir: workTempDir,
                        stripArtwork: stripArtwork
                    ) { [weakCoordinator] stage in
                        Task { @MainActor [weakCoordinator] in
                            guard let coordinator = weakCoordinator else { return }
                            if case .completed = stage { return } // handled below after caching
                            coordinator.perTrackStages[trackID] = stage
                            if case .downloading(let pct) = stage {
                                coordinator.activeSync?.trackProgress = pct
                            }
                        }
                    }

                    if Task.isCancelled { return }

                    let cachedDest = try MacAudioCacheStore.shared.storeDownloadedTrack(
                        sourceFileURL: dl.localFileURL,
                        track: track,
                        targetPlaylists: destPlaylists,
                        targetAlbums: destAlbums
                    )

                    await MainActor.run {
                        guard let self else { return }
                        self.refreshCachedMacTrackIDs()
                        self.activeDownloadTasks.removeValue(forKey: trackID)
                        self.completedFileByTrackID[trackID] = cachedDest
                        if !self.uncommittedTrackIDs.contains(trackID) {
                            self.uncommittedTrackIDs.append(trackID)
                        }
                        self.perTrackStages[trackID] = .completed(fileURL: cachedDest)
                        self.refreshActiveSyncSummary()
                        self.pumpLivePipeline()
                    }
                } catch is CancellationError {
                    return
                } catch {
                    let friendly = YouTubeAudioDownloader.friendlyFailureReason(from: error.localizedDescription)
                    await MainActor.run {
                        guard let self else { return }
                        self.activeDownloadTasks.removeValue(forKey: trackID)
                        self.perTrackStages[trackID] = .failed(message: friendly)
                        self.refreshActiveSyncSummary()
                        self.pumpLivePipeline()
                    }
                }
            }
            activeDownloadTasks[trackID] = task
        }

        refreshActiveSyncSummary()

        // 3. Flush completed songs & playlist mirrors to iPod whenever in-flight waves settle
        //    (or incrementally every 10 newly downloaded songs so large playlists save progress continuously!)
        let allNetworkWavesDrained = pendingMatchQueue.isEmpty
            && activeMatchTasks.isEmpty
            && pendingDownloadQueue.isEmpty
            && activeDownloadTasks.isEmpty

        if !isFlushingToIPod {
            if macOnlySyncSession || activeDevice == nil {
                if allNetworkWavesDrained {
                    finalizeMacOnlySession()
                }
            } else if allNetworkWavesDrained && (!uncommittedTrackIDs.isEmpty || !pendingPlaylistIntents.isEmpty) {
                flushReadyWorkToIPod(isFinalDrain: true)
            } else if uncommittedTrackIDs.count >= 10 {
                flushReadyWorkToIPod(isFinalDrain: false)
            } else if allNetworkWavesDrained {
                activeSync = nil
            }
        }
    }

    private func finalizeMacOnlySession() {
        let intents = pendingPlaylistIntents
        pendingPlaylistIntents.removeAll()
        let savedCount = uncommittedTrackIDs.count
        uncommittedTrackIDs.removeAll()

        for intent in intents {
            switch intent {
            case .mirrorSpotify(let playlist, let ids):
                let pairs: [(String, String, String)] = ids.compactMap { id in
                    guard let t = pipelineTracksByID[id] else { return nil }
                    return (id, t.title, t.artist)
                }
                MacAudioCacheStore.shared.recordDownloadedPlaylist(
                    spotifyPlaylistID: playlist.id,
                    name: playlist.name,
                    tracks: pairs
                )
            case .saveAlbum(let album, let ids, _):
                let pairs: [(String, String, String)] = ids.compactMap { id in
                    guard let t = pipelineTracksByID[id] else { return nil }
                    return (id, t.title, t.artist)
                }
                MacAudioCacheStore.shared.recordDownloadedAlbum(
                    spotifyAlbumID: album.id,
                    name: album.name,
                    artist: album.artist,
                    releaseYear: album.releaseYear,
                    artworkURL: album.imageURL,
                    tracks: pairs
                )
            case .createCustom(let name, let ids):
                let pairs: [(String, String, String)] = ids.compactMap { id in
                    guard let t = pipelineTracksByID[id] else { return nil }
                    return (id, t.title, t.artist)
                }
                MacAudioCacheStore.shared.recordDownloadedPlaylist(
                    spotifyPlaylistID: nil,
                    name: name,
                    tracks: pairs
                )
            case .appendCustom:
                break
            }
        }

        refreshCachedMacTrackIDs()
        activeSync = nil
        macOnlySyncSession = false
        let failCount = failedTrackIDsInQueue.count
        if failCount > 0 {
            showToast("Saved to Mac Library (\(failCount) failed — click Retry in Queue)", kind: .info)
        } else if savedCount > 0 {
            showToast("Saved \(savedCount) song\(savedCount == 1 ? "" : "s") to Mac Library", kind: .success)
        } else {
            showToast("Already saved in Mac Library", kind: .success)
        }
    }

    private func flushReadyWorkToIPod(isFinalDrain: Bool) {
        guard !isFlushingToIPod, let device = activeDevice else {
            if isFinalDrain { activeSync = nil }
            return
        }

        isFlushingToIPod = true
        refreshActiveSyncSummary()

        let trackIDsToCommit = uncommittedTrackIDs
        uncommittedTrackIDs.removeAll()

        let intentsToCommit: [QueuedPlaylistIntent]
        if isFinalDrain {
            intentsToCommit = pendingPlaylistIntents
            pendingPlaylistIntents.removeAll()
        } else {
            intentsToCommit = []
        }

        var importPairs: [(String, TrackImportItem)] = []
        for id in trackIDsToCommit {
            if let track = pipelineTracksByID[id], let fileURL = completedFileByTrackID[id] {
                importPairs.append((
                    id,
                    TrackImportItem(
                        sourceFileURL: fileURL,
                        title: track.title,
                        artist: track.artist,
                        album: track.album,
                        albumArtist: track.albumArtist,
                        trackNumber: UInt32(max(0, track.trackNumber)),
                        trackCount: track.trackCount.map { UInt32(max(0, $0)) },
                        discNumber: UInt32(max(0, track.discNumber)),
                        year: track.releaseYear.map { UInt32(max(0, $0)) },
                        durationMS: UInt32(max(0, track.durationMS)),
                        isPodcast: false,
                        spotifyTrackID: track.id,
                        artworkURL: track.albumArtURL
                    )
                ))
            }
        }

        let tracksLookup = pipelineTracksByID
        let shouldWriteColorArtwork = isFinalDrain && shouldSyncAlbumArtworkToIPod
        let store = IPodLibraryStore(device: device)

        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<(Int, IPodLibrarySnapshot), Error> in
                do {
                    var workingSnap: IPodLibrarySnapshot
                    var addedNow = 0

                    if !importPairs.isEmpty {
                        let batch = try store.importTracks(importPairs.map(\.1))
                        workingSnap = batch.snapshot
                        addedNow = batch.addedTracks.count
                    } else {
                        workingSnap = try store.load()
                    }

                    func resolveOrderedDBIDs(for spotifyIDs: [String], snap: IPodLibrarySnapshot) -> [UInt64] {
                        spotifyIDs.compactMap { spID in
                            if let mapped = snap.meta.spotifyTrackToDBID[spID],
                               snap.tracks.contains(where: { $0.dbid == mapped }) {
                                return mapped
                            }
                            if let t = tracksLookup[spID] {
                                return snap.meta.isTrackOnIPod(
                                    spotifyTrackID: spID,
                                    title: t.title,
                                    artist: t.artist,
                                    snapshot: snap
                                )
                            }
                            return nil
                        }
                    }

                    for intent in intentsToCommit {
                        switch intent {
                        case .mirrorSpotify(let playlist, let ids):
                            let dbids = resolveOrderedDBIDs(for: ids, snap: workingSnap)
                            workingSnap = try store.syncSpotifyPlaylist(
                                spotifyPlaylistID: playlist.id,
                                name: playlist.name,
                                orderedTrackDBIDs: dbids
                            )
                            let playlistTrackPairs: [(String, String, String)] = ids.compactMap { id in
                                guard let t = tracksLookup[id] else { return nil }
                                return (id, t.title, t.artist)
                            }
                            MacAudioCacheStore.shared.recordDownloadedPlaylist(
                                spotifyPlaylistID: playlist.id,
                                name: playlist.name,
                                tracks: playlistTrackPairs
                            )
                        case .saveAlbum(let album, let ids, let asPlaylist):
                            let dbids = resolveOrderedDBIDs(for: ids, snap: workingSnap)
                            if asPlaylist, !dbids.isEmpty {
                                if let existingPL = workingSnap.userPlaylists.first(where: {
                                    $0.name.caseInsensitiveCompare(album.name) == .orderedSame
                                }) {
                                    workingSnap = try store.updatePlaylist(id: existingPL.id, name: nil, trackDBIDs: dbids)
                                } else {
                                    workingSnap = try store.createCustomPlaylist(name: album.name, trackDBIDs: dbids)
                                }
                            }
                            let albumTrackPairs: [(String, String, String)] = ids.compactMap { id in
                                guard let t = tracksLookup[id] else { return nil }
                                return (id, t.title, t.artist)
                            }
                            MacAudioCacheStore.shared.recordDownloadedAlbum(
                                spotifyAlbumID: album.id,
                                name: album.name,
                                artist: album.artist,
                                releaseYear: album.releaseYear,
                                artworkURL: album.imageURL,
                                tracks: albumTrackPairs
                            )
                        case .createCustom(let name, let ids):
                            let dbids = resolveOrderedDBIDs(for: ids, snap: workingSnap)
                            workingSnap = try store.createCustomPlaylist(name: name, trackDBIDs: dbids)
                            let playlistTrackPairs: [(String, String, String)] = ids.compactMap { id in
                                guard let t = tracksLookup[id] else { return nil }
                                return (id, t.title, t.artist)
                            }
                            MacAudioCacheStore.shared.recordDownloadedPlaylist(
                                spotifyPlaylistID: nil,
                                name: name,
                                tracks: playlistTrackPairs
                            )
                        case .appendCustom(let plID, let ids):
                            let dbids = resolveOrderedDBIDs(for: ids, snap: workingSnap)
                            if let existingPL = workingSnap.userPlaylists.first(where: { $0.id == plID }) {
                                var merged = existingPL.memberDBIDs
                                let set = Set(merged)
                                for id in dbids where !set.contains(id) { merged.append(id) }
                                workingSnap = try store.updatePlaylist(id: plID, name: nil, trackDBIDs: merged)
                                let playlistTrackPairs: [(String, String, String)] = ids.compactMap { id in
                                    guard let t = tracksLookup[id] else { return nil }
                                    return (id, t.title, t.artist)
                                }
                                MacAudioCacheStore.shared.recordDownloadedPlaylist(
                                    spotifyPlaylistID: nil,
                                    name: existingPL.name,
                                    tracks: playlistTrackPairs
                                )
                            }
                        }
                    }

                    // Also warm Mac artwork cache for newly imported tracks, and if `Sync Album Artwork to iPod` is enabled
                    // (on color-screen Click-Wheel iPods), generate `iPod_Control/Artwork/ArtworkDB` + RGB565 `.ithmb` automatically!
                    var coverURLsByDBID: [UInt64: URL] = [:]
                    for tr in workingSnap.musicTracks {
                        if let str = workingSnap.meta.artworkURLByDBID[String(tr.dbid)], let u = URL(string: str) {
                            coverURLsByDBID[tr.dbid] = u
                        }
                    }
                    if shouldWriteColorArtwork && !coverURLsByDBID.isEmpty {
                        var localFilesByDBID: [UInt64: URL] = [:]
                        for (dbid, remote) in coverURLsByDBID {
                            if let local = await ArtworkDiskCache.shared.ensureCachedFile(for: remote) {
                                localFilesByDBID[dbid] = local
                            }
                        }
                        workingSnap = try store.syncColorIPodArtworkDatabase(
                            imageFileByDBID: localFilesByDBID,
                            enabled: true
                        )
                    } else if !importPairs.isEmpty {
                        let newArtURLs = importPairs.compactMap(\.1.artworkURL)
                        Task.detached(priority: .utility) {
                            for u in Set(newArtURLs) {
                                _ = await ArtworkDiskCache.shared.ensureCachedFile(for: u)
                            }
                        }
                    }

                    return .success((addedNow, workingSnap))
                } catch {
                    return .failure(error)
                }
            }.value

            self.isFlushingToIPod = false

            switch result {
            case .success(let (addedNow, finalSnap)):
                self.snapshot = finalSnap
                self.refreshCachedMacTrackIDs()
                self.deviceMonitor.rescan()
                let hasMoreWork = !self.pendingMatchQueue.isEmpty
                    || !self.activeMatchTasks.isEmpty
                    || !self.pendingDownloadQueue.isEmpty
                    || !self.activeDownloadTasks.isEmpty
                    || !self.uncommittedTrackIDs.isEmpty
                    || !self.pendingPlaylistIntents.isEmpty

                if hasMoreWork {
                    self.pumpLivePipeline()
                } else {
                    self.activeSync = nil
                    let failCount = self.failedTrackIDsInQueue.count
                    if failCount > 0 {
                        self.showToast("Sync finished (\(failCount) failed — click Retry in Queue)", kind: .info)
                    } else {
                        self.showToast("Synced cleanly to \(device.displayName)\(addedNow > 0 ? " (+\(addedNow) new)" : "")", kind: .success)
                    }
                }
            case .failure(let err):
                self.activeSync = nil
                self.showToast("iPod database write failed: \(err.localizedDescription)", kind: .error)
            }
        }
    }

    // MARK: - Self-Healing Downloader & GitHub App Updates

    func openSettings(tab: SettingsTab? = nil) {
        if let tab {
            selectedSettingsTab = tab
        }
        withAnimation(.easeOut(duration: 0.16)) {
            isSettingsPresented = true
        }
    }

    func closeSettings() {
        withAnimation(.easeOut(duration: 0.14)) {
            isSettingsPresented = false
        }
    }

    func refreshYtDlpVersion() {
        Task {
            if let ver = await BundledBinaries.shared.currentYtDlpVersion() {
                self.updater.ytDlpVersion = ver
            } else {
                self.updater.ytDlpVersion = "Bundled"
            }
        }
    }

    private func performStartupAutoUpdatesIfEnabled() async {
        if let ver = await BundledBinaries.shared.currentYtDlpVersion() {
            self.updater.ytDlpVersion = ver
        } else {
            self.updater.ytDlpVersion = "Bundled"
        }

        if updater.autoCheckAppUpdates {
            await updater.checkForAppUpdates(silentIfNoRelease: true)
            if case .updateAvailable(let rel) = updater.status {
                showToast("iPod Sync v\(rel.versionString) available in Settings", kind: .info)
            }
        }

        // Check GitHub first (~150ms) — ONLY run `yt-dlp -U` if a newer version actually exists!
        await updater.checkForYtDlpUpdate(installedVersion: updater.ytDlpVersion)
        if updater.autoUpdateYtDlp, case .updateAvailable = updater.ytDlpStatus {
            updateDownloaderBinary()
        }
    }

    func checkForAppUpdatesNow() {
        Task {
            await updater.checkForAppUpdates(silentIfNoRelease: false)
            switch updater.status {
            case .upToDate(let v):
                showToast("iPod Sync v\(v) is up to date", kind: .success)
            case .updateAvailable(let rel):
                showToast("v\(rel.versionString) available — click Install", kind: .info)
            case .error(let msg):
                showToast(msg, kind: .info)
            default:
                break
            }
        }
    }

    func installAvailableAppUpdate(_ release: GitHubReleaseInfo) {
        guard activeSync == nil && activeBackup == nil else {
            showToast("Wait for current sync or backup to finish before updating", kind: .error)
            return
        }
        Task {
            do {
                try await updater.downloadAndInstallUpdate(release)
            } catch {
                showToast("Update failed: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    /// Checks GitHub Releases for a newer `yt-dlp` first (~150ms); only downloads if an update is actually available.
    func checkOrUpdateYtDlp() {
        guard !isUpdatingDownloader else { return }
        if case .updateAvailable = updater.ytDlpStatus {
            updateDownloaderBinary()
            return
        }
        Task {
            let current = await BundledBinaries.shared.currentYtDlpVersion() ?? updater.ytDlpVersion
            self.updater.ytDlpVersion = current
            await updater.checkForYtDlpUpdate(installedVersion: current)
            switch updater.ytDlpStatus {
            case .upToDate(let v):
                showToast("YouTube downloader (\(v)) is up to date", kind: .success)
            case .updateAvailable(let latest):
                showToast("New YouTube downloader \(latest) found — click Update", kind: .info)
            case .error(let msg):
                showToast(msg, kind: .error)
            default:
                break
            }
        }
    }

    func updateDownloaderBinary() {
        guard !isUpdatingDownloader else { return }
        isUpdatingDownloader = true
        if case .updateAvailable(let latest) = updater.ytDlpStatus {
            updater.ytDlpStatus = .updating(targetVersion: latest)
        } else {
            updater.ytDlpStatus = .updating(targetVersion: "")
        }
        Task {
            defer { self.isUpdatingDownloader = false }
            do {
                let output = try await BundledBinaries.shared.updateYtDlp()
                if let ver = await BundledBinaries.shared.currentYtDlpVersion() {
                    self.updater.ytDlpVersion = ver
                    self.updater.ytDlpStatus = .upToDate(version: ver)
                }
                let firstLine = output.split(separator: "\n").last.map(String.init) ?? "Downloader updated"
                showToast(firstLine, kind: .success)
            } catch {
                self.updater.ytDlpStatus = .error("Update failed")
                showToast("Updater error: \(error.localizedDescription)", kind: .error)
            }
        }
    }

    // MARK: - Demo Mode Fixture (for rapid UI preview via --demo-spotify)

    private func populateDemoSpotify() {
        self.spotifyUser = SpotifyUser(id: "demo", displayName: "Sarah", email: nil, avatarURL: nil, product: "premium")
        let liked = SpotifyPlaylist.likedSongs(trackCount: 4, ownerName: "Sarah")
        let roadTrip = SpotifyPlaylist(
            id: "demo-roadtrip",
            name: "Late Night Drive '26",
            descriptionText: "Coastline classics & synthwave",
            ownerName: "Sarah",
            trackCount: 5,
            imageURL: nil,
            isLikedSongs: false,
            snapshotID: "1"
        )
        let gym = SpotifyPlaylist(
            id: "demo-gym",
            name: "Morning Run",
            descriptionText: nil,
            ownerName: "Sarah",
            trackCount: 3,
            imageURL: nil,
            isLikedSongs: false,
            snapshotID: "1"
        )
        self.spotifyPlaylists = [liked, roadTrip, gym]
        let sampleTracks: [SpotifyTrack] = [
            SpotifyTrack(id: "sp1", uri: "spotify:track:1", title: "Dreams", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", albumID: "demo-album-rumours", albumArtist: "Fleetwood Mac", trackNumber: 2, trackCount: 11, discNumber: 1, releaseYear: 1977, durationMS: 257000, isrc: "USWB10400042", albumArtURL: nil, spotifyURL: nil, explicit: false),
            SpotifyTrack(id: "sp2", uri: "spotify:track:2", title: "Midnight City", artist: "M83", primaryArtist: "M83", artists: ["M83"], album: "Hurry Up, We're Dreaming", albumID: "demo-album-m83", albumArtist: "M83", trackNumber: 2, trackCount: 22, discNumber: 1, releaseYear: 2011, durationMS: 243000, isrc: "GBCPZ1102607", albumArtURL: nil, spotifyURL: nil, explicit: false),
            SpotifyTrack(id: "sp3", uri: "spotify:track:3", title: "Nights", artist: "Frank Ocean", primaryArtist: "Frank Ocean", artists: ["Frank Ocean"], album: "Blonde", albumID: "demo-album-blonde", albumArtist: "Frank Ocean", trackNumber: 9, trackCount: 17, discNumber: 1, releaseYear: 2016, durationMS: 307000, isrc: "QZ5AB1600009", albumArtURL: nil, spotifyURL: nil, explicit: true),
            SpotifyTrack(id: "sp4", uri: "spotify:track:4", title: "Veridis Quo", artist: "Daft Punk", primaryArtist: "Daft Punk", artists: ["Daft Punk"], album: "Discovery", albumID: "demo-album-discovery", albumArtist: "Daft Punk", trackNumber: 11, trackCount: 14, discNumber: 1, releaseYear: 2001, durationMS: 345000, isrc: "GBDUW0000068", albumArtURL: nil, spotifyURL: nil, explicit: false),
            SpotifyTrack(id: "sp5", uri: "spotify:track:5", title: "Ribs", artist: "Lorde", primaryArtist: "Lorde", artists: ["Lorde"], album: "Pure Heroine", albumID: "demo-album-pure", albumArtist: "Lorde", trackNumber: 4, trackCount: 10, discNumber: 1, releaseYear: 2013, durationMS: 258000, isrc: "NZUM71300129", albumArtURL: nil, spotifyURL: nil, explicit: false),
        ]
        self.tracksByPlaylistID[liked.id] = Array(sampleTracks.prefix(4))
        self.tracksByPlaylistID[roadTrip.id] = sampleTracks
        self.tracksByPlaylistID[gym.id] = Array(sampleTracks.suffix(3))

        let rumours = SpotifyAlbum(id: "demo-album-rumours", name: "Rumours", artist: "Fleetwood Mac", releaseYear: 1977, trackCount: 4, albumType: "album")
        let discovery = SpotifyAlbum(id: "demo-album-discovery", name: "Discovery", artist: "Daft Punk", releaseYear: 2001, trackCount: 3, albumType: "album")
        self.spotifyAlbums = [rumours, discovery]
        self.albumDetailsByID = [rumours.id: rumours, discovery.id: discovery]
        self.tracksByAlbumID[rumours.id] = [
            SpotifyTrack(id: "sp-rum-1", uri: "spotify:track:rum1", title: "Second Hand News", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", albumID: rumours.id, albumArtist: "Fleetwood Mac", trackNumber: 1, trackCount: 4, discNumber: 1, releaseYear: 1977, durationMS: 176000),
            sampleTracks[0],
            SpotifyTrack(id: "sp-rum-3", uri: "spotify:track:rum3", title: "Never Going Back Again", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", albumID: rumours.id, albumArtist: "Fleetwood Mac", trackNumber: 3, trackCount: 4, discNumber: 1, releaseYear: 1977, durationMS: 134000),
            SpotifyTrack(id: "sp-rum-4", uri: "spotify:track:rum4", title: "The Chain", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", albumID: rumours.id, albumArtist: "Fleetwood Mac", trackNumber: 4, trackCount: 4, discNumber: 1, releaseYear: 1977, durationMS: 270000),
        ]
        self.tracksByAlbumID[discovery.id] = [
            SpotifyTrack(id: "sp-dis-1", uri: "spotify:track:dis1", title: "One More Time", artist: "Daft Punk", primaryArtist: "Daft Punk", artists: ["Daft Punk"], album: "Discovery", albumID: discovery.id, albumArtist: "Daft Punk", trackNumber: 1, trackCount: 3, discNumber: 1, releaseYear: 2001, durationMS: 320000),
            SpotifyTrack(id: "sp-dis-2", uri: "spotify:track:dis2", title: "Digital Love", artist: "Daft Punk", primaryArtist: "Daft Punk", artists: ["Daft Punk"], album: "Discovery", albumID: discovery.id, albumArtist: "Daft Punk", trackNumber: 2, trackCount: 3, discNumber: 1, releaseYear: 2001, durationMS: 298000),
            sampleTracks[3],
        ]
    }
}
