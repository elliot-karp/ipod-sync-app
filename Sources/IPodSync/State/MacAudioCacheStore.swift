//
//  MacAudioCacheStore.swift
//  IPodSync
//
//  Clean, unified Mac Library (`~/Music/iPod Sync/` — configurable in `⌘, -> Storage`).
//  Finder only shows three clean top-level media folders:
//      ~/Music/iPod Sync/
//      ├── Playlists/
//      │   ├── bingbong/
//      │   ├── On spruce st./
//      │   ├── Rob's Favs/
//      │   └── ...
//      ├── Podcasts/
//      ├── Unsorted Songs/
//      └── .ipodsync/
//          └── library.json     <-- ONE unified hidden manifest (`MacBackupManifest`)
//
//  Origin tracking:
//  - Playlists downloaded/synced from Spotify carry `linkedSpotifyPlaylistID` + `orderedSpotifyTrackIDs` in `.ipodsync/library.json`.
//  - Songs downloaded from Spotify carry `spotifyTrackID` in `.ipodsync/library.json` (plus `comment=spotify:track:<id>` in ID3v2.3).
//  - Local / backed-up iPod playlists (like `Rob's Favs`) have `linkedSpotifyPlaylistID == nil`, so they never trigger Spotify syncs.
//

import Foundation
import IPodCore
import SpotifyAudioKit

final class MacAudioCacheStore: @unchecked Sendable {
    static let shared = MacAudioCacheStore()
    static let customLibraryPathDefaultsKey = "ipodsync.macLibraryPath"

    private(set) var rootDirectory: URL
    private let legacyFlatCacheDir: URL
    private let lock = NSLock()

    private var manifest: MacBackupManifest
    /// Fast in-memory index: `spotifyTrackID` -> relative path inside `rootDirectory` (e.g. `"Playlists/bingbong/Duster - Inside Out.mp3"`).
    private var relPathBySpotifyTrackID: [String: String] = [:]
    /// Fast in-memory index: normalized `"artist||title"` -> relative path inside `rootDirectory`.
    private var relPathByNormalizedArtistTitle: [String: String] = [:]

    static var defaultLibraryDirectory: URL {
        let musicBase = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Music", isDirectory: true)
        return musicBase.appendingPathComponent("iPod Sync", isDirectory: true)
    }

    init(rootDirectory: URL? = nil) {
        let resolvedRoot: URL = {
            if let rootDirectory { return rootDirectory }
            if let saved = UserDefaults.standard.string(forKey: Self.customLibraryPathDefaultsKey),
               !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return URL(fileURLWithPath: (saved as NSString).expandingTildeInPath).standardizedFileURL
            }
            return Self.defaultLibraryDirectory
        }()
        self.rootDirectory = resolvedRoot

        let cachesBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.legacyFlatCacheDir = cachesBase
            .appendingPathComponent("iPod Sync", isDirectory: true)
            .appendingPathComponent("SpotifyMP3Cache", isDirectory: true)

        Self.ensureStandardDirectories(in: resolvedRoot)
        self.manifest = MacBackupManifest.load(from: resolvedRoot) ?? Self.emptyManifest()

        migrateLegacyTopLevelLayoutIfNeeded()
        migrateLegacyFlatCacheIfNeeded()
        rebuildInMemoryLookups()
    }

    private static func emptyManifest() -> MacBackupManifest {
        MacBackupManifest(
            sourceIPodName: "Mac Library",
            wasOffloaded: false,
            tracks: [],
            playlists: []
        )
    }

    private static func ensureStandardDirectories(in root: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: root.appendingPathComponent("Playlists", isDirectory: true), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("Albums", isDirectory: true), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("Podcasts", isDirectory: true), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("Unsorted Songs", isDirectory: true), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent(MacBackupManifest.hiddenDirectoryName, isDirectory: true), withIntermediateDirectories: true)
    }

    /// Updates the unified Mac Library directory (from `⌘, -> Storage`), reloading `.ipodsync/library.json` immediately.
    func setLibraryDirectory(_ newURL: URL) {
        let standardized = newURL.standardizedFileURL
        Self.ensureStandardDirectories(in: standardized)
        if standardized.path == Self.defaultLibraryDirectory.standardizedFileURL.path {
            UserDefaults.standard.removeObject(forKey: Self.customLibraryPathDefaultsKey)
        } else {
            UserDefaults.standard.set(standardized.path, forKey: Self.customLibraryPathDefaultsKey)
        }

        lock.lock()
        self.rootDirectory = standardized
        self.manifest = MacBackupManifest.load(from: standardized) ?? Self.emptyManifest()
        lock.unlock()

        migrateLegacyTopLevelLayoutIfNeeded()
        rebuildInMemoryLookups()
    }

    /// Reloads `.ipodsync/library.json` from disk (called after iPod backups/restores write to `.ipodsync/library.json`).
    func reloadFromDisk() {
        lock.lock()
        self.manifest = MacBackupManifest.load(from: rootDirectory) ?? Self.emptyManifest()
        lock.unlock()
        rebuildInMemoryLookups()
    }

    // MARK: - Queries

    struct SnapshotState: Equatable {
        let trackIDs: Set<String>
        let normalizedArtistTitleKeys: Set<String>
        let spotifyPlaylistIDs: Set<String>
        let playlistTrackCounts: [String: Int]
        let spotifyAlbumIDs: Set<String>
        let albumTrackCounts: [String: Int]
    }

    func snapshotState() -> SnapshotState {
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        var validTrackIDs = Set<String>()
        for (spID, rel) in relPathBySpotifyTrackID {
            if fm.fileExists(atPath: rootDirectory.appendingPathComponent(rel).path) {
                validTrackIDs.insert(spID)
            }
        }

        var downloadedPlaylistIDs = Set<String>()
        var countsByPlaylistID: [String: Int] = [:]
        for pl in manifest.playlists {
            guard let spPlaylistID = pl.linkedSpotifyPlaylistID, !spPlaylistID.isEmpty else { continue }
            let existingFilesCount = pl.orderedRelativePaths.filter {
                fm.fileExists(atPath: rootDirectory.appendingPathComponent($0).path)
            }.count
            let spTrackedCount = (pl.orderedSpotifyTrackIDs ?? []).filter { validTrackIDs.contains($0) }.count
            let availableCount = max(existingFilesCount, spTrackedCount)
            if availableCount > 0 {
                downloadedPlaylistIDs.insert(spPlaylistID)
                countsByPlaylistID[spPlaylistID] = availableCount
            }
        }

        var downloadedAlbumIDs = Set<String>()
        var countsByAlbumID: [String: Int] = [:]
        for al in manifest.albums ?? [] {
            guard !al.spotifyAlbumID.isEmpty else { continue }
            let existingFilesCount = al.orderedRelativePaths.filter {
                fm.fileExists(atPath: rootDirectory.appendingPathComponent($0).path)
            }.count
            let spTrackedCount = (al.orderedSpotifyTrackIDs ?? []).filter { validTrackIDs.contains($0) }.count
            let availableCount = max(existingFilesCount, spTrackedCount)
            if availableCount > 0 {
                downloadedAlbumIDs.insert(al.spotifyAlbumID)
                countsByAlbumID[al.spotifyAlbumID] = availableCount
            }
        }

        return SnapshotState(
            trackIDs: validTrackIDs,
            normalizedArtistTitleKeys: Set(relPathByNormalizedArtistTitle.keys),
            spotifyPlaylistIDs: downloadedPlaylistIDs,
            playlistTrackCounts: countsByPlaylistID,
            spotifyAlbumIDs: downloadedAlbumIDs,
            albumTrackCounts: countsByAlbumID
        )
    }

    /// Resolves local audio file in `~/Music/iPod Sync/` by exact `spotifyTrackID` OR normalized `(artist, title)`.
    func cachedAudioURL(for spotifyTrackID: String, title: String? = nil, artist: String? = nil) -> URL? {
        lock.lock()
        let directRel = relPathBySpotifyTrackID[spotifyTrackID]
        let keyRel: String? = {
            guard let key = SyncMetadataIndex.normalizedArtistTitleKey(artist: artist, title: title) else { return nil }
            return relPathByNormalizedArtistTitle[key]
        }()
        let root = self.rootDirectory
        lock.unlock()

        let fm = FileManager.default
        if let directRel {
            let url = root.appendingPathComponent(directRel)
            if fm.fileExists(atPath: url.path) { return url }
        }
        if let keyRel {
            let url = root.appendingPathComponent(keyRel)
            if fm.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    struct RestorablePlaylistSummary: Identifiable, Equatable {
        let id: String
        let name: String
        let folderName: String
        let trackCount: Int
        let linkedSpotifyPlaylistID: String?
    }

    /// Lists every playlist in `~/Music/iPod Sync/` (from `.ipodsync/library.json` + `Playlists/*` + `Unsorted Songs` + `Podcasts`).
    func availableMacPlaylists() -> [RestorablePlaylistSummary] {
        let fm = FileManager.default
        lock.lock()
        let root = self.rootDirectory
        let currentManifest = self.manifest
        lock.unlock()

        var resultsByNameLower: [String: RestorablePlaylistSummary] = [:]

        // 1. Playlists recorded in `.ipodsync/library.json`
        for pl in currentManifest.playlists {
            let existingCount = pl.orderedRelativePaths.filter {
                fm.fileExists(atPath: root.appendingPathComponent($0).path)
            }.count
            guard existingCount > 0 else { continue }
            resultsByNameLower[pl.name.lowercased()] = RestorablePlaylistSummary(
                id: pl.name,
                name: pl.name,
                folderName: Self.safeFolderName(pl.name),
                trackCount: existingCount,
                linkedSpotifyPlaylistID: pl.linkedSpotifyPlaylistID
            )
        }

        // 2. Any plain subfolders inside `Playlists/`
        let playlistsDir = root.appendingPathComponent("Playlists", isDirectory: true)
        let subDirs = (try? fm.contentsOfDirectory(at: playlistsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for dir in subDirs {
            let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            guard isDir else { continue }
            let name = dir.lastPathComponent
            if resultsByNameLower[name.lowercased()] != nil { continue }
            let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .filter { LocalAudioProber.isSupportedAudioFile($0) }
            guard !files.isEmpty else { continue }
            resultsByNameLower[name.lowercased()] = RestorablePlaylistSummary(
                id: name,
                name: name,
                folderName: name,
                trackCount: files.count,
                linkedSpotifyPlaylistID: nil
            )
        }

        // 3. `Podcasts` and `Unsorted Songs` buckets if non-empty
        for special in ["Podcasts", "Unsorted Songs"] {
            let dir = root.appendingPathComponent(special, isDirectory: true)
            let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .filter { LocalAudioProber.isSupportedAudioFile($0) }
            if !files.isEmpty && resultsByNameLower[special.lowercased()] == nil {
                resultsByNameLower[special.lowercased()] = RestorablePlaylistSummary(
                    id: special,
                    name: special,
                    folderName: special,
                    trackCount: files.count,
                    linkedSpotifyPlaylistID: nil
                )
            }
        }

        return resultsByNameLower.values.sorted {
            if $0.name == "Unsorted Songs" { return false }
            if $1.name == "Unsorted Songs" { return true }
            if $0.name == "Podcasts" { return false }
            if $1.name == "Podcasts" { return true }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: - Storing Spotify Downloads into `Playlists/<Name>/` or `Unsorted Songs/`

    @discardableResult
    func storeDownloadedTrack(
        sourceFileURL: URL,
        track: SpotifyTrack,
        targetPlaylists: [(spotifyPlaylistID: String?, name: String)],
        targetAlbums: [(spotifyAlbumID: String, artist: String, name: String)] = []
    ) throws -> URL {
        let fm = FileManager.default
        let cleanFilename = Self.humanMP3FileName(artist: track.artist, title: track.title)

        lock.lock()
        defer { lock.unlock() }

        var primarySavedURL: URL?
        var writtenRelPaths: [String] = []

        if targetPlaylists.isEmpty && targetAlbums.isEmpty {
            let unsortedDir = rootDirectory.appendingPathComponent("Unsorted Songs", isDirectory: true)
            try fm.createDirectory(at: unsortedDir, withIntermediateDirectories: true)
            let destURL = uniqueDestinationLocked(
                in: unsortedDir,
                relativeFolder: "Unsorted Songs",
                preferredFileName: cleanFilename,
                forSpotifyTrackID: track.id
            )
            if fm.fileExists(atPath: destURL.path) {
                try? fm.removeItem(at: destURL)
            }
            try fm.copyItem(at: sourceFileURL, to: destURL)
            primarySavedURL = destURL
            writtenRelPaths.append("Unsorted Songs/\(destURL.lastPathComponent)")
        } else {
            for dest in targetPlaylists {
                let subFolder = resolvedPlaylistSubfolderNameLocked(spotifyPlaylistID: dest.spotifyPlaylistID, preferredName: dest.name)
                let relFolder = "Playlists/\(subFolder)"
                let folderURL = rootDirectory.appendingPathComponent(relFolder, isDirectory: true)
                try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)

                let destURL = uniqueDestinationLocked(
                    in: folderURL,
                    relativeFolder: relFolder,
                    preferredFileName: cleanFilename,
                    forSpotifyTrackID: track.id
                )
                if fm.fileExists(atPath: destURL.path) {
                    try? fm.removeItem(at: destURL)
                }

                if let existingPrimary = primarySavedURL, existingPrimary.path != destURL.path {
                    if (try? fm.linkItem(at: existingPrimary, to: destURL)) == nil {
                        try fm.copyItem(at: existingPrimary, to: destURL)
                    }
                } else {
                    try fm.copyItem(at: sourceFileURL, to: destURL)
                    primarySavedURL = destURL
                }
                writtenRelPaths.append("\(relFolder)/\(destURL.lastPathComponent)")
            }

            for albumDest in targetAlbums {
                let subFolder = Self.albumFolderName(artist: albumDest.artist, album: albumDest.name)
                let relFolder = "Albums/\(subFolder)"
                let folderURL = rootDirectory.appendingPathComponent(relFolder, isDirectory: true)
                try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)

                let destURL = uniqueDestinationLocked(
                    in: folderURL,
                    relativeFolder: relFolder,
                    preferredFileName: cleanFilename,
                    forSpotifyTrackID: track.id
                )
                if fm.fileExists(atPath: destURL.path) {
                    try? fm.removeItem(at: destURL)
                }

                if let existingPrimary = primarySavedURL, existingPrimary.path != destURL.path {
                    if (try? fm.linkItem(at: existingPrimary, to: destURL)) == nil {
                        try fm.copyItem(at: existingPrimary, to: destURL)
                    }
                } else {
                    try fm.copyItem(at: sourceFileURL, to: destURL)
                    primarySavedURL = destURL
                }
                writtenRelPaths.append("\(relFolder)/\(destURL.lastPathComponent)")
            }
        }

        if let firstRel = writtenRelPaths.first {
            relPathBySpotifyTrackID[track.id] = firstRel
            if let key = SyncMetadataIndex.normalizedArtistTitleKey(artist: track.artist, title: track.title) {
                relPathByNormalizedArtistTitle[key] = firstRel
            }
            upsertTrackRecordLocked(
                MacBackupManifest.TrackRecord(
                    relativePath: firstRel,
                    title: track.title,
                    artist: track.artist,
                    album: track.album,
                    albumArtist: track.albumArtist,
                    genre: nil,
                    trackNumber: UInt32(max(0, track.trackNumber)),
                    trackCount: UInt32(max(0, track.trackCount ?? 0)),
                    discNumber: UInt32(max(0, track.discNumber)),
                    year: UInt32(max(0, track.releaseYear ?? 0)),
                    durationMS: UInt32(max(0, track.durationMS)),
                    isPodcast: false,
                    spotifyTrackID: track.id,
                    artworkURL: track.albumArtURL?.absoluteString
                )
            )
            saveManifestLocked()
        }

        return primarySavedURL ?? sourceFileURL
    }

    /// Ensures every track in a downloaded/synced playlist is linked inside `Playlists/<Playlist Name>/` and recorded in `.ipodsync/library.json`.
    func recordDownloadedPlaylist(
        spotifyPlaylistID: String?,
        name: String,
        tracks: [(spotifyTrackID: String, title: String, artist: String)]
    ) {
        let fm = FileManager.default
        lock.lock()
        defer { lock.unlock() }

        var subFolder = resolvedPlaylistSubfolderNameLocked(spotifyPlaylistID: spotifyPlaylistID, preferredName: name)

        // If a Spotify-linked playlist was renamed upstream, rename `Playlists/<Old>` -> `Playlists/<New>` cleanly!
        let desiredSubFolder = Self.safeFolderName(name)
        if let spID = spotifyPlaylistID,
           let plIdx = manifest.playlists.firstIndex(where: { $0.linkedSpotifyPlaylistID == spID }),
           subFolder != desiredSubFolder {
            let oldDir = rootDirectory.appendingPathComponent("Playlists/\(subFolder)", isDirectory: true)
            let newDir = rootDirectory.appendingPathComponent("Playlists/\(desiredSubFolder)", isDirectory: true)
            if fm.fileExists(atPath: oldDir.path) && !fm.fileExists(atPath: newDir.path) {
                if (try? fm.moveItem(at: oldDir, to: newDir)) != nil {
                    let oldPrefix = "Playlists/\(subFolder)/"
                    let newPrefix = "Playlists/\(desiredSubFolder)/"
                    for i in manifest.tracks.indices where manifest.tracks[i].relativePath.hasPrefix(oldPrefix) {
                        let updated = newPrefix + String(manifest.tracks[i].relativePath.dropFirst(oldPrefix.count))
                        manifest.tracks[i].relativePath = updated
                        if let tid = manifest.tracks[i].spotifyTrackID {
                            relPathBySpotifyTrackID[tid] = updated
                        }
                    }
                    manifest.playlists[plIdx].name = name
                    manifest.playlists[plIdx].orderedRelativePaths = manifest.playlists[plIdx].orderedRelativePaths.map { rel in
                        rel.hasPrefix(oldPrefix) ? newPrefix + String(rel.dropFirst(oldPrefix.count)) : rel
                    }
                    subFolder = desiredSubFolder
                }
            }
        }

        let relFolder = "Playlists/\(subFolder)"
        let folderURL = rootDirectory.appendingPathComponent(relFolder, isDirectory: true)
        try? fm.createDirectory(at: folderURL, withIntermediateDirectories: true)

        var orderedSpIDs: [String] = []
        var orderedRels: [String] = []
        orderedSpIDs.reserveCapacity(tracks.count)
        orderedRels.reserveCapacity(tracks.count)

        for item in tracks {
            orderedSpIDs.append(item.spotifyTrackID)
            let existingSource: URL? = {
                if let rel = relPathBySpotifyTrackID[item.spotifyTrackID] {
                    let u = rootDirectory.appendingPathComponent(rel)
                    if fm.fileExists(atPath: u.path) { return u }
                }
                if let artTitleKey = SyncMetadataIndex.normalizedArtistTitleKey(artist: item.artist, title: item.title),
                   let rel = relPathByNormalizedArtistTitle[artTitleKey] {
                    let u = rootDirectory.appendingPathComponent(rel)
                    if fm.fileExists(atPath: u.path) { return u }
                }
                return nil
            }()

            guard let sourceURL = existingSource else { continue }

            let ext = sourceURL.pathExtension.isEmpty ? "mp3" : sourceURL.pathExtension
            let preferredFile = Self.humanAudioFileName(artist: item.artist, title: item.title, ext: ext)
            let targetURL = uniqueDestinationLocked(
                in: folderURL,
                relativeFolder: relFolder,
                preferredFileName: preferredFile,
                forSpotifyTrackID: item.spotifyTrackID
            )
            if !fm.fileExists(atPath: targetURL.path) {
                if (try? fm.linkItem(at: sourceURL, to: targetURL)) == nil {
                    try? fm.copyItem(at: sourceURL, to: targetURL)
                }
            }

            let relPath = "\(relFolder)/\(targetURL.lastPathComponent)"
            orderedRels.append(relPath)
            if relPathBySpotifyTrackID[item.spotifyTrackID] == nil {
                relPathBySpotifyTrackID[item.spotifyTrackID] = relPath
            }
            if let artTitleKey = SyncMetadataIndex.normalizedArtistTitleKey(artist: item.artist, title: item.title) {
                relPathByNormalizedArtistTitle[artTitleKey] = relPath
            }
            upsertTrackRecordIfMissingLocked(
                relativePath: relPath,
                spotifyTrackID: item.spotifyTrackID,
                title: item.title,
                artist: item.artist
            )
        }

        let record = MacBackupManifest.PlaylistRecord(
            name: name,
            linkedSpotifyPlaylistID: spotifyPlaylistID,
            orderedRelativePaths: orderedRels,
            orderedSpotifyTrackIDs: orderedSpIDs
        )
        if let idx = manifest.playlists.firstIndex(where: {
            if let spA = $0.linkedSpotifyPlaylistID, let spB = spotifyPlaylistID, !spA.isEmpty {
                return spA == spB
            }
            return $0.name.caseInsensitiveCompare(name) == .orderedSame
        }) {
            var merged = record
            if merged.orderedRelativePaths.isEmpty {
                merged.orderedRelativePaths = manifest.playlists[idx].orderedRelativePaths
            }
            manifest.playlists[idx] = merged
        } else {
            manifest.playlists.append(record)
        }

        manifest.exportedAt = Date()
        saveManifestLocked()
    }

    static func albumFolderName(artist: String, album: String) -> String {
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = a.isEmpty ? b : "\(a) - \(b)"
        return Self.safeFolderName(combined)
    }

    /// Ensures every track in a downloaded/synced album is linked inside `Albums/<Artist - Album>/` and recorded in `.ipodsync/library.json`.
    func recordDownloadedAlbum(
        spotifyAlbumID: String,
        name: String,
        artist: String,
        releaseYear: Int?,
        artworkURL: URL?,
        tracks: [(spotifyTrackID: String, title: String, artist: String)]
    ) {
        let fm = FileManager.default
        lock.lock()
        defer { lock.unlock() }

        let subFolder = Self.albumFolderName(artist: artist, album: name)
        let relFolder = "Albums/\(subFolder)"
        let folderURL = rootDirectory.appendingPathComponent(relFolder, isDirectory: true)
        try? fm.createDirectory(at: folderURL, withIntermediateDirectories: true)

        var orderedSpIDs: [String] = []
        var orderedRels: [String] = []
        orderedSpIDs.reserveCapacity(tracks.count)
        orderedRels.reserveCapacity(tracks.count)

        for item in tracks {
            orderedSpIDs.append(item.spotifyTrackID)
            let existingSource: URL? = {
                if let rel = relPathBySpotifyTrackID[item.spotifyTrackID] {
                    let u = rootDirectory.appendingPathComponent(rel)
                    if fm.fileExists(atPath: u.path) { return u }
                }
                if let artTitleKey = SyncMetadataIndex.normalizedArtistTitleKey(artist: item.artist, title: item.title),
                   let rel = relPathByNormalizedArtistTitle[artTitleKey] {
                    let u = rootDirectory.appendingPathComponent(rel)
                    if fm.fileExists(atPath: u.path) { return u }
                }
                return nil
            }()

            guard let sourceURL = existingSource else { continue }

            let ext = sourceURL.pathExtension.isEmpty ? "mp3" : sourceURL.pathExtension
            let preferredFile = Self.humanAudioFileName(artist: item.artist, title: item.title, ext: ext)
            let targetURL = uniqueDestinationLocked(
                in: folderURL,
                relativeFolder: relFolder,
                preferredFileName: preferredFile,
                forSpotifyTrackID: item.spotifyTrackID
            )
            if !fm.fileExists(atPath: targetURL.path) {
                if (try? fm.linkItem(at: sourceURL, to: targetURL)) == nil {
                    try? fm.copyItem(at: sourceURL, to: targetURL)
                }
            }

            let relPath = "\(relFolder)/\(targetURL.lastPathComponent)"
            orderedRels.append(relPath)
            if relPathBySpotifyTrackID[item.spotifyTrackID] == nil {
                relPathBySpotifyTrackID[item.spotifyTrackID] = relPath
            }
            if let artTitleKey = SyncMetadataIndex.normalizedArtistTitleKey(artist: item.artist, title: item.title) {
                relPathByNormalizedArtistTitle[artTitleKey] = relPath
            }
            upsertTrackRecordIfMissingLocked(
                relativePath: relPath,
                spotifyTrackID: item.spotifyTrackID,
                title: item.title,
                artist: item.artist
            )
        }

        let record = MacBackupManifest.AlbumRecord(
            name: name,
            artist: artist,
            spotifyAlbumID: spotifyAlbumID,
            releaseYear: releaseYear,
            artworkURL: artworkURL?.absoluteString,
            orderedRelativePaths: orderedRels,
            orderedSpotifyTrackIDs: orderedSpIDs
        )
        var currentAlbums = manifest.albums ?? []
        if let idx = currentAlbums.firstIndex(where: { $0.spotifyAlbumID == spotifyAlbumID }) {
            var merged = record
            if merged.orderedRelativePaths.isEmpty {
                merged.orderedRelativePaths = currentAlbums[idx].orderedRelativePaths
            }
            currentAlbums[idx] = merged
        } else {
            currentAlbums.append(record)
        }
        manifest.albums = currentAlbums
        manifest.exportedAt = Date()
        saveManifestLocked()
    }

    // MARK: - In-Memory Lookup & Legacy Migrations

    private func rebuildInMemoryLookups() {
        let fm = FileManager.default
        lock.lock()
        defer { lock.unlock() }

        var bySpID: [String: String] = [:]
        var byArtistTitle: [String: String] = [:]

        // 1. Index every track in `.ipodsync/library.json`
        for tr in manifest.tracks {
            let full = rootDirectory.appendingPathComponent(tr.relativePath)
            guard fm.fileExists(atPath: full.path) else { continue }
            if let spID = tr.spotifyTrackID, !spID.isEmpty, bySpID[spID] == nil {
                bySpID[spID] = tr.relativePath
            }
            if let key = SyncMetadataIndex.normalizedArtistTitleKey(artist: tr.artist, title: tr.title),
               byArtistTitle[key] == nil {
                byArtistTitle[key] = tr.relativePath
            }
        }

        // 2. Scan `Playlists/`, `Albums/`, `Podcasts/`, and `Unsorted Songs/` for any manually dropped files (or recover ID3 `spotify:track:<id>` comments if `library.json` was ever missing!)
        let basePrefix = rootDirectory.standardizedFileURL.path + "/"
        for bucket in ["Playlists", "Albums", "Podcasts", "Unsorted Songs"] {
            let bucketDir = rootDirectory.appendingPathComponent(bucket, isDirectory: true)
            guard let enumerator = fm.enumerator(
                at: bucketDir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let fileURL as URL in enumerator where LocalAudioProber.isSupportedAudioFile(fileURL) {
                let std = fileURL.standardizedFileURL.path
                guard std.hasPrefix(basePrefix) else { continue }
                let rel = String(std.dropFirst(basePrefix.count))

                let stem = fileURL.deletingPathExtension().lastPathComponent
                let parts = stem.components(separatedBy: " - ")
                if parts.count >= 2 {
                    let artist = parts[0]
                    let title = parts.dropFirst().joined(separator: " - ")
                    if let key = SyncMetadataIndex.normalizedArtistTitleKey(artist: artist, title: title),
                       byArtistTitle[key] == nil {
                        byArtistTitle[key] = rel
                    }
                }
            }
        }

        self.relPathBySpotifyTrackID = bySpID
        self.relPathByNormalizedArtistTitle = byArtistTitle
    }

    /// Automatically migrates any older flat top-level playlist folders or dual JSON files into `Playlists/` + `.ipodsync/library.json`.
    private func migrateLegacyTopLevelLayoutIfNeeded() {
        let fm = FileManager.default
        lock.lock()
        defer { lock.unlock() }

        let reserved: Set<String> = [".ipodsync", "Playlists", "Albums", "Podcasts", "Unsorted Songs"]
        let topEntries = (try? fm.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        var movedAnyFolder = false

        for entry in topEntries {
            let name = entry.lastPathComponent
            if reserved.contains(name) { continue }
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            guard isDir else { continue }

            if name == "_Original_iTunesDB" {
                let dst = rootDirectory
                    .appendingPathComponent(MacBackupManifest.hiddenDirectoryName, isDirectory: true)
                    .appendingPathComponent("Original_iTunesDB", isDirectory: true)
                if !fm.fileExists(atPath: dst.path) {
                    try? fm.moveItem(at: entry, to: dst)
                }
                continue
            }

            let dst = rootDirectory
                .appendingPathComponent("Playlists", isDirectory: true)
                .appendingPathComponent(name, isDirectory: true)
            if !fm.fileExists(atPath: dst.path) {
                if (try? fm.moveItem(at: entry, to: dst)) != nil {
                    movedAnyFolder = true
                }
            }
        }

        // Clean up any legacy `ipodsync-mac-library.json`
        let oldSecondJSON = rootDirectory.appendingPathComponent("ipodsync-mac-library.json")
        if fm.fileExists(atPath: oldSecondJSON.path) {
            try? fm.removeItem(at: oldSecondJSON)
            movedAnyFolder = true
        }

        if movedAnyFolder {
            func rewriteRel(_ rel: String) -> String {
                let first = rel.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
                if reserved.contains(first) { return rel }
                return "Playlists/\(rel)"
            }
            for i in manifest.tracks.indices {
                manifest.tracks[i].relativePath = rewriteRel(manifest.tracks[i].relativePath)
            }
            for i in manifest.playlists.indices {
                manifest.playlists[i].orderedRelativePaths = manifest.playlists[i].orderedRelativePaths.map(rewriteRel)
            }
            saveManifestLocked()
        }
    }

    private func migrateLegacyFlatCacheIfNeeded() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyFlatCacheDir.path) else { return }
        let legacyFiles = ((try? fm.contentsOfDirectory(at: legacyFlatCacheDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension.lowercased() == "mp3" }
        guard !legacyFiles.isEmpty else {
            try? fm.removeItem(at: legacyFlatCacheDir)
            return
        }

        lock.lock()
        defer { lock.unlock() }

        let unsortedDir = rootDirectory.appendingPathComponent("Unsorted Songs", isDirectory: true)
        try? fm.createDirectory(at: unsortedDir, withIntermediateDirectories: true)

        for file in legacyFiles {
            let spID = file.deletingPathExtension().lastPathComponent
            let probed = (try? LocalAudioProber.probe(url: file))
            let title = (probed?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = (probed?.artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let preferred = Self.humanMP3FileName(
                artist: artist.isEmpty ? "Unknown Artist" : artist,
                title: title.isEmpty ? spID : title
            )
            let dst = unsortedDir.appendingPathComponent(preferred)
            if !fm.fileExists(atPath: dst.path) {
                try? fm.copyItem(at: file, to: dst)
            }
            let rel = "Unsorted Songs/\(dst.lastPathComponent)"
            upsertTrackRecordIfMissingLocked(
                relativePath: rel,
                spotifyTrackID: spID,
                title: title.isEmpty ? spID : title,
                artist: artist.isEmpty ? "Unknown Artist" : artist
            )
        }
        saveManifestLocked()
        try? fm.removeItem(at: legacyFlatCacheDir)
    }

    // MARK: - Internal Helpers

    private func upsertTrackRecordLocked(_ record: MacBackupManifest.TrackRecord) {
        if let idx = manifest.tracks.firstIndex(where: {
            $0.relativePath == record.relativePath
                || (record.spotifyTrackID != nil && $0.spotifyTrackID == record.spotifyTrackID)
        }) {
            var merged = record
            if merged.artworkURL == nil { merged.artworkURL = manifest.tracks[idx].artworkURL }
            manifest.tracks[idx] = merged
        } else {
            manifest.tracks.append(record)
        }
    }

    private func upsertTrackRecordIfMissingLocked(
        relativePath: String,
        spotifyTrackID: String,
        title: String,
        artist: String
    ) {
        if let idx = manifest.tracks.firstIndex(where: {
            $0.relativePath == relativePath || $0.spotifyTrackID == spotifyTrackID
        }) {
            if manifest.tracks[idx].spotifyTrackID == nil {
                manifest.tracks[idx].spotifyTrackID = spotifyTrackID
            }
            return
        }
        manifest.tracks.append(
            MacBackupManifest.TrackRecord(
                relativePath: relativePath,
                title: title,
                artist: artist,
                album: nil,
                albumArtist: nil,
                genre: nil,
                trackNumber: 0,
                trackCount: 0,
                discNumber: 1,
                year: 0,
                durationMS: 0,
                isPodcast: false,
                spotifyTrackID: spotifyTrackID,
                artworkURL: nil
            )
        )
    }

    private func resolvedPlaylistSubfolderNameLocked(spotifyPlaylistID: String?, preferredName: String) -> String {
        if let spID = spotifyPlaylistID,
           let existing = manifest.playlists.first(where: { $0.linkedSpotifyPlaylistID == spID }),
           let sampleRel = existing.orderedRelativePaths.first {
            let comps = sampleRel.split(separator: "/")
            if comps.count >= 3 && comps[0] == "Playlists" {
                return String(comps[1])
            }
        }
        return Self.safeFolderName(preferredName)
    }

    private func uniqueDestinationLocked(
        in folderURL: URL,
        relativeFolder: String,
        preferredFileName: String,
        forSpotifyTrackID spotifyTrackID: String
    ) -> URL {
        let fm = FileManager.default
        let candidate = folderURL.appendingPathComponent(preferredFileName)
        let candidateRel = "\(relativeFolder)/\(preferredFileName)"

        if !fm.fileExists(atPath: candidate.path) || relPathBySpotifyTrackID[spotifyTrackID] == candidateRel {
            return candidate
        }

        let ownedByDifferentTrack = manifest.tracks.contains {
            $0.relativePath == candidateRel && $0.spotifyTrackID != nil && $0.spotifyTrackID != spotifyTrackID
        }
        if !ownedByDifferentTrack {
            return candidate
        }

        let stem = (preferredFileName as NSString).deletingPathExtension
        let ext = (preferredFileName as NSString).pathExtension
        var n = 2
        while true {
            let numbered = "\(stem) (\(n)).\(ext)"
            let url = folderURL.appendingPathComponent(numbered)
            let rel = "\(relativeFolder)/\(numbered)"
            let clash = manifest.tracks.contains {
                $0.relativePath == rel && $0.spotifyTrackID != nil && $0.spotifyTrackID != spotifyTrackID
            }
            if !fm.fileExists(atPath: url.path) || !clash {
                return url
            }
            n += 1
        }
    }

    static func safeFolderName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "Untitled Playlist"
        }
        return String(cleaned.prefix(90))
    }

    private static func humanMP3FileName(artist: String, title: String) -> String {
        humanAudioFileName(artist: artist, title: title, ext: "mp3")
    }

    private static func humanAudioFileName(artist: String, title: String, ext: String) -> String {
        let cleanArtist = safeFolderName(artist.isEmpty ? "Unknown Artist" : artist)
        let cleanTitle = safeFolderName(title.isEmpty ? "Untitled" : title)
        let combined = "\(cleanArtist) - \(cleanTitle)"
        return "\(String(combined.prefix(140))).\(ext)"
    }

    private func saveManifestLocked() {
        try? manifest.save(to: rootDirectory)
    }
}
