//
//  MacBackupArchive.swift
//  IPodCore
//
//  Single unified hidden manifest (`.ipodsync/library.json`) stored inside `~/Music/iPod Sync/` (or any backup root).
//  Cleanly separates human-visible media folders (`Playlists/<Playlist Name>/`, `Podcasts/`, `Unsorted Songs/`) from
//  hidden metadata (`.ipodsync/library.json`), while tracking exact origin (`spotifyTrackID`, `linkedSpotifyPlaylistID`,
//  `orderedSpotifyTrackIDs`), playlist track order, cover art URLs, and podcast flags!
//  Also transparently reads legacy top-level `ipodsync-backup-manifest.json` folders for backward compatibility.
//

import Foundation

public struct MacBackupManifest: Codable, Sendable, Equatable {
    public static let hiddenDirectoryName = ".ipodsync"
    public static let unifiedFileName = "library.json"
    public static let legacyFileName = "ipodsync-backup-manifest.json"
    /// Kept for existing callers referencing `MacBackupManifest.fileName`.
    public static var fileName: String { "\(hiddenDirectoryName)/\(unifiedFileName)" }

    public struct TrackRecord: Codable, Sendable, Equatable {
        public var relativePath: String
        public var title: String?
        public var artist: String?
        public var album: String?
        public var albumArtist: String?
        public var genre: String?
        public var trackNumber: UInt32
        public var trackCount: UInt32
        public var discNumber: UInt32
        public var year: UInt32
        public var durationMS: UInt32
        public var isPodcast: Bool
        public var spotifyTrackID: String?
        public var artworkURL: String?

        public init(
            relativePath: String,
            title: String?,
            artist: String?,
            album: String?,
            albumArtist: String?,
            genre: String?,
            trackNumber: UInt32,
            trackCount: UInt32,
            discNumber: UInt32,
            year: UInt32,
            durationMS: UInt32,
            isPodcast: Bool,
            spotifyTrackID: String?,
            artworkURL: String?
        ) {
            self.relativePath = relativePath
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

    public struct PlaylistRecord: Codable, Sendable, Equatable {
        public var name: String
        public var linkedSpotifyPlaylistID: String?
        public var orderedRelativePaths: [String]
        public var orderedSpotifyTrackIDs: [String]?

        public init(
            name: String,
            linkedSpotifyPlaylistID: String?,
            orderedRelativePaths: [String],
            orderedSpotifyTrackIDs: [String]? = nil
        ) {
            self.name = name
            self.linkedSpotifyPlaylistID = linkedSpotifyPlaylistID
            self.orderedRelativePaths = orderedRelativePaths
            self.orderedSpotifyTrackIDs = orderedSpotifyTrackIDs
        }
    }

    public struct AlbumRecord: Codable, Sendable, Equatable {
        public var name: String
        public var artist: String
        public var spotifyAlbumID: String
        public var releaseYear: Int?
        public var artworkURL: String?
        public var orderedRelativePaths: [String]
        public var orderedSpotifyTrackIDs: [String]?

        public init(
            name: String,
            artist: String,
            spotifyAlbumID: String,
            releaseYear: Int? = nil,
            artworkURL: String? = nil,
            orderedRelativePaths: [String],
            orderedSpotifyTrackIDs: [String]? = nil
        ) {
            self.name = name
            self.artist = artist
            self.spotifyAlbumID = spotifyAlbumID
            self.releaseYear = releaseYear
            self.artworkURL = artworkURL
            self.orderedRelativePaths = orderedRelativePaths
            self.orderedSpotifyTrackIDs = orderedSpotifyTrackIDs
        }
    }

    public var version: Int = 2
    public var exportedAt: Date
    public var sourceIPodName: String
    public var wasOffloaded: Bool
    public var tracks: [TrackRecord]
    public var playlists: [PlaylistRecord]
    public var albums: [AlbumRecord]?

    public init(
        version: Int = 2,
        exportedAt: Date = Date(),
        sourceIPodName: String,
        wasOffloaded: Bool,
        tracks: [TrackRecord],
        playlists: [PlaylistRecord],
        albums: [AlbumRecord]? = nil
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.sourceIPodName = sourceIPodName
        self.wasOffloaded = wasOffloaded
        self.tracks = tracks
        self.playlists = playlists
        self.albums = albums
    }

    public static func unifiedManifestURL(in folderURL: URL) -> URL {
        folderURL
            .appendingPathComponent(hiddenDirectoryName, isDirectory: true)
            .appendingPathComponent(unifiedFileName)
    }

    public static func load(from folderURL: URL) -> MacBackupManifest? {
        let fm = FileManager.default
        let candidates = [
            unifiedManifestURL(in: folderURL),
            folderURL.appendingPathComponent(legacyFileName)
        ]
        for url in candidates where fm.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url) else { continue }
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            if let m = try? dec.decode(MacBackupManifest.self, from: data) {
                return m
            }
            if let m = try? JSONDecoder().decode(MacBackupManifest.self, from: data) {
                return m
            }
        }
        return nil
    }

    public func save(to folderURL: URL) throws {
        let fm = FileManager.default
        let hiddenDir = folderURL.appendingPathComponent(Self.hiddenDirectoryName, isDirectory: true)
        try fm.createDirectory(at: hiddenDir, withIntermediateDirectories: true)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(self)
        let target = Self.unifiedManifestURL(in: folderURL)
        try data.write(to: target, options: .atomic)

        // Remove any legacy top-level JSON manifest so Finder stays completely clean
        let legacy = folderURL.appendingPathComponent(Self.legacyFileName)
        if fm.fileExists(atPath: legacy.path) {
            try? fm.removeItem(at: legacy)
        }
    }

    /// Merges newly exported tracks & playlists into any existing `.ipodsync/library.json` manifest in `folderURL`.
    public func merged(into existing: MacBackupManifest?) -> MacBackupManifest {
        guard var base = existing else { return self }
        base.version = max(base.version, self.version)
        base.exportedAt = self.exportedAt
        base.wasOffloaded = base.wasOffloaded || self.wasOffloaded

        var trackByRel = Dictionary(base.tracks.map { ($0.relativePath, $0) }, uniquingKeysWith: { _, b in b })
        for tr in self.tracks {
            if let prev = trackByRel[tr.relativePath] {
                var mergedTrack = tr
                if mergedTrack.spotifyTrackID == nil { mergedTrack.spotifyTrackID = prev.spotifyTrackID }
                if mergedTrack.artworkURL == nil { mergedTrack.artworkURL = prev.artworkURL }
                trackByRel[tr.relativePath] = mergedTrack
            } else {
                trackByRel[tr.relativePath] = tr
            }
        }
        base.tracks = Array(trackByRel.values).sorted { $0.relativePath < $1.relativePath }

        for incomingPL in self.playlists {
            if let idx = base.playlists.firstIndex(where: {
                if let spA = $0.linkedSpotifyPlaylistID, let spB = incomingPL.linkedSpotifyPlaylistID, !spA.isEmpty {
                    return spA == spB
                }
                return $0.name.caseInsensitiveCompare(incomingPL.name) == .orderedSame
            }) {
                var updated = incomingPL
                if updated.linkedSpotifyPlaylistID == nil {
                    updated.linkedSpotifyPlaylistID = base.playlists[idx].linkedSpotifyPlaylistID
                }
                if updated.orderedSpotifyTrackIDs == nil {
                    updated.orderedSpotifyTrackIDs = base.playlists[idx].orderedSpotifyTrackIDs
                }
                base.playlists[idx] = updated
            } else {
                base.playlists.append(incomingPL)
            }
        }

        if let incomingAlbums = self.albums, !incomingAlbums.isEmpty {
            var mergedAlbums = base.albums ?? []
            for incomingAlbum in incomingAlbums {
                if let idx = mergedAlbums.firstIndex(where: { $0.spotifyAlbumID == incomingAlbum.spotifyAlbumID }) {
                    var updated = incomingAlbum
                    if updated.orderedSpotifyTrackIDs == nil {
                        updated.orderedSpotifyTrackIDs = mergedAlbums[idx].orderedSpotifyTrackIDs
                    }
                    mergedAlbums[idx] = updated
                } else {
                    mergedAlbums.append(incomingAlbum)
                }
            }
            base.albums = mergedAlbums
        }
        return base
    }
}
