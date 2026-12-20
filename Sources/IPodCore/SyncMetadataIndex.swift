//
//  SyncMetadataIndex.swift
//  IPodCore
//
//  On-iPod JSON metadata index stored at `iPod_Control/iTunes/ipodsync-meta.json`.
//  Maps Spotify Track IDs -> iPod dbid and Spotify Playlist IDs -> iPod playlist ID
//  for instant deduplication and 1:1 linked playlist mirroring without touching custom playlists.
//

import Foundation

public struct SyncMetadataIndex: Codable, Equatable, Sendable {
    public var version: Int = 1
    public var spotifyTrackToDBID: [String: UInt64] = [:]
    public var spotifyPlaylistToID: [String: UInt64] = [:]
    public var artworkURLByDBID: [String: String] = [:]
    public var lastSyncedAt: Date?

    public init(
        version: Int = 1,
        spotifyTrackToDBID: [String: UInt64] = [:],
        spotifyPlaylistToID: [String: UInt64] = [:],
        artworkURLByDBID: [String: String] = [:],
        lastSyncedAt: Date? = nil
    ) {
        self.version = version
        self.spotifyTrackToDBID = spotifyTrackToDBID
        self.spotifyPlaylistToID = spotifyPlaylistToID
        self.artworkURLByDBID = artworkURLByDBID
        self.lastSyncedAt = lastSyncedAt
    }

    enum CodingKeys: String, CodingKey {
        case version
        case spotifyTrackToDBID
        case spotifyPlaylistToID
        case artworkURLByDBID
        case lastSyncedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.spotifyTrackToDBID = try c.decodeIfPresent([String: UInt64].self, forKey: .spotifyTrackToDBID) ?? [:]
        self.spotifyPlaylistToID = try c.decodeIfPresent([String: UInt64].self, forKey: .spotifyPlaylistToID) ?? [:]
        self.artworkURLByDBID = try c.decodeIfPresent([String: String].self, forKey: .artworkURLByDBID) ?? [:]
        self.lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
    }

    /// Normalizes text for case-insensitive, diacritic-insensitive, whitespace-collapsed deduplication.
    public static func normalizeKeyComponent(_ value: String?) -> String {
        guard let value else { return "" }
        let folded = value
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pieces = folded.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return pieces.joined(separator: " ")
    }

    public static func normalizedArtistTitleKey(artist: String?, title: String?) -> String? {
        let normTitle = normalizeKeyComponent(title)
        guard !normTitle.isEmpty else { return nil }
        let normArtist = normalizeKeyComponent(artist)
        return "\(normArtist)\u{0}\(normTitle)"
    }

    /// O(1) lookup whether a track is already on the iPod:
    /// 1. Looks up `spotifyTrackID` in `spotifyTrackToDBID` (verifying that `dbid` exists in `snapshot.trackByDBID`).
    /// 2. Falls back to pre-indexed normalized `(artist, title)` hash table `snapshot.dbidByNormalizedArtistTitle`.
    public func isTrackOnIPod(
        spotifyTrackID: String?,
        title: String,
        artist: String,
        snapshot: IPodLibrarySnapshot
    ) -> UInt64? {
        if let spotifyID = spotifyTrackID, !spotifyID.isEmpty,
           let mappedDBID = spotifyTrackToDBID[spotifyID],
           snapshot.trackByDBID[mappedDBID] != nil {
            return mappedDBID
        }

        guard let targetKey = Self.normalizedArtistTitleKey(artist: artist, title: title) else {
            return nil
        }

        return snapshot.dbidByNormalizedArtistTitle[targetKey]
    }

    // MARK: - Persistence Helpers

    public static func load(from url: URL) -> SyncMetadataIndex {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              !data.isEmpty else {
            return SyncMetadataIndex()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(SyncMetadataIndex.self, from: data) {
            return decoded
        }
        if let fallback = try? JSONDecoder().decode(SyncMetadataIndex.self, from: data) {
            return fallback
        }
        return SyncMetadataIndex()
    }

    public func encodedData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}

/// Top-level convenience function delegating to `snapshot.meta.isTrackOnIPod(...)`.
public func isTrackOnIPod(
    spotifyTrackID: String?,
    title: String,
    artist: String,
    snapshot: IPodLibrarySnapshot
) -> UInt64? {
    snapshot.meta.isTrackOnIPod(
        spotifyTrackID: spotifyTrackID,
        title: title,
        artist: artist,
        snapshot: snapshot
    )
}
