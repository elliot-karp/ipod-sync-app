//
//  IPodLibraryStore.swift
//  IPodCore
//
//  High-level direct-on-device transactional store for iPod 4th Gen and Click-Wheel iPods.
//  Supports 0-song fresh bootstrap, deduplicated track imports across F00..F19, Podcast bookmarking,
//  1:1 linked Spotify playlist mirroring, custom playlist CRUD, atomic DB backups, and safe eject.
//

import Foundation

public struct IPodLibrarySnapshot: Sendable, Equatable {
    public var tracks: [IPodTrack] {
        didSet { rebuildLookupTables() }
    }
    public var playlists: [IPodPlaylist]
    public var meta: SyncMetadataIndex

    public private(set) var trackByDBID: [UInt64: IPodTrack] = [:]
    public private(set) var dbidByNormalizedArtistTitle: [String: UInt64] = [:]

    public init(
        tracks: [IPodTrack] = [],
        playlists: [IPodPlaylist] = [],
        meta: SyncMetadataIndex = SyncMetadataIndex()
    ) {
        self.tracks = tracks
        self.playlists = playlists
        self.meta = meta
        rebuildLookupTables()
    }

    private mutating func rebuildLookupTables() {
        var byID: [UInt64: IPodTrack] = [:]
        byID.reserveCapacity(tracks.count)
        var byKey: [String: UInt64] = [:]
        byKey.reserveCapacity(tracks.count)
        for track in tracks {
            byID[track.dbid] = track
            if let key = SyncMetadataIndex.normalizedArtistTitleKey(artist: track.artist, title: track.title),
               byKey[key] == nil {
                byKey[key] = track.dbid
            }
        }
        self.trackByDBID = byID
        self.dbidByNormalizedArtistTitle = byKey
    }

    public static func == (lhs: IPodLibrarySnapshot, rhs: IPodLibrarySnapshot) -> Bool {
        lhs.tracks == rhs.tracks && lhs.playlists == rhs.playlists && lhs.meta == rhs.meta
    }

    /// User-created or Spotify-linked playlists (excludes the internal Master playlist and Podcasts system playlist).
    public var userPlaylists: [IPodPlaylist] {
        playlists.filter { !$0.isMaster && !$0.isPodcasts }
    }

    public var musicTracks: [IPodTrack] {
        tracks.filter { !$0.isPodcast }
    }

    public var podcastTracks: [IPodTrack] {
        tracks.filter { $0.isPodcast }
    }
}

public struct TrackImportItem: Sendable, Equatable {
    public var sourceFileURL: URL
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var genre: String?
    public var trackNumber: UInt32?
    public var trackCount: UInt32?
    public var discNumber: UInt32?
    public var year: UInt32?
    public var durationMS: UInt32?
    public var isPodcast: Bool
    public var spotifyTrackID: String?
    public var artworkURL: URL?

    public init(
        sourceFileURL: URL,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        albumArtist: String? = nil,
        genre: String? = nil,
        trackNumber: UInt32? = nil,
        trackCount: UInt32? = nil,
        discNumber: UInt32? = nil,
        year: UInt32? = nil,
        durationMS: UInt32? = nil,
        isPodcast: Bool = false,
        spotifyTrackID: String? = nil,
        artworkURL: URL? = nil
    ) {
        self.sourceFileURL = sourceFileURL
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.genre = genre
        self.trackNumber = trackNumber
        self.trackCount = trackCount
        self.discNumber = discNumber
        self.year = year
        self.durationMS = durationMS
        self.isPodcast = isPodcast
        self.spotifyTrackID = spotifyTrackID
        self.artworkURL = artworkURL
    }
}

public struct ImportBatchResult: Sendable, Equatable {
    public var addedTracks: [IPodTrack]
    public var existingTracks: [IPodTrack]
    public var allResolvedDBIDs: [UInt64]
    public var snapshot: IPodLibrarySnapshot

    public init(
        addedTracks: [IPodTrack],
        existingTracks: [IPodTrack],
        allResolvedDBIDs: [UInt64],
        snapshot: IPodLibrarySnapshot
    ) {
        self.addedTracks = addedTracks
        self.existingTracks = existingTracks
        self.allResolvedDBIDs = allResolvedDBIDs
        self.snapshot = snapshot
    }
}

public final class IPodLibraryStore: @unchecked Sendable {
    public let device: IPodDevice
    public let backupRootURL: URL

    private let lock = NSLock()
    private var folderCursor: Int = 0

    public init(device: IPodDevice, backupRootURL: URL? = nil) {
        self.device = device
        if let backupRootURL {
            self.backupRootURL = backupRootURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.backupRootURL = appSupport
                .appendingPathComponent("iPod Sync", isDirectory: true)
                .appendingPathComponent("Backups", isDirectory: true)
        }
    }

    /// Directory holding timestamped backups for this specific iPod serial / ID.
    public var deviceBackupDirectoryURL: URL {
        let rawKey = device.serialNumber ?? device.firewireGUID ?? device.volumeName
        let safeKey = rawKey.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return backupRootURL.appendingPathComponent(safeKey.isEmpty ? "unknown-ipod" : safeKey, isDirectory: true)
    }

    // MARK: - Load

    /// Loads the current iPod library snapshot.
    /// If `iTunesDB` does not exist yet (e.g. a brand-new 0-song freshly restored 4th Gen iPod),
    /// returns an empty `IPodLibrarySnapshot(tracks: [], playlists: [], meta: ...)` without throwing!
    public func load() throws -> IPodLibrarySnapshot {
        lock.lock()
        defer { lock.unlock() }

        let (db, meta, existed) = try loadInternal()
        if !existed {
            return IPodLibrarySnapshot(tracks: [], playlists: [], meta: meta)
        }
        return IPodLibrarySnapshot(tracks: db.tracks, playlists: db.playlists, meta: meta)
    }

    // MARK: - Import Tracks

    /// Imports audio or podcast files onto the iPod:
    /// - Deduplicates by `spotifyTrackID` and normalized `(artist, title)`, returning existing `dbid`s in `allResolvedDBIDs`
    ///   in input order and recording `spotifyTrackID -> dbid` in `meta.spotifyTrackToDBID`.
    /// - Transcodes non-iPod formats (`.flac`, `.ogg`, etc.) to temporary `192k AAC` `.m4a` files automatically.
    /// - Distributes copied files evenly across `iPod_Control/Music/F00..F19` (or existing `F00..Fnn`) with uppercase
    ///   4-character alphanumeric names (`K9P2.m4a`, `M4T1.mp3`) and colon-separated `ipodPath`.
    /// - Sets 4th Gen Podcast flags when `item.isPodcast == true`.
    /// - Backs up existing `iTunesDB` + `ipodsync-meta.json` before atomic write, and cleans up newly copied files on error.
    public func importTracks(
        _ items: [TrackImportItem],
        onProgress: ((Int, Int, String) -> Void)? = nil
    ) throws -> ImportBatchResult {
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        var (db, meta, dbExisted) = try loadInternal()
        if items.isEmpty {
            let snap = dbExisted
                ? IPodLibrarySnapshot(tracks: db.tracks, playlists: db.playlists, meta: meta)
                : IPodLibrarySnapshot(tracks: [], playlists: [], meta: meta)
            return ImportBatchResult(addedTracks: [], existingTracks: [], allResolvedDBIDs: [], snapshot: snap)
        }

        let folderNames = try ensureMusicFolders()
        var newlyCopiedDeviceFiles: [URL] = []
        var tempTranscodedFiles: [URL] = []
        defer {
            for tmp in tempTranscodedFiles {
                try? fm.removeItem(at: tmp)
            }
        }

        var addedTracks: [IPodTrack] = []
        var existingTracks: [IPodTrack] = []
        var allResolvedDBIDs: [UInt64] = []
        var metaMutated = false

        var trackByDBID: [UInt64: IPodTrack] = Dictionary(db.tracks.map { ($0.dbid, $0) }, uniquingKeysWith: { a, _ in a })
        var existingKeyToDBID: [String: UInt64] = [:]
        for t in db.tracks {
            if let key = SyncMetadataIndex.normalizedArtistTitleKey(artist: t.artist, title: t.title),
               existingKeyToDBID[key] == nil {
                existingKeyToDBID[key] = t.dbid
            }
        }

        do {
            for (index, item) in items.enumerated() {
                let fallbackTitle = item.sourceFileURL.deletingPathExtension().lastPathComponent
                let displayLabel = item.title ?? fallbackTitle
                onProgress?(index, items.count, displayLabel)

                // Fast check 1: Spotify Track ID already mapped to an on-device track whose audio file still exists
                if let spID = item.spotifyTrackID, !spID.isEmpty,
                   let mappedDBID = meta.spotifyTrackToDBID[spID],
                   let existingTrack = trackByDBID[mappedDBID],
                   trackFileExists(existingTrack) {
                    if let artStr = item.artworkURL?.absoluteString, !artStr.isEmpty,
                       meta.artworkURLByDBID[String(mappedDBID)] != artStr {
                        meta.artworkURLByDBID[String(mappedDBID)] = artStr
                        metaMutated = true
                    }
                    existingTracks.append(existingTrack)
                    allResolvedDBIDs.append(mappedDBID)
                    continue
                }

                // Probe local file metadata if needed for deduplication or track creation
                guard fm.fileExists(atPath: item.sourceFileURL.path) else {
                    throw IPodDBError.io("Source audio file not found: \(item.sourceFileURL.path)")
                }
                let probed = try LocalAudioProber.probe(url: item.sourceFileURL)

                let resolvedTitle = nonEmpty(item.title) ?? nonEmpty(probed.title) ?? fallbackTitle
                let resolvedArtist = nonEmpty(item.artist) ?? nonEmpty(probed.artist)

                // Check 2: Normalized case-insensitive (artist, title) deduplication
                if let normKey = SyncMetadataIndex.normalizedArtistTitleKey(artist: resolvedArtist, title: resolvedTitle),
                   let matchedDBID = existingKeyToDBID[normKey],
                   let existingTrack = trackByDBID[matchedDBID],
                   trackFileExists(existingTrack) {
                    if let spID = item.spotifyTrackID, !spID.isEmpty, meta.spotifyTrackToDBID[spID] != matchedDBID {
                        meta.spotifyTrackToDBID[spID] = matchedDBID
                        metaMutated = true
                    }
                    if let artStr = item.artworkURL?.absoluteString, !artStr.isEmpty,
                       meta.artworkURLByDBID[String(matchedDBID)] != artStr {
                        meta.artworkURLByDBID[String(matchedDBID)] = artStr
                        metaMutated = true
                    }
                    existingTracks.append(existingTrack)
                    allResolvedDBIDs.append(matchedDBID)
                    continue
                }

                // New track! Transcode if non-native format (e.g. .flac / .ogg)
                let fileToCopy: URL
                let deviceExt: String
                let finalProbe: ProbedAudioInfo
                if LocalAudioProber.needsTranscoding(item.sourceFileURL) {
                    let transcoded = try LocalAudioProber.transcodeToIPodM4A(sourceURL: item.sourceFileURL)
                    tempTranscodedFiles.append(transcoded)
                    fileToCopy = transcoded
                    deviceExt = "m4a"
                    var reprobed = (try? LocalAudioProber.probe(url: transcoded)) ?? probed
                    if reprobed.durationMS == 0 { reprobed.durationMS = probed.durationMS }
                    finalProbe = reprobed
                } else {
                    fileToCopy = item.sourceFileURL
                    let rawExt = item.sourceFileURL.pathExtension.lowercased()
                    deviceExt = rawExt.isEmpty ? "m4a" : rawExt
                    finalProbe = probed
                }

                let (ipodPath, destURL) = try allocateDestination(folderNames: folderNames, ext: deviceExt)
                try fm.copyItem(at: fileToCopy, to: destURL)
                newlyCopiedDeviceFiles.append(destURL)

                let copiedSize = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                var newDBID = IPodTrack.randomDBID()
                while trackByDBID[newDBID] != nil {
                    newDBID = IPodTrack.randomDBID()
                }

                var track = IPodTrack(dbid: newDBID)
                let typeInfo = IPodFileType.info(
                    forExtension: deviceExt,
                    isLossless: finalProbe.isLossless && !LocalAudioProber.needsTranscoding(item.sourceFileURL)
                )

                track.title = resolvedTitle
                track.artist = resolvedArtist
                track.album = nonEmpty(item.album) ?? nonEmpty(probed.album)
                track.albumArtist = nonEmpty(item.albumArtist) ?? nonEmpty(probed.albumArtist)
                let resolvedGenre = nonEmpty(item.genre) ?? nonEmpty(probed.genre)
                track.genre = resolvedGenre
                track.ipodPath = ipodPath
                track.filetypeDescription = typeInfo.description
                track.filetypeMarker = typeInfo.marker
                track.type1 = 0
                track.type2 = typeInfo.type2
                track.unk144 = typeInfo.unk144
                track.unk126 = typeInfo.unk126
                track.fileSize = UInt32(clamping: max(copiedSize, 0))
                track.durationMs = item.durationMS ?? finalProbe.durationMS
                track.trackNumber = item.trackNumber ?? probed.trackNumber
                track.trackCount = item.trackCount ?? probed.trackCount
                track.discNumber = item.discNumber ?? probed.discNumber
                track.discCount = probed.discCount
                track.year = item.year ?? probed.year
                track.bitrate = finalProbe.bitrate > 0
                    ? finalProbe.bitrate
                    : (track.durationMs > 0 ? UInt32(max(1, Int((Double(copiedSize) * 8.0 / Double(track.durationMs)).rounded()))) : 192)
                track.sampleRate = finalProbe.sampleRate > 0 ? finalProbe.sampleRate : 44100
                track.timeAdded = Date()
                track.timeModified = Date()
                track.hasArtwork = 0x02
                track.markUnplayed = 0x01
                track.mediaType = IPodMediaType.audio
                track.sortArtist = SortKey.articleAware(track.artist).flatMap { $0 == track.artist ? nil : $0 }

                if item.isPodcast {
                    track.mediaType = IPodMediaType.podcast
                    track.rememberPosition = true
                    track.shouldSkipWhenShuffling = true
                    track.podcastFlag1 = 1
                    track.podcastFlag2 = 1
                    if (track.genre ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        track.genre = "Podcast"
                    }
                    if (track.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        track.album = track.artist ?? "Podcasts"
                    }
                }

                db.tracks.append(track)
                trackByDBID[newDBID] = track
                if let normKey = SyncMetadataIndex.normalizedArtistTitleKey(artist: track.artist, title: track.title),
                   existingKeyToDBID[normKey] == nil {
                    existingKeyToDBID[normKey] = newDBID
                }
                if let spID = item.spotifyTrackID, !spID.isEmpty {
                    meta.spotifyTrackToDBID[spID] = newDBID
                    metaMutated = true
                }
                if let artStr = item.artworkURL?.absoluteString, !artStr.isEmpty {
                    meta.artworkURLByDBID[String(newDBID)] = artStr
                    metaMutated = true
                }

                addedTracks.append(track)
                allResolvedDBIDs.append(newDBID)
            }

            onProgress?(items.count, items.count, "Saving iPod database")

            if !addedTracks.isEmpty || !dbExisted {
                meta.lastSyncedAt = Date()
                let committedDB = try commitDatabaseAndMeta(db: db, meta: meta)
                let snap = IPodLibrarySnapshot(tracks: committedDB.tracks, playlists: committedDB.playlists, meta: meta)
                return ImportBatchResult(
                    addedTracks: addedTracks,
                    existingTracks: existingTracks,
                    allResolvedDBIDs: allResolvedDBIDs,
                    snapshot: snap
                )
            } else if metaMutated {
                meta.lastSyncedAt = Date()
                try backupExistingFiles()
                try writeMetaAtomically(meta)
                let snap = IPodLibrarySnapshot(tracks: db.tracks, playlists: db.playlists, meta: meta)
                return ImportBatchResult(
                    addedTracks: [],
                    existingTracks: existingTracks,
                    allResolvedDBIDs: allResolvedDBIDs,
                    snapshot: snap
                )
            } else {
                let snap = IPodLibrarySnapshot(tracks: db.tracks, playlists: db.playlists, meta: meta)
                return ImportBatchResult(
                    addedTracks: [],
                    existingTracks: existingTracks,
                    allResolvedDBIDs: allResolvedDBIDs,
                    snapshot: snap
                )
            }
        } catch {
            for copiedURL in newlyCopiedDeviceFiles {
                try? fm.removeItem(at: copiedURL)
            }
            throw error
        }
    }

    // MARK: - Playlists

    /// Mirrors a Spotify-linked playlist 1:1 onto the iPod:
    /// - Updates the existing iPod playlist if `meta.spotifyPlaylistToID[spotifyPlaylistID]` exists in `playlists`,
    ///   otherwise creates a new playlist and records its ID in `meta.spotifyPlaylistToID`.
    /// - Never touches unlinked custom playlists and never deletes audio files from `tracks`.
    @discardableResult
    public func syncSpotifyPlaylist(
        spotifyPlaylistID: String,
        name: String,
        orderedTrackDBIDs: [UInt64],
        overwriteExistingName: Bool = false
    ) throws -> IPodLibrarySnapshot {
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, _) = try loadInternal()
        let validTrackIDs = Set(db.tracks.map(\.dbid))
        let filteredMembers = orderedTrackDBIDs.filter { validTrackIDs.contains($0) }
        let cleanName = nonEmpty(name) ?? "Spotify Playlist"

        if let existingPlaylistID = meta.spotifyPlaylistToID[spotifyPlaylistID],
           let idx = db.playlists.firstIndex(where: { $0.id == existingPlaylistID && !$0.isMaster && !$0.isPodcasts }) {
            if overwriteExistingName || db.playlists[idx].name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                db.playlists[idx].name = cleanName
            }
            db.playlists[idx].memberDBIDs = filteredMembers
            db.playlists[idx].timestamp = Date()
        } else {
            var newPlaylistID = existingUniquePlaylistID(excluding: Set(db.playlists.map(\.id)))
            if let mapped = meta.spotifyPlaylistToID[spotifyPlaylistID],
               mapped != 0,
               !db.playlists.contains(where: { $0.id == mapped }) {
                newPlaylistID = mapped
            }
            var playlist = IPodPlaylist(id: newPlaylistID, name: cleanName, memberDBIDs: filteredMembers)
            playlist.timestamp = Date()
            db.playlists.append(playlist)
            meta.spotifyPlaylistToID[spotifyPlaylistID] = playlist.id
        }

        meta.lastSyncedAt = Date()
        let committed = try commitDatabaseAndMeta(db: db, meta: meta)
        return IPodLibrarySnapshot(tracks: committed.tracks, playlists: committed.playlists, meta: meta)
    }

    /// Creates an unlinked custom playlist on the iPod (never modified by `syncSpotifyPlaylist`).
    @discardableResult
    public func createCustomPlaylist(
        name: String,
        trackDBIDs: [UInt64]
    ) throws -> IPodLibrarySnapshot {
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, _) = try loadInternal()
        let validTrackIDs = Set(db.tracks.map(\.dbid))
        let filteredMembers = trackDBIDs.filter { validTrackIDs.contains($0) }
        let cleanName = nonEmpty(name) ?? "Untitled Playlist"
        let newID = existingUniquePlaylistID(excluding: Set(db.playlists.map(\.id)))

        var playlist = IPodPlaylist(id: newID, name: cleanName, memberDBIDs: filteredMembers)
        playlist.timestamp = Date()
        db.playlists.append(playlist)

        let committed = try commitDatabaseAndMeta(db: db, meta: meta)
        return IPodLibrarySnapshot(tracks: committed.tracks, playlists: committed.playlists, meta: meta)
    }

    /// Updates an existing non-master playlist's name and/or ordered track membership.
    @discardableResult
    public func updatePlaylist(
        id: UInt64,
        name: String? = nil,
        trackDBIDs: [UInt64]? = nil
    ) throws -> IPodLibrarySnapshot {
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, _) = try loadInternal()
        guard let idx = db.playlists.firstIndex(where: { $0.id == id && !$0.isMaster && !$0.isPodcasts }) else {
            throw IPodDBError.io("Playlist \(id) not found on iPod.")
        }
        if let name, let clean = nonEmpty(name) {
            db.playlists[idx].name = clean
        }
        if let trackDBIDs {
            let validTrackIDs = Set(db.tracks.map(\.dbid))
            db.playlists[idx].memberDBIDs = trackDBIDs.filter { validTrackIDs.contains($0) }
        }
        db.playlists[idx].timestamp = Date()

        let committed = try commitDatabaseAndMeta(db: db, meta: meta)
        return IPodLibrarySnapshot(tracks: committed.tracks, playlists: committed.playlists, meta: meta)
    }

    /// Deletes a playlist from `iTunesDB` and prunes any matching link in `meta.spotifyPlaylistToID`.
    @discardableResult
    public func deletePlaylist(id: UInt64) throws -> IPodLibrarySnapshot {
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, _) = try loadInternal()
        guard let idx = db.playlists.firstIndex(where: { $0.id == id && !$0.isMaster }) else {
            throw IPodDBError.io("Playlist \(id) not found or cannot delete master playlist.")
        }
        db.playlists.remove(at: idx)
        meta.spotifyPlaylistToID = meta.spotifyPlaylistToID.filter { $0.value != id }

        let committed = try commitDatabaseAndMeta(db: db, meta: meta)
        return IPodLibrarySnapshot(tracks: committed.tracks, playlists: committed.playlists, meta: meta)
    }

    // MARK: - Remove Tracks

    /// Deletes audio files from `iPod_Control/Music/F*`, removes `dbids` from `tracks`, every playlist,
    /// and `meta.spotifyTrackToDBID`, then writes `iTunesDB` and `ipodsync-meta.json` atomically.
    @discardableResult
    public func removeTracks(dbids: Set<UInt64>) throws -> IPodLibrarySnapshot {
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, dbExisted) = try loadInternal()
        if dbids.isEmpty {
            return dbExisted
                ? IPodLibrarySnapshot(tracks: db.tracks, playlists: db.playlists, meta: meta)
                : IPodLibrarySnapshot(tracks: [], playlists: [], meta: meta)
        }

        let fm = FileManager.default
        let toRemove = db.tracks.filter { dbids.contains($0.dbid) }

        for track in toRemove {
            if let fileURL = track.fileURL(mountPoint: device.mountPoint),
               fm.fileExists(atPath: fileURL.path) {
                try? fm.removeItem(at: fileURL)
            }
        }

        db.tracks.removeAll { dbids.contains($0.dbid) }
        for i in db.playlists.indices {
            db.playlists[i].memberDBIDs.removeAll { dbids.contains($0) }
        }
        meta.spotifyTrackToDBID = meta.spotifyTrackToDBID.filter { !dbids.contains($0.value) }
        for removedID in dbids { meta.artworkURLByDBID.removeValue(forKey: String(removedID)) }
        meta.lastSyncedAt = Date()

        let committed = try commitDatabaseAndMeta(db: db, meta: meta)
        return IPodLibrarySnapshot(tracks: committed.tracks, playlists: committed.playlists, meta: meta)
    }

    /// Offloads `dbids` from the iPod after a Mac backup completes:
    /// - Removes the audio files + track records, and ALSO deletes `explicitPlaylistIDs` plus any user playlists
    ///   that become completely empty because all of their songs were offloaded.
    /// - Prunes `meta.spotifyPlaylistToID` for any offloaded playlist so it is paused from Spotify auto-syncing
    ///   until the user restores ("onloads") that backup back onto the iPod!
    @discardableResult
    public func offloadBackedUpTracks(
        dbids: Set<UInt64>,
        explicitPlaylistIDs: Set<UInt64> = []
    ) throws -> (removedTracks: Int, offloadedPlaylists: Int, snapshot: IPodLibrarySnapshot) {
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, dbExisted) = try loadInternal()
        if dbids.isEmpty && explicitPlaylistIDs.isEmpty {
            let snap = dbExisted
                ? IPodLibrarySnapshot(tracks: db.tracks, playlists: db.playlists, meta: meta)
                : IPodLibrarySnapshot(tracks: [], playlists: [], meta: meta)
            return (0, 0, snap)
        }

        let fm = FileManager.default
        let toRemove = db.tracks.filter { dbids.contains($0.dbid) }
        for track in toRemove {
            if let fileURL = track.fileURL(mountPoint: device.mountPoint),
               fm.fileExists(atPath: fileURL.path) {
                try? fm.removeItem(at: fileURL)
            }
        }

        db.tracks.removeAll { dbids.contains($0.dbid) }

        var playlistsToOffload = explicitPlaylistIDs
        for i in db.playlists.indices {
            let hadMembersBefore = !db.playlists[i].memberDBIDs.isEmpty
            db.playlists[i].memberDBIDs.removeAll { dbids.contains($0) }
            if !db.playlists[i].isMaster && !db.playlists[i].isPodcasts {
                if hadMembersBefore && db.playlists[i].memberDBIDs.isEmpty {
                    playlistsToOffload.insert(db.playlists[i].id)
                }
            }
        }

        let removedPlaylistsCount = db.playlists.filter {
            !$0.isMaster && !$0.isPodcasts && playlistsToOffload.contains($0.id)
        }.count
        db.playlists.removeAll { !$0.isMaster && !$0.isPodcasts && playlistsToOffload.contains($0.id) }

        // Unlink offloaded playlists from `meta.spotifyPlaylistToID` so Spotify auto-sync ignores them while offloaded!
        meta.spotifyPlaylistToID = meta.spotifyPlaylistToID.filter { !playlistsToOffload.contains($0.value) }
        meta.spotifyTrackToDBID = meta.spotifyTrackToDBID.filter { !dbids.contains($0.value) }
        for removedID in dbids { meta.artworkURLByDBID.removeValue(forKey: String(removedID)) }
        meta.lastSyncedAt = Date()

        let committed = try commitDatabaseAndMeta(db: db, meta: meta)
        let snap = IPodLibrarySnapshot(tracks: committed.tracks, playlists: committed.playlists, meta: meta)
        return (toRemove.count, removedPlaylistsCount, snap)
    }

    /// Removes every playlist and track on the iPod EXCEPT the specified playlist IDs and their member tracks.
    @discardableResult
    public func keepOnlyPlaylists(ids keepIDs: Set<UInt64>) throws -> (removedPlaylists: Int, removedTracks: Int, snapshot: IPodLibrarySnapshot) {
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, _) = try loadInternal()
        let matchedPlaylists = db.playlists.filter { !$0.isMaster && keepIDs.contains($0.id) }
        guard matchedPlaylists.count == keepIDs.count else {
            throw IPodDBError.io("One or more specified playlist IDs were not found on \(device.displayName); aborting cleanup.")
        }

        let keptTrackIDs = Set(matchedPlaylists.flatMap(\.memberDBIDs))
        let playlistsBefore = db.playlists.filter { !$0.isMaster }.count

        // 1. Prune all non-master playlists except `keepIDs`
        db.playlists.removeAll { !$0.isMaster && !keepIDs.contains($0.id) }
        meta.spotifyPlaylistToID = meta.spotifyPlaylistToID.filter { keepIDs.contains($0.value) }

        // 2. Delete all tracks not in `keptTrackIDs`
        let fm = FileManager.default
        let toRemove = db.tracks.filter { !keptTrackIDs.contains($0.dbid) }
        for track in toRemove {
            if let fileURL = track.fileURL(mountPoint: device.mountPoint),
               fm.fileExists(atPath: fileURL.path) {
                try? fm.removeItem(at: fileURL)
            }
        }

        db.tracks.removeAll { !keptTrackIDs.contains($0.dbid) }
        for i in db.playlists.indices where db.playlists[i].isMaster {
            db.playlists[i].memberDBIDs = db.tracks.map(\.dbid)
        }
        meta.spotifyTrackToDBID = meta.spotifyTrackToDBID.filter { keptTrackIDs.contains($0.value) }
        meta.artworkURLByDBID = meta.artworkURLByDBID.filter {
            if let id = UInt64($0.key) { return keptTrackIDs.contains(id) }
            return false
        }
        meta.lastSyncedAt = Date()

        let committed = try commitDatabaseAndMeta(db: db, meta: meta)
        let snap = IPodLibrarySnapshot(tracks: committed.tracks, playlists: committed.playlists, meta: meta)
        return (playlistsBefore - matchedPlaylists.count, toRemove.count, snap)
    }

    /// Saves discovered cover artwork URLs (`dbid -> https://i.scdn.co/...`) into `ipodsync-meta.json` atomically without rewriting `iTunesDB`.
    @discardableResult
    public func backfillArtworkURLs(_ mapping: [UInt64: String]) throws -> IPodLibrarySnapshot {
        guard !mapping.isEmpty else { return try load() }
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, existed) = try loadInternal()
        var changed = false
        let validIDs = Set(db.tracks.map(\.dbid))
        for (dbid, urlStr) in mapping where validIDs.contains(dbid) && !urlStr.isEmpty {
            let key = String(dbid)
            if meta.artworkURLByDBID[key] != urlStr {
                meta.artworkURLByDBID[key] = urlStr
                changed = true
            }
        }
        if changed {
            try writeMetaAtomically(meta)
        }
        return existed
            ? IPodLibrarySnapshot(tracks: db.tracks, playlists: db.playlists, meta: meta)
            : IPodLibrarySnapshot(tracks: [], playlists: [], meta: meta)
    }

    /// Writes (or removes when `enabled == false`) `iPod_Control/Artwork/ArtworkDB` + RGB565 `.ithmb` thumbnail packs
    /// for color-screen iPods, updating each track's `hasArtwork` / `mhiiLink` pointers in `iTunesDB` atomically.
    @discardableResult
    public func syncColorIPodArtworkDatabase(
        imageFileByDBID: [UInt64: URL],
        enabled: Bool
    ) throws -> IPodLibrarySnapshot {
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, existed) = try loadInternal()
        guard existed else {
            return IPodLibrarySnapshot(tracks: [], playlists: [], meta: meta)
        }

        if enabled {
            db.tracks = try ArtworkDBWriter.writeArtworkDatabase(
                for: db.tracks,
                imageFileByDBID: imageFileByDBID,
                device: device
            )
        } else {
            db.tracks = ArtworkDBWriter.removeArtworkDatabase(for: db.tracks, device: device)
        }

        let committed = try commitDatabaseAndMeta(db: db, meta: meta)
        return IPodLibrarySnapshot(tracks: committed.tracks, playlists: committed.playlists, meta: meta)
    }

    /// Restores songs, playlists, and any linked Spotify playlist mirrors (`spotifyPlaylistToID`) from a Mac backup folder
    /// (supports both manifest-backed folders with `ipodsync-backup-manifest.json` AND plain playlist-subfolder backups like `~/Documents/ipod-backup`!).
    public func restoreFromMacBackup(
        folderURL: URL,
        knownSpotifyPlaylists: [(id: String, name: String)] = [],
        onlyPlaylistNames: Set<String>? = nil,
        onProgress: ((Int, Int, String) -> Void)? = nil
    ) throws -> (addedTracks: Int, restoredPlaylists: Int, relinkedSpotifyPlaylists: Int, snapshot: IPodLibrarySnapshot) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw IPodDBError.io("Backup folder does not exist: \(folderURL.path)")
        }

        let normalizedFilter: Set<String>? = onlyPlaylistNames.map { Set($0.map { $0.lowercased() }) }

        // Case A: Structured backup folder containing `ipodsync-backup-manifest.json`
        if let manifest = MacBackupManifest.load(from: folderURL), !manifest.tracks.isEmpty {
            let selectedPlaylists: [MacBackupManifest.PlaylistRecord] = {
                guard let filter = normalizedFilter else { return manifest.playlists }
                return manifest.playlists.filter { filter.contains($0.name.lowercased()) }
            }()
            let allowedRelPaths: Set<String>? = {
                guard let filter = normalizedFilter else { return nil }
                var rels = Set(selectedPlaylists.flatMap(\.orderedRelativePaths))
                if filter.contains("unsorted songs") {
                    for tr in manifest.tracks where tr.relativePath.lowercased().hasPrefix("unsorted songs/") {
                        rels.insert(tr.relativePath)
                    }
                }
                if filter.contains("podcasts") {
                    for tr in manifest.tracks where tr.isPodcast || tr.relativePath.lowercased().hasPrefix("podcasts/") {
                        rels.insert(tr.relativePath)
                    }
                }
                return rels
            }()

            var validRecords: [MacBackupManifest.TrackRecord] = []
            var importItems: [TrackImportItem] = []

            for rec in manifest.tracks {
                if let allowed = allowedRelPaths, !allowed.contains(rec.relativePath) {
                    continue
                }
                let fileURL = folderURL.appendingPathComponent(rec.relativePath)
                guard fm.fileExists(atPath: fileURL.path) else { continue }
                validRecords.append(rec)
                importItems.append(
                    TrackImportItem(
                        sourceFileURL: fileURL,
                        title: rec.title,
                        artist: rec.artist,
                        album: rec.album,
                        albumArtist: rec.albumArtist,
                        genre: rec.genre,
                        trackNumber: rec.trackNumber > 0 ? rec.trackNumber : nil,
                        trackCount: rec.trackCount > 0 ? rec.trackCount : nil,
                        discNumber: rec.discNumber > 0 ? rec.discNumber : nil,
                        year: rec.year > 0 ? rec.year : nil,
                        durationMS: rec.durationMS > 0 ? rec.durationMS : nil,
                        isPodcast: rec.isPodcast,
                        spotifyTrackID: rec.spotifyTrackID,
                        artworkURL: rec.artworkURL.flatMap(URL.init(string:))
                    )
                )
            }

            if !importItems.isEmpty {
                let batch = try importTracks(importItems, onProgress: onProgress)
                var dbidByRelPath: [String: UInt64] = [:]
                for (idx, rec) in validRecords.enumerated() where idx < batch.allResolvedDBIDs.count {
                    dbidByRelPath[rec.relativePath] = batch.allResolvedDBIDs[idx]
                }

                var currentSnap = batch.snapshot
                var restoredPLCount = 0
                var relinkedCount = 0

                for plRec in selectedPlaylists {
                    let resolvedDBIDs = plRec.orderedRelativePaths.compactMap { dbidByRelPath[$0] }
                    guard !resolvedDBIDs.isEmpty else { continue }

                    let resolvedSpotifyID = plRec.linkedSpotifyPlaylistID ?? knownSpotifyPlaylists.first(where: {
                        $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(plRec.name) == .orderedSame
                    })?.id

                    if let spID = resolvedSpotifyID, !spID.isEmpty {
                        currentSnap = try syncSpotifyPlaylist(
                            spotifyPlaylistID: spID,
                            name: plRec.name,
                            orderedTrackDBIDs: resolvedDBIDs,
                            overwriteExistingName: true
                        )
                        restoredPLCount += 1
                        relinkedCount += 1
                    } else if let existingCustom = currentSnap.userPlaylists.first(where: {
                        $0.name.caseInsensitiveCompare(plRec.name) == .orderedSame
                    }) {
                        var merged = existingCustom.memberDBIDs
                        let existingSet = Set(merged)
                        for id in resolvedDBIDs where !existingSet.contains(id) { merged.append(id) }
                        currentSnap = try updatePlaylist(id: existingCustom.id, name: nil, trackDBIDs: merged)
                        restoredPLCount += 1
                    } else {
                        currentSnap = try createCustomPlaylist(name: plRec.name, trackDBIDs: resolvedDBIDs)
                        restoredPLCount += 1
                    }
                }

                return (batch.addedTracks.count, restoredPLCount, relinkedCount, currentSnap)
            } else if normalizedFilter == nil {
                throw IPodDBError.io("No audio files listed in the backup manifest were found in “\(folderURL.lastPathComponent)”.")
            }
            // If `onlyPlaylistNames` targeted plain subfolders not listed in `manifest`, fall through to Case B folder scan!
        }

        // Case B: Legacy / plain folder backup (either `<BackupRoot>/<PlaylistName>/*.mp3` or a single `<PlaylistName>` folder directly)
        let topEntries = (try? fm.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        var playlistBuckets: [(folderName: String, files: [URL])] = []
        var rootAudioFiles: [URL] = []

        for entry in topEntries {
            let entryName = entry.lastPathComponent
            if entryName.hasPrefix("_") || entryName.hasPrefix(".") { continue } // e.g. `.ipodsync`, `_Original_iTunesDB`
            let isSubDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if isSubDir {
                // Support the clean `Playlists/<Playlist Name>/` container directory transparently!
                if entryName.caseInsensitiveCompare("Playlists") == .orderedSame {
                    let nestedPlaylists = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
                    for nested in nestedPlaylists {
                        let nestedIsDir = (try? nested.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                        guard nestedIsDir else { continue }
                        if let filter = normalizedFilter, !filter.contains(nested.lastPathComponent.lowercased()) {
                            continue
                        }
                        var subFiles: [URL] = []
                        if let enumr = fm.enumerator(at: nested, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                            for case let f as URL in enumr where LocalAudioProber.isSupportedAudioFile(f) {
                                subFiles.append(f)
                            }
                        }
                        subFiles.sort { $0.lastPathComponent < $1.lastPathComponent }
                        if !subFiles.isEmpty {
                            playlistBuckets.append((nested.lastPathComponent, subFiles))
                        }
                    }
                    continue
                }
                if let filter = normalizedFilter, !filter.contains(entryName.lowercased()) {
                    continue
                }
                var subFiles: [URL] = []
                if let enumr = fm.enumerator(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for case let f as URL in enumr where LocalAudioProber.isSupportedAudioFile(f) {
                        subFiles.append(f)
                    }
                }
                subFiles.sort { $0.lastPathComponent < $1.lastPathComponent }
                if !subFiles.isEmpty {
                    playlistBuckets.append((entry.lastPathComponent, subFiles))
                }
            } else if LocalAudioProber.isSupportedAudioFile(entry) {
                rootAudioFiles.append(entry)
            }
        }
        rootAudioFiles.sort { $0.lastPathComponent < $1.lastPathComponent }

        // If the user selected a single playlist subfolder directly (only audio files inside, zero subfolders), treat folder name as the playlist!
        let selectedSinglePlaylistFolder = playlistBuckets.isEmpty && !rootAudioFiles.isEmpty
        if selectedSinglePlaylistFolder {
            playlistBuckets = [(folderURL.lastPathComponent, rootAudioFiles)]
            rootAudioFiles = []
        }

        var uniqueFiles: [URL] = []
        var indexByStandardPath: [String: Int] = [:]
        var importItems: [TrackImportItem] = []

        func registerFile(_ url: URL, asPodcast: Bool) {
            let key = url.standardizedFileURL.path
            if indexByStandardPath[key] == nil {
                indexByStandardPath[key] = uniqueFiles.count
                uniqueFiles.append(url)
                importItems.append(TrackImportItem(sourceFileURL: url, isPodcast: asPodcast))
            }
        }

        for bucket in playlistBuckets {
            let isPodBucket = bucket.folderName.caseInsensitiveCompare("Podcasts") == .orderedSame
            for f in bucket.files { registerFile(f, asPodcast: isPodBucket) }
        }
        for f in rootAudioFiles {
            registerFile(f, asPodcast: false)
        }

        guard !importItems.isEmpty else {
            throw IPodDBError.io("No supported audio files found in “\(folderURL.lastPathComponent)”.")
        }

        let batch = try importTracks(importItems, onProgress: onProgress)
        var currentSnap = batch.snapshot
        var restoredPLCount = 0
        var relinkedCount = 0

        for bucket in playlistBuckets {
            let name = bucket.folderName
            if name.caseInsensitiveCompare("Podcasts") == .orderedSame
                || name.caseInsensitiveCompare("Unsorted Songs") == .orderedSame {
                continue
            }
            let dbids: [UInt64] = bucket.files.compactMap { f in
                guard let idx = indexByStandardPath[f.standardizedFileURL.path],
                      idx < batch.allResolvedDBIDs.count else { return nil }
                return batch.allResolvedDBIDs[idx]
            }
            guard !dbids.isEmpty else { continue }

            // Re-link automatically if a Spotify playlist matches this folder's exact name!
            if let matchedSpotify = knownSpotifyPlaylists.first(where: {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame
            }) {
                currentSnap = try syncSpotifyPlaylist(
                    spotifyPlaylistID: matchedSpotify.id,
                    name: matchedSpotify.name,
                    orderedTrackDBIDs: dbids,
                    overwriteExistingName: true
                )
                restoredPLCount += 1
                relinkedCount += 1
            } else if let existingPL = currentSnap.userPlaylists.first(where: {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }) {
                var merged = existingPL.memberDBIDs
                let set = Set(merged)
                for id in dbids where !set.contains(id) { merged.append(id) }
                currentSnap = try updatePlaylist(id: existingPL.id, name: nil, trackDBIDs: merged)
                restoredPLCount += 1
            } else {
                currentSnap = try createCustomPlaylist(name: name, trackDBIDs: dbids)
                restoredPLCount += 1
            }
        }

        return (batch.addedTracks.count, restoredPLCount, relinkedCount, currentSnap)
    }

    /// Converts all non-podcast `.m4a` tracks on the iPod in-place to `192 kbps` CBR `44.1 kHz` LAME `.mp3`
    /// (encoding on local Mac SSD in parallel first to avoid thrashing mechanical iPod drives, preserving all `dbid`s and playlists).
    @discardableResult
    public func migrateM4ATracksToMP3(ffmpegURL: URL, mp3CacheDir: URL? = nil) throws -> (convertedCount: Int, snapshot: IPodLibrarySnapshot) {
        lock.lock()
        defer { lock.unlock() }

        var (db, meta, _) = try loadInternal()
        let fm = FileManager.default

        let targetIndices = db.tracks.indices.filter { idx in
            let t = db.tracks[idx]
            return !t.isPodcast && t.ipodPath.lowercased().hasSuffix(".m4a")
        }
        guard !targetIndices.isEmpty else {
            return (0, IPodLibrarySnapshot(tracks: db.tracks, playlists: db.playlists, meta: meta))
        }

        let stageDir = fm.temporaryDirectory.appendingPathComponent("ipodsync-mp3-mig-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stageDir) }

        if let mp3CacheDir {
            try? fm.createDirectory(at: mp3CacheDir, withIntermediateDirectories: true)
        }

        struct Job {
            let trackIndex: Int
            let dbid: UInt64
            let srcURL: URL
            let stagedMP3: URL
            let track: IPodTrack
        }

        var jobs: [Job] = []
        for idx in targetIndices {
            let t = db.tracks[idx]
            if let src = t.fileURL(mountPoint: device.mountPoint), fm.fileExists(atPath: src.path) {
                let staged = stageDir.appendingPathComponent("\(t.dbid).mp3")
                jobs.append(Job(trackIndex: idx, dbid: t.dbid, srcURL: src, stagedMP3: staged, track: t))
            }
        }

        // Encode in parallel on Mac CPU/SSD (8 workers at a time)
        let errLock = NSLock()
        var firstError: Error?
        let sem = DispatchSemaphore(value: 8)
        let group = DispatchGroup()

        for job in jobs {
            sem.wait()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer {
                    sem.signal()
                    group.leave()
                }
                var args: [String] = [
                    "-nostdin", "-y", "-hide_banner", "-loglevel", "error",
                    "-i", job.srcURL.path,
                    "-vn",
                    "-af", "volume=-1.5dB",
                    "-c:a", "libmp3lame", "-b:a", "192k", "-q:a", "0",
                    "-ar", "44100", "-ac", "2", "-id3v2_version", "3"
                ]
                if let title = job.track.title { args += ["-metadata", "title=\(title)"] }
                if let artist = job.track.artist { args += ["-metadata", "artist=\(artist)"] }
                if let album = job.track.album { args += ["-metadata", "album=\(album)"] }
                if let albumArtist = job.track.albumArtist { args += ["-metadata", "album_artist=\(albumArtist)"] }
                if job.track.trackNumber > 0 { args += ["-metadata", "track=\(job.track.trackNumber)"] }
                if job.track.year > 0 { args += ["-metadata", "date=\(job.track.year)"] }
                args += ["-f", "mp3", job.stagedMP3.path]

                do {
                    let res = try LocalAudioProber.runProcess(executableURL: ffmpegURL, arguments: args)
                    if res.exitCode != 0 {
                        errLock.lock()
                        if firstError == nil {
                            firstError = IPodDBError.io("ffmpeg failed for \(job.track.title ?? "track"): \(res.stderr)")
                        }
                        errLock.unlock()
                    }
                } catch {
                    errLock.lock()
                    if firstError == nil { firstError = error }
                    errLock.unlock()
                }
            }
        }
        group.wait()

        if let err = firstError {
            throw err
        }

        // Reverse lookup dbid -> spotifyTrackID so we populate SpotifyMP3Cache too
        var spotifyIDByDBID: [UInt64: String] = [:]
        for (spID, dbid) in meta.spotifyTrackToDBID {
            spotifyIDByDBID[dbid] = spID
        }

        let mp3Type = IPodFileType.info(forExtension: "mp3", isLossless: false)
        var convertedCount = 0

        // Sequentially write onto the iPod volume (kind to mechanical HDDs!) and update track descriptors in place
        for job in jobs {
            guard fm.fileExists(atPath: job.stagedMP3.path) else { continue }
            let parentDir = job.srcURL.deletingLastPathComponent()
            let stem = job.srcURL.deletingPathExtension().lastPathComponent
            var destMP3 = parentDir.appendingPathComponent("\(stem).mp3")
            if fm.fileExists(atPath: destMP3.path) {
                destMP3 = parentDir.appendingPathComponent("\(stem)M.mp3")
            }

            try fm.copyItem(at: job.stagedMP3, to: destMP3)
            let newSize = (try? destMP3.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard newSize > 1024 else {
                try? fm.removeItem(at: destMP3)
                continue
            }

            // Cache converted MP3 on Mac if linked to Spotify
            if let cacheDir = mp3CacheDir, let spID = spotifyIDByDBID[job.dbid] {
                let cacheDest = cacheDir.appendingPathComponent("\(spID).mp3")
                if !fm.fileExists(atPath: cacheDest.path) {
                    try? fm.copyItem(at: job.stagedMP3, to: cacheDest)
                }
            }

            // Remove old .m4a file from iPod
            try? fm.removeItem(at: job.srcURL)

            // Update colon-separated ipodPath & MP3 filetype fields while keeping dbid untouched!
            let folderName = parentDir.lastPathComponent
            db.tracks[job.trackIndex].ipodPath = ":iPod_Control:Music:\(folderName):\(destMP3.lastPathComponent)"
            db.tracks[job.trackIndex].fileSize = UInt32(clamping: newSize)
            db.tracks[job.trackIndex].bitrate = 192
            db.tracks[job.trackIndex].sampleRate = 44100
            db.tracks[job.trackIndex].filetypeDescription = mp3Type.description
            db.tracks[job.trackIndex].filetypeMarker = mp3Type.marker
            db.tracks[job.trackIndex].type1 = 0
            db.tracks[job.trackIndex].type2 = mp3Type.type2
            db.tracks[job.trackIndex].unk144 = mp3Type.unk144
            db.tracks[job.trackIndex].unk126 = mp3Type.unk126
            db.tracks[job.trackIndex].timeModified = Date()
            convertedCount += 1
        }

        meta.lastSyncedAt = Date()
        let committed = try commitDatabaseAndMeta(db: db, meta: meta)
        let snap = IPodLibrarySnapshot(tracks: committed.tracks, playlists: committed.playlists, meta: meta)
        return (convertedCount, snap)
    }

    // MARK: - Safe Eject

    /// Safely ejects a mounted iPod via `/usr/sbin/diskutil eject <mountPath>` when mounted under `/Volumes/`.
    public static func eject(device: IPodDevice) async throws {
        let mountPath = device.mountPoint.standardizedFileURL.path
        guard !device.isSimulated && mountPath.hasPrefix("/Volumes/") else {
            return
        }
        let diskutilURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        let result = try await Task.detached(priority: .userInitiated) {
            try LocalAudioProber.runProcess(executableURL: diskutilURL, arguments: ["eject", mountPath])
        }.value

        if result.exitCode != 0 {
            let detail = [result.stderr, result.stdout]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            throw IPodDBError.io("Failed to eject \(device.displayName) at \(mountPath): \(detail.isEmpty ? "diskutil exited with code \(result.exitCode)" : detail)")
        }
    }

    // MARK: - Internal Helpers

    private func loadInternal() throws -> (db: ITunesDatabase, meta: SyncMetadataIndex, dbExisted: Bool) {
        let fm = FileManager.default
        let meta = SyncMetadataIndex.load(from: device.syncMetaURL)

        guard fm.fileExists(atPath: device.iTunesDBURL.path) else {
            return (ITunesDatabase.empty(named: device.displayName), meta, false)
        }
        let data = try Data(contentsOf: device.iTunesDBURL)
        guard !data.isEmpty else {
            return (ITunesDatabase.empty(named: device.displayName), meta, false)
        }

        var db = try ITunesDBReader(data: data).parse()

        // Merge on-device Play Counts / Podcast bookmarks if the iPod firmware wrote a Play Counts file
        if fm.fileExists(atPath: device.playCountsURL.path),
           let pcData = try? Data(contentsOf: device.playCountsURL),
           !pcData.isEmpty,
           let entries = try? PlayCountsFile.parse(pcData, tzOffset: db.tzOffset) {
            PlayCountsFile.apply(entries, to: &db.tracks)
        }

        return (db, meta, true)
    }

    private func ensureMusicFolders() throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: device.musicDir, withIntermediateDirectories: true)

        if let existing = try? fm.contentsOfDirectory(atPath: device.musicDir.path) {
            let valid = existing
                .filter { ($0.hasPrefix("F") || $0.hasPrefix("f")) && $0.count == 3 && Int($0.dropFirst()) != nil }
                .sorted()
            if !valid.isEmpty {
                return valid
            }
        }

        let folderCount = max(device.generation.defaultMusicFolderCount, 20)
        var created: [String] = []
        for i in 0..<folderCount {
            let name = String(format: "F%02d", i)
            try fm.createDirectory(at: device.musicDir.appendingPathComponent(name, isDirectory: true), withIntermediateDirectories: true)
            created.append(name)
        }
        return created
    }

    private func allocateDestination(folderNames: [String], ext: String) throws -> (ipodPath: String, url: URL) {
        let fm = FileManager.default
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let cleanExt = ext.lowercased()
        let count = max(folderNames.count, 1)

        for _ in 0..<128 {
            let folder = folderNames[folderCursor % count]
            folderCursor += 1
            // Start with an uppercase letter followed by 3 uppercase alphanumeric chars (e.g. "K9P2.m4a")
            let first = letters.randomElement()!
            let rest = (0..<3).map { _ in alphabet.randomElement()! }
            let fileName = String([first] + rest) + "." + cleanExt
            let destURL = device.musicDir.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(fileName)
            if !fm.fileExists(atPath: destURL.path) {
                return (":iPod_Control:Music:\(folder):\(fileName)", destURL)
            }
        }
        throw IPodDBError.io("Unable to allocate a unique 4-character filename in iPod_Control/Music.")
    }

    private func trackFileExists(_ track: IPodTrack) -> Bool {
        guard let url = track.fileURL(mountPoint: device.mountPoint) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func backupExistingFiles() throws {
        let fm = FileManager.default
        let hasDB = fm.fileExists(atPath: device.iTunesDBURL.path)
        let hasMeta = fm.fileExists(atPath: device.syncMetaURL.path)
        guard hasDB || hasMeta else { return }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = formatter.string(from: Date()) + "-" + String(UUID().uuidString.prefix(6))

        let backupDir = deviceBackupDirectoryURL.appendingPathComponent(stamp, isDirectory: true)
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)

        if hasDB {
            try fm.copyItem(at: device.iTunesDBURL, to: backupDir.appendingPathComponent("iTunesDB"))
        }
        if hasMeta {
            try fm.copyItem(at: device.syncMetaURL, to: backupDir.appendingPathComponent("ipodsync-meta.json"))
        }
    }

    private func commitDatabaseAndMeta(db: ITunesDatabase, meta: SyncMetadataIndex) throws -> ITunesDatabase {
        let fm = FileManager.default
        try fm.createDirectory(at: device.iTunesDir, withIntermediateDirectories: true)

        // 1. Serialize in memory first so any encoding error aborts before touching disk
        let writer = ITunesDBWriter(
            database: db,
            checksum: device.checksumType,
            firewireID: device.firewireIDBytes
        )
        let (dbData, preparedDB) = try writer.write()
        let metaData = try meta.encodedData()

        // 2. Back up any existing on-device iTunesDB + ipodsync-meta.json
        try backupExistingFiles()

        // 3. Write both files atomically via sibling temp files
        try atomicReplace(data: dbData, targetURL: device.iTunesDBURL, tempName: ".iTunesDB.\(UUID().uuidString).tmp")
        try atomicReplace(data: metaData, targetURL: device.syncMetaURL, tempName: ".ipodsync-meta.\(UUID().uuidString).tmp")

        // 4. Clear merged Play Counts and any stale compressed DB files that could confuse Click-Wheel firmware
        if fm.fileExists(atPath: device.playCountsURL.path) {
            try? fm.removeItem(at: device.playCountsURL)
        }
        for stale in ["iTunesDB.ext", "iTunesCDB"] {
            let staleURL = device.iTunesDir.appendingPathComponent(stale)
            if fm.fileExists(atPath: staleURL.path) {
                try? fm.removeItem(at: staleURL)
            }
        }

        return preparedDB
    }

    private func writeMetaAtomically(_ meta: SyncMetadataIndex) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: device.iTunesDir, withIntermediateDirectories: true)
        let metaData = try meta.encodedData()
        try atomicReplace(data: metaData, targetURL: device.syncMetaURL, tempName: ".ipodsync-meta.\(UUID().uuidString).tmp")
    }

    private func atomicReplace(data: Data, targetURL: URL, tempName: String) throws {
        let fm = FileManager.default
        let dir = targetURL.deletingLastPathComponent()
        let tmpURL = dir.appendingPathComponent(tempName)
        try data.write(to: tmpURL, options: .atomic)
        if fm.fileExists(atPath: targetURL.path) {
            _ = try fm.replaceItemAt(targetURL, withItemAt: tmpURL)
        } else {
            try fm.moveItem(at: tmpURL, to: targetURL)
        }
    }

    private func existingUniquePlaylistID(excluding used: Set<UInt64>) -> UInt64 {
        var candidate = IPodTrack.randomDBID()
        while used.contains(candidate) {
            candidate = IPodTrack.randomDBID()
        }
        return candidate
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
