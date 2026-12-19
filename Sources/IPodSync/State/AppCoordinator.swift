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

    // MARK: - Spotify State
    @Published private(set) var spotifyUser: SpotifyUser?
    @Published private(set) var spotifyPlaylists: [SpotifyPlaylist] = []
    @Published private(set) var tracksByPlaylistID: [String: [SpotifyTrack]] = [:]
    @Published private(set) var nextTrackPageURLByPlaylistID: [String: URL] = [:]
    @Published private(set) var totalTracksByPlaylistID: [String: Int] = [:]
    @Published private(set) var loadingPlaylistIDs: Set<String> = []
    @Published private(set) var loadingMorePlaylistIDs: Set<String> = []
    @Published private(set) var isAuthenticatingSpotify: Bool = false
    @Published private(set) var isLoadingSpotifyPlaylists: Bool = false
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

    init(snapshotMode: Bool = false) {
        let args = CommandLine.arguments
        self.demoSpotifyMode = args.contains("--demo-spotify")
        self.deviceMonitor = DeviceMonitor(simulatedFolderURL: nil, startObservingWorkspace: !snapshotMode)

        guard !snapshotMode else { return }

        NSApplication.shared.appearance = themePreference.nsAppearance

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

    func isSpotifyPlaylistLinked(_ playlist: SpotifyPlaylist) -> Bool {
        guard let ipodID = snapshot.meta.spotifyPlaylistToID[playlist.id] else { return false }
        return snapshot.userPlaylists.contains(where: { $0.id == ipodID })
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

    /// Exports tracks to a folder on the Mac, automatically grouping songs into their playlist subfolders
    /// (plus `"Unsorted Songs"` and `"Podcasts"` when backing up the library), or directly into `<PlaylistName>/` when backing up a single playlist.
    func exportTracksToMac(_ tracks: [IPodTrack], singlePlaylistName: String? = nil) {
        guard !tracks.isEmpty, let device = activeDevice else { return }
        guard activeBackup == nil else {
            showToast("A backup is already running", kind: .info)
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose Backup Folder on Your Mac"
        panel.prompt = "Back Up Here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destDir = panel.url else { return }

        // Build DBID -> [Playlist Folder Name] mapping from current iPod snapshot
        var foldersByDBID: [UInt64: [String]] = [:]
        if let single = singlePlaylistName?.trimmingCharacters(in: .whitespacesAndNewlines), !single.isEmpty {
            let folder = Self.safeFilename(single)
            for t in tracks {
                foldersByDBID[t.dbid] = [folder]
            }
        } else if tracks.count > 1 {
            for pl in snapshot.userPlaylists {
                let plFolder = Self.safeFilename(pl.name)
                for memberID in pl.memberDBIDs {
                    if !(foldersByDBID[memberID]?.contains(plFolder) ?? false) {
                        foldersByDBID[memberID, default: []].append(plFolder)
                    }
                }
            }
        }

        let organizeIntoSubfolders = singlePlaylistName != nil || tracks.count > 1
        let folderName = destDir.lastPathComponent
        activeBackup = ActiveBackupState(
            destinationName: folderName,
            currentTrackTitle: "Preparing \(tracks.count) track(s)…",
            completedCount: 0,
            totalCount: tracks.count
        )

        let mount = device.mountPoint
        let weakCoordinator = self
        backupTask = Task.detached(priority: .userInitiated) { [weak weakCoordinator] in
            var copied = 0
            let total = tracks.count
            let fm = FileManager.default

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
                let artist = Self.safeFilename(track.artist ?? "Unknown Artist")
                let title = Self.safeFilename(track.title ?? src.deletingPathExtension().lastPathComponent)
                let ext = src.pathExtension.isEmpty ? "mp3" : src.pathExtension

                let targetSubfolders: [URL]
                if !organizeIntoSubfolders {
                    targetSubfolders = [destDir]
                } else if track.isPodcast {
                    targetSubfolders = [destDir.appendingPathComponent("Podcasts", isDirectory: true)]
                } else if let assigned = foldersByDBID[track.dbid], !assigned.isEmpty {
                    targetSubfolders = assigned.map { destDir.appendingPathComponent($0, isDirectory: true) }
                } else {
                    targetSubfolders = [destDir.appendingPathComponent("Unsorted Songs", isDirectory: true)]
                }

                var firstWrittenURL: URL?
                for subDir in targetSubfolders {
                    try? fm.createDirectory(at: subDir, withIntermediateDirectories: true)
                    var target = subDir.appendingPathComponent("\(artist) - \(title).\(ext)")
                    var suffix = 2
                    while fm.fileExists(atPath: target.path) {
                        target = subDir.appendingPathComponent("\(artist) - \(title) (\(suffix)).\(ext)")
                        suffix += 1
                    }
                    if let first = firstWrittenURL {
                        // Use an APFS hardlink when a song belongs to multiple playlists so it takes zero duplicate disk space!
                        if (try? fm.linkItem(at: first, to: target)) == nil {
                            try? fm.copyItem(at: first, to: target)
                        }
                    } else if (try? fm.copyItem(at: src, to: target)) != nil {
                        firstWrittenURL = target
                        copied += 1
                    }
                }
            }
            let wasCancelled = Task.isCancelled
            let finalCopied = copied
            await MainActor.run { [weakCoordinator] in
                weakCoordinator?.activeBackup = nil
                weakCoordinator?.backupTask = nil
                if wasCancelled {
                    weakCoordinator?.showToast("Backup cancelled (\(finalCopied) copied to “\(folderName)”)", kind: .info)
                } else {
                    weakCoordinator?.showToast("Backed up \(finalCopied) track(s) by playlist into “\(folderName)”", kind: .success)
                }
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
            self.tracksByPlaylistID = [:]
            self.nextTrackPageURLByPlaylistID = [:]
            self.totalTracksByPlaylistID = [:]
            self.loadingMorePlaylistIDs = []
            self.pendingMirroredSyncPrompt = nil
            self.pendingPlaylistRenames = []
            if case .spotifyPlaylist = selection {
                selection = .spotifyConnect
            }
            showToast("Disconnected Spotify account", kind: .info)
        }
    }

    func refreshSpotifyPlaylists() async {
        if demoSpotifyMode { return }
        guard spotifyUser != nil else { return }
        isLoadingSpotifyPlaylists = true
        defer { isLoadingSpotifyPlaylists = false }
        do {
            let lists = try await spotifyClient.fetchPlaylists()
            self.spotifyPlaylists = lists
            evaluatePlaylistRenamePrompts()
            // Preload track lists for mirrored playlists & playlists in the background so missing counts show immediately on iPod views
            prefetchPlaylistTracksForMissingCounts(lists)
        } catch {
            showToast("Spotify playlist refresh failed: \(error.localizedDescription)", kind: .error)
        }
    }

    private func prefetchPlaylistTracksForMissingCounts(_ playlists: [SpotifyPlaylist]) {
        // Preload tracks for playlists already mirrored on the iPod (skip huge 1,000+ playlists like Liked Songs) so missing counts show immediately without spamming background network updates
        let linkedOnly = playlists.filter {
            !$0.isLikedSongs && $0.trackCount <= 500 && isSpotifyPlaylistLinked($0) && tracksByPlaylistID[$0.id] == nil
        }
        if linkedOnly.isEmpty {
            evaluateMirroredSyncPrompt()
            return
        }
        Task {
            var batch: [String: [SpotifyTrack]] = [:]
            for pl in linkedOnly {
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
        case .queued, .matching, .downloading, .tagging:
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
        guard activeDevice != nil else {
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
        // Re-queue any playlist intent that referenced this track so the playlist order updates once it downloads
        for hist in historicalPlaylistIntents {
            switch hist {
            case .mirrorSpotify(_, let ids) where ids.contains(trackID):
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
                case .queued, .matching, .downloading, .tagging:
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

    private static var persistentMP3CacheDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base
            .appendingPathComponent("iPod Sync", isDirectory: true)
            .appendingPathComponent("SpotifyMP3Cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func enqueueSpotifyTracks(
        _ tracks: [SpotifyTrack],
        headline: String,
        coverURL: URL?,
        intent: QueuedPlaylistIntent?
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
        }

        if let intent {
            pendingPlaylistIntents.append(intent)
            historicalPlaylistIntents.append(intent)
        }

        let currentSnap = self.snapshot
        let cacheDir = Self.persistentMP3CacheDir
        var existingQueueIDs = Set(syncQueueTracks.map(\.id))
        var newlyEnqueuedCount = 0

        for track in tracks {
            pipelineTracksByID[track.id] = track
            if existingQueueIDs.insert(track.id).inserted {
                syncQueueTracks.append(track)
            }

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

            // Skip if already in-flight or completed in current queue
            if let stage = perTrackStages[track.id] {
                switch stage {
                case .queued, .matching, .downloading, .tagging, .completed:
                    continue
                case .failed:
                    // Re-queue previously failed track automatically if user re-syncs it!
                    break
                }
            }

            let cachedURL = cacheDir.appendingPathComponent("\(track.id).mp3")
            if FileManager.default.fileExists(atPath: cachedURL.path) {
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
        let sub: String = {
            if isFlushingToIPod {
                return "Writing tracks & playlists to iPod database…"
            }
            if matchingNow > 0 || downloadingNow > 0 {
                return "\(downloadingNow) downloading • \(matchingNow) matching in parallel"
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
        let cacheDir = Self.persistentMP3CacheDir

        while activeDownloadTasks.count < maxConcurrentDownloaders, !pendingDownloadQueue.isEmpty {
            let (trackID, candidates) = pendingDownloadQueue.removeFirst()
            guard let track = pipelineTracksByID[trackID] else { continue }
            perTrackStages[trackID] = .downloading(progress: 0.0)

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

                    let cachedDest = cacheDir.appendingPathComponent("\(trackID).mp3")
                    if FileManager.default.fileExists(atPath: cachedDest.path) {
                        try? FileManager.default.removeItem(at: cachedDest)
                    }
                    try FileManager.default.copyItem(at: dl.localFileURL, to: cachedDest)

                    await MainActor.run {
                        guard let self else { return }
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
            if allNetworkWavesDrained && (!uncommittedTrackIDs.isEmpty || !pendingPlaylistIntents.isEmpty) {
                flushReadyWorkToIPod(isFinalDrain: true)
            } else if uncommittedTrackIDs.count >= 10 {
                flushReadyWorkToIPod(isFinalDrain: false)
            } else if allNetworkWavesDrained {
                activeSync = nil
            }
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
                        spotifyTrackID: track.id
                    )
                ))
            }
        }

        let tracksLookup = pipelineTracksByID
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
                        case .createCustom(let name, let ids):
                            let dbids = resolveOrderedDBIDs(for: ids, snap: workingSnap)
                            workingSnap = try store.createCustomPlaylist(name: name, trackDBIDs: dbids)
                        case .appendCustom(let plID, let ids):
                            let dbids = resolveOrderedDBIDs(for: ids, snap: workingSnap)
                            if let existingPL = workingSnap.userPlaylists.first(where: { $0.id == plID }) {
                                var merged = existingPL.memberDBIDs
                                let set = Set(merged)
                                for id in dbids where !set.contains(id) { merged.append(id) }
                                workingSnap = try store.updatePlaylist(id: plID, name: nil, trackDBIDs: merged)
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
            SpotifyTrack(id: "sp1", uri: "spotify:track:1", title: "Dreams", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", albumArtist: "Fleetwood Mac", trackNumber: 2, trackCount: 11, discNumber: 1, releaseYear: 1977, durationMS: 257000, isrc: "USWB10400042", albumArtURL: nil, spotifyURL: nil, explicit: false),
            SpotifyTrack(id: "sp2", uri: "spotify:track:2", title: "Midnight City", artist: "M83", primaryArtist: "M83", artists: ["M83"], album: "Hurry Up, We're Dreaming", albumArtist: "M83", trackNumber: 2, trackCount: 22, discNumber: 1, releaseYear: 2011, durationMS: 243000, isrc: "GBCPZ1102607", albumArtURL: nil, spotifyURL: nil, explicit: false),
            SpotifyTrack(id: "sp3", uri: "spotify:track:3", title: "Nights", artist: "Frank Ocean", primaryArtist: "Frank Ocean", artists: ["Frank Ocean"], album: "Blonde", albumArtist: "Frank Ocean", trackNumber: 9, trackCount: 17, discNumber: 1, releaseYear: 2016, durationMS: 307000, isrc: "QZ5AB1600009", albumArtURL: nil, spotifyURL: nil, explicit: true),
            SpotifyTrack(id: "sp4", uri: "spotify:track:4", title: "Veridis Quo", artist: "Daft Punk", primaryArtist: "Daft Punk", artists: ["Daft Punk"], album: "Discovery", albumArtist: "Daft Punk", trackNumber: 11, trackCount: 14, discNumber: 1, releaseYear: 2001, durationMS: 345000, isrc: "GBDUW0000068", albumArtURL: nil, spotifyURL: nil, explicit: false),
            SpotifyTrack(id: "sp5", uri: "spotify:track:5", title: "Ribs", artist: "Lorde", primaryArtist: "Lorde", artists: ["Lorde"], album: "Pure Heroine", albumArtist: "Lorde", trackNumber: 4, trackCount: 10, discNumber: 1, releaseYear: 2013, durationMS: 258000, isrc: "NZUM71300129", albumArtURL: nil, spotifyURL: nil, explicit: false),
        ]
        self.tracksByPlaylistID[liked.id] = Array(sampleTracks.prefix(4))
        self.tracksByPlaylistID[roadTrip.id] = sampleTracks
        self.tracksByPlaylistID[gym.id] = Array(sampleTracks.suffix(3))
    }
}
