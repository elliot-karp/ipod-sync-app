import Foundation

// MARK: - Public Domain Models

public struct SpotifyUser: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let email: String?
    public let avatarURL: URL?
    public let product: String?

    public init(
        id: String,
        displayName: String,
        email: String? = nil,
        avatarURL: URL? = nil,
        product: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.email = email
        self.avatarURL = avatarURL
        self.product = product
    }
}

public struct SpotifyPlaylist: Codable, Identifiable, Hashable, Sendable {
    public static let likedSongsID = "spotify:liked-songs"

    public let id: String
    public let name: String
    public let descriptionText: String?
    public let ownerName: String
    public let trackCount: Int
    public let imageURL: URL?
    public let isLikedSongs: Bool
    public let snapshotID: String?

    public init(
        id: String,
        name: String,
        descriptionText: String? = nil,
        ownerName: String,
        trackCount: Int,
        imageURL: URL? = nil,
        isLikedSongs: Bool = false,
        snapshotID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.descriptionText = descriptionText
        self.ownerName = ownerName
        self.trackCount = trackCount
        self.imageURL = imageURL
        self.isLikedSongs = isLikedSongs
        self.snapshotID = snapshotID
    }

    public static func likedSongs(trackCount: Int, ownerName: String = "You") -> SpotifyPlaylist {
        SpotifyPlaylist(
            id: likedSongsID,
            name: "Liked Songs",
            descriptionText: "Your saved tracks on Spotify",
            ownerName: ownerName,
            trackCount: trackCount,
            imageURL: nil,
            isLikedSongs: true,
            snapshotID: nil
        )
    }
}

public struct SpotifyAlbum: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let uri: String
    public let name: String
    public let artist: String
    public let artists: [String]
    public let releaseYear: Int?
    public let trackCount: Int
    public let imageURL: URL?
    public let albumType: String?
    public let spotifyURL: URL?

    public init(
        id: String,
        uri: String? = nil,
        name: String,
        artist: String,
        artists: [String]? = nil,
        releaseYear: Int? = nil,
        trackCount: Int,
        imageURL: URL? = nil,
        albumType: String? = nil,
        spotifyURL: URL? = nil
    ) {
        self.id = id
        self.uri = uri ?? "spotify:album:\(id)"
        self.name = name
        self.artist = artist
        self.artists = artists ?? [artist]
        self.releaseYear = releaseYear
        self.trackCount = trackCount
        self.imageURL = imageURL
        self.albumType = albumType
        self.spotifyURL = spotifyURL ?? URL(string: "https://open.spotify.com/album/\(id)")
    }

    public var displayTypeLabel: String {
        switch albumType?.lowercased() {
        case "single":
            return trackCount >= 4 ? "EP" : "Single"
        case "compilation":
            return "Compilation"
        default:
            return "Album"
        }
    }

    /// Parses a Spotify album ID from an `open.spotify.com/album/...` URL, `spotify:album:...` URI, or raw 22-char ID.
    public static func extractAlbumID(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("spotify:album:") {
            let candidate = String(trimmed.dropFirst("spotify:album:".count))
                .split(separator: ":")
                .first
                .map(String.init) ?? ""
            return isValidBase62ID(candidate) ? candidate : nil
        }

        if let url = URL(string: trimmed),
           let host = url.host?.lowercased(),
           host.contains("spotify.com") {
            let parts = url.pathComponents.filter { $0 != "/" }
            if let idx = parts.firstIndex(of: "album"), idx + 1 < parts.count {
                let candidate = parts[idx + 1]
                return isValidBase62ID(candidate) ? candidate : nil
            }
        }

        if isValidBase62ID(trimmed) {
            return trimmed
        }
        return nil
    }

    private static func isValidBase62ID(_ value: String) -> Bool {
        guard (16...32).contains(value.count) else { return false }
        return value.unicodeScalars.allSatisfy {
            ($0 >= "0" && $0 <= "9")
                || ($0 >= "A" && $0 <= "Z")
                || ($0 >= "a" && $0 <= "z")
        }
    }
}

public struct SpotifyTrack: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let uri: String
    public let title: String
    public let artist: String
    public let primaryArtist: String
    public let artists: [String]
    public let album: String
    public let albumID: String?
    public let albumArtist: String?
    public let trackNumber: Int
    public let trackCount: Int?
    public let discNumber: Int
    public let releaseYear: Int?
    public let durationMS: Int
    public let isrc: String?
    public let albumArtURL: URL?
    public let spotifyURL: URL?
    public let explicit: Bool

    public init(
        id: String,
        uri: String,
        title: String,
        artist: String,
        primaryArtist: String,
        artists: [String],
        album: String,
        albumID: String? = nil,
        albumArtist: String? = nil,
        trackNumber: Int = 1,
        trackCount: Int? = nil,
        discNumber: Int = 1,
        releaseYear: Int? = nil,
        durationMS: Int,
        isrc: String? = nil,
        albumArtURL: URL? = nil,
        spotifyURL: URL? = nil,
        explicit: Bool = false
    ) {
        self.id = id
        self.uri = uri
        self.title = title
        self.artist = artist
        self.primaryArtist = primaryArtist
        self.artists = artists
        self.album = album
        self.albumID = albumID
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.trackCount = trackCount
        self.discNumber = discNumber
        self.releaseYear = releaseYear
        self.durationMS = durationMS
        self.isrc = isrc
        self.albumArtURL = albumArtURL
        self.spotifyURL = spotifyURL
        self.explicit = explicit
    }

    public var durationFormatted: String {
        let totalSeconds = max(0, (durationMS + 500) / 1000)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - Resilient Spotify Web API Wire Decoders

public enum SpotifyAPIParser {
    public struct Page<Element: Sendable>: Sendable {
        public let items: [Element]
        public let total: Int
        public let limit: Int
        public let offset: Int
        public let nextURL: URL?

        public init(items: [Element], total: Int, limit: Int, offset: Int, nextURL: URL?) {
            self.items = items
            self.total = total
            self.limit = limit
            self.offset = offset
            self.nextURL = nextURL
        }
    }

    public static func decodeUser(from data: Data) throws -> SpotifyUser {
        let raw = try JSONDecoder().decode(RawUser.self, from: data)
        let trimmedDisplay = raw.display_name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (trimmedDisplay?.isEmpty == false) ? trimmedDisplay! : raw.id
        let avatarURL = bestImageURL(from: raw.images)
        return SpotifyUser(
            id: raw.id,
            displayName: displayName,
            email: raw.email,
            avatarURL: avatarURL,
            product: raw.product
        )
    }

    public static func decodePlaylistsPage(from data: Data) throws -> Page<SpotifyPlaylist> {
        let raw = try JSONDecoder().decode(RawPage<FailableDecodable<RawPlaylist>>.self, from: data)
        var playlists: [SpotifyPlaylist] = []
        playlists.reserveCapacity(raw.items?.count ?? 0)

        for entry in raw.items ?? [] {
            guard let item = entry.value,
                  let id = item.id?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else {
                continue
            }
            let rawName = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = rawName.isEmpty ? "Untitled Playlist" : rawName
            let ownerDisplay = item.owner?.display_name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let ownerID = item.owner?.id?.trimmingCharacters(in: .whitespacesAndNewlines)
            let ownerName: String
            if let ownerDisplay, !ownerDisplay.isEmpty {
                ownerName = ownerDisplay
            } else if let ownerID, !ownerID.isEmpty {
                ownerName = ownerID
            } else {
                ownerName = "Spotify"
            }

            let trackCount = item.tracks?.total ?? item.items?.total ?? 0
            let desc = sanitizedDescription(item.description)
            let imageURL = bestImageURL(from: item.images)

            playlists.append(
                SpotifyPlaylist(
                    id: id,
                    name: name,
                    descriptionText: desc,
                    ownerName: ownerName,
                    trackCount: max(0, trackCount),
                    imageURL: imageURL,
                    isLikedSongs: false,
                    snapshotID: item.snapshot_id
                )
            )
        }

        return Page(
            items: playlists,
            total: max(0, raw.total ?? playlists.count),
            limit: raw.limit ?? 50,
            offset: raw.offset ?? 0,
            nextURL: raw.next.flatMap(URL.init(string:))
        )
    }

    public static func decodeTracksPage(from data: Data) throws -> Page<SpotifyTrack> {
        let raw = try JSONDecoder().decode(RawPage<FailableDecodable<RawPlaylistTrackEnvelope>>.self, from: data)
        var tracks: [SpotifyTrack] = []
        tracks.reserveCapacity(raw.items?.count ?? 0)

        for entry in raw.items ?? [] {
            guard let envelope = entry.value else { continue }
            if envelope.is_local == true { continue }

            // Spotify 2025/2026 playlist endpoints may nest under "track" or "item"
            guard let rawTrack = envelope.track ?? envelope.item else { continue }
            if let track = convertRawTrack(rawTrack) {
                tracks.append(track)
            }
        }

        return Page(
            items: tracks,
            total: max(0, raw.total ?? tracks.count),
            limit: raw.limit ?? 50,
            offset: raw.offset ?? 0,
            nextURL: raw.next.flatMap(URL.init(string:))
        )
    }

    public static func decodeSavedAlbumsPage(from data: Data) throws -> Page<SpotifyAlbum> {
        let raw = try JSONDecoder().decode(RawPage<FailableDecodable<RawSavedAlbumEnvelope>>.self, from: data)
        var albums: [SpotifyAlbum] = []
        albums.reserveCapacity(raw.items?.count ?? 0)

        for entry in raw.items ?? [] {
            guard let envelope = entry.value,
                  let rawAlbum = envelope.album,
                  let album = convertRawAlbum(rawAlbum) else {
                continue
            }
            albums.append(album)
        }

        return Page(
            items: albums,
            total: max(0, raw.total ?? albums.count),
            limit: raw.limit ?? 50,
            offset: raw.offset ?? 0,
            nextURL: raw.next.flatMap(URL.init(string:))
        )
    }

    public static func decodeAlbumDetail(from data: Data) throws -> (album: SpotifyAlbum, tracks: [SpotifyTrack], nextTrackPageURL: URL?) {
        let raw = try JSONDecoder().decode(RawAlbum.self, from: data)
        guard let album = convertRawAlbum(raw) else {
            throw SpotifyError.decodingFailed("Missing album id or name")
        }

        var tracks: [SpotifyTrack] = []
        if let rawTracksPage = raw.tracks {
            tracks.reserveCapacity(rawTracksPage.items?.count ?? 0)
            for entry in rawTracksPage.items ?? [] {
                guard let rawTrack = entry.value,
                      let track = convertRawTrack(rawTrack, fallbackAlbum: album) else {
                    continue
                }
                tracks.append(track)
            }
            let nextURL = rawTracksPage.next.flatMap(URL.init(string:))
            return (album, tracks, nextURL)
        }
        return (album, tracks, nil)
    }

    public static func decodeAlbumTracksPage(from data: Data, album: SpotifyAlbum) throws -> Page<SpotifyTrack> {
        let raw = try JSONDecoder().decode(RawPage<FailableDecodable<RawTrack>>.self, from: data)
        var tracks: [SpotifyTrack] = []
        tracks.reserveCapacity(raw.items?.count ?? 0)

        for entry in raw.items ?? [] {
            guard let rawTrack = entry.value,
                  let track = convertRawTrack(rawTrack, fallbackAlbum: album) else {
                continue
            }
            tracks.append(track)
        }

        return Page(
            items: tracks,
            total: max(0, raw.total ?? tracks.count),
            limit: raw.limit ?? 50,
            offset: raw.offset ?? 0,
            nextURL: raw.next.flatMap(URL.init(string:))
        )
    }

    // MARK: - Internal Helpers

    private static func convertRawAlbum(_ raw: RawAlbum) -> SpotifyAlbum? {
        guard let id = raw.id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else {
            return nil
        }
        let rawName = raw.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = rawName.isEmpty ? "Untitled Album" : rawName

        let artistNames = raw.artists?.compactMap { artist -> String? in
            let trimmed = artist.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        } ?? []
        let joinedArtists = artistNames.isEmpty ? "Unknown Artist" : artistNames.joined(separator: ", ")
        let trackCount = max(0, raw.total_tracks ?? raw.tracks?.total ?? raw.tracks?.items?.count ?? 0)
        let spotifyURL = raw.external_urls?.spotify.flatMap(URL.init(string:))
            ?? URL(string: "https://open.spotify.com/album/\(id)")

        return SpotifyAlbum(
            id: id,
            uri: raw.uri ?? "spotify:album:\(id)",
            name: name,
            artist: joinedArtists,
            artists: artistNames.isEmpty ? [joinedArtists] : artistNames,
            releaseYear: parseReleaseYear(raw.release_date),
            trackCount: trackCount,
            imageURL: bestImageURL(from: raw.images),
            albumType: raw.album_type,
            spotifyURL: spotifyURL
        )
    }

    private static func convertRawTrack(_ raw: RawTrack, fallbackAlbum: SpotifyAlbum? = nil) -> SpotifyTrack? {
        if raw.is_local == true {
            return nil
        }

        // Skip podcast episodes or non-track items
        if let type = raw.type?.lowercased(), type != "track" {
            return nil
        }
        if raw.episode == true && raw.track != true {
            return nil
        }

        guard let id = raw.id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else {
            return nil
        }

        // Reject items mentioning episode URI
        if let uri = raw.uri, uri.hasPrefix("spotify:episode:") || uri.hasPrefix("spotify:local:") {
            return nil
        }

        guard let rawTitle = raw.name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawTitle.isEmpty,
              let durationMS = raw.duration_ms,
              durationMS > 0 else {
            return nil
        }

        // Podcast episode objects nested under `track` lack `artists`/`album` song structure
        guard let rawArtists = raw.artists else {
            return nil
        }

        let artistNames = rawArtists.compactMap { artist -> String? in
            let trimmed = artist.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        guard !artistNames.isEmpty else {
            return nil
        }

        let primaryArtist = artistNames[0]
        let joinedArtists = artistNames.joined(separator: ", ")

        let albumNameTrimmed = raw.album?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let albumName: String
        if !albumNameTrimmed.isEmpty {
            albumName = albumNameTrimmed
        } else if let fallbackAlbum {
            albumName = fallbackAlbum.name
        } else {
            albumName = "Unknown Album"
        }

        let rawAlbumID = raw.album?.id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let albumID = (rawAlbumID?.isEmpty == false) ? rawAlbumID : fallbackAlbum?.id

        let albumArtists = raw.album?.artists?.compactMap { artist -> String? in
            let trimmed = artist.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        } ?? []
        let albumArtist: String
        if !albumArtists.isEmpty {
            albumArtist = albumArtists.joined(separator: ", ")
        } else if let fallbackAlbum {
            albumArtist = fallbackAlbum.artist
        } else {
            albumArtist = primaryArtist
        }

        let releaseYear = parseReleaseYear(raw.album?.release_date) ?? fallbackAlbum?.releaseYear
        let isrc = raw.external_ids?.isrc?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedISRC = (isrc?.isEmpty == false) ? isrc : nil

        let uri = raw.uri ?? "spotify:track:\(id)"
        let spotifyURL = raw.external_urls?.spotify.flatMap(URL.init(string:))
            ?? URL(string: "https://open.spotify.com/track/\(id)")

        let trackNumber = max(1, raw.track_number ?? 1)
        let discNumber = max(1, raw.disc_number ?? 1)
        let trackCount: Int? = {
            if let total = raw.album?.total_tracks, total > 0 {
                return total
            }
            if let fallbackTotal = fallbackAlbum?.trackCount, fallbackTotal > 0 {
                return fallbackTotal
            }
            return nil
        }()

        return SpotifyTrack(
            id: id,
            uri: uri,
            title: rawTitle,
            artist: joinedArtists,
            primaryArtist: primaryArtist,
            artists: artistNames,
            album: albumName,
            albumID: albumID,
            albumArtist: albumArtist,
            trackNumber: trackNumber,
            trackCount: trackCount,
            discNumber: discNumber,
            releaseYear: releaseYear,
            durationMS: durationMS,
            isrc: normalizedISRC,
            albumArtURL: bestImageURL(from: raw.album?.images) ?? fallbackAlbum?.imageURL,
            spotifyURL: spotifyURL,
            explicit: raw.explicit ?? false
        )
    }

    static func parseReleaseYear(_ dateString: String?) -> Int? {
        guard let dateString else { return nil }
        let trimmed = dateString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return nil }
        let prefix = String(trimmed.prefix(4))
        guard let year = Int(prefix), (1000...2999).contains(year) else {
            return nil
        }
        return year
    }

    private static func bestImageURL(from images: [RawImage]?) -> URL? {
        guard let images, !images.isEmpty else { return nil }
        // Prefer medium-high resolution (~300-640px) or first valid URL
        let sorted = images.sorted { lhs, rhs in
            (lhs.width ?? 0) > (rhs.width ?? 0)
        }
        for image in sorted {
            if let urlStr = image.url, let url = URL(string: urlStr) {
                return url
            }
        }
        return nil
    }

    private static func sanitizedDescription(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Strip common HTML entity artifacts Spotify returns in curated playlist descriptions
        let cleaned = trimmed
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        return cleaned
    }
}

// MARK: - Private Wire Structs

private struct FailableDecodable<Base: Decodable>: Decodable {
    let value: Base?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self.value = nil
            return
        }
        self.value = try? container.decode(Base.self)
    }
}

private struct RawPage<T: Decodable>: Decodable {
    let items: [T]?
    let total: Int?
    let limit: Int?
    let offset: Int?
    let next: String?
}

private struct RawImage: Decodable {
    let url: String?
    let height: Int?
    let width: Int?
}

private struct RawUser: Decodable {
    let id: String
    let display_name: String?
    let email: String?
    let product: String?
    let images: [RawImage]?
}

private struct RawPlaylistOwner: Decodable {
    let id: String?
    let display_name: String?
}

private struct RawPlaylistTracksRef: Decodable {
    let href: String?
    let total: Int?
}

private struct RawPlaylist: Decodable {
    let id: String?
    let name: String?
    let description: String?
    let owner: RawPlaylistOwner?
    let tracks: RawPlaylistTracksRef?
    let items: RawPlaylistTracksRef?
    let images: [RawImage]?
    let snapshot_id: String?
}

private struct RawPlaylistTrackEnvelope: Decodable {
    let is_local: Bool?
    let track: RawTrack?
    let item: RawTrack?
}

private struct RawArtist: Decodable {
    let id: String?
    let name: String?
}

private struct RawSavedAlbumEnvelope: Decodable {
    let added_at: String?
    let album: RawAlbum?
}

private struct RawAlbum: Decodable {
    let id: String?
    let uri: String?
    let name: String?
    let album_type: String?
    let artists: [RawArtist]?
    let images: [RawImage]?
    let release_date: String?
    let total_tracks: Int?
    let external_urls: RawExternalURLs?
    let tracks: RawPage<FailableDecodable<RawTrack>>?
}

private struct RawExternalIDs: Decodable {
    let isrc: String?
}

private struct RawExternalURLs: Decodable {
    let spotify: String?
}

private struct RawTrack: Decodable {
    let id: String?
    let uri: String?
    let name: String?
    let type: String?
    let is_local: Bool?
    let episode: Bool?
    let track: Bool?
    let duration_ms: Int?
    let explicit: Bool?
    let track_number: Int?
    let disc_number: Int?
    let artists: [RawArtist]?
    let album: RawAlbum?
    let external_ids: RawExternalIDs?
    let external_urls: RawExternalURLs?
}
