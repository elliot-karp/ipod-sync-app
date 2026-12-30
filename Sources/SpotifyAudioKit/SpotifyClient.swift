import Darwin
import Foundation

// MARK: - Persisted Session Bundle (0600 Application Support JSON)

public struct SpotifySessionBundle: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var clientID: String
    public var cachedUser: SpotifyUser?

    public init(
        accessToken: String,
        refreshToken: String,
        expiresAt: Date,
        clientID: String,
        cachedUser: SpotifyUser? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.clientID = clientID
        self.cachedUser = cachedUser
    }

    public func isExpiredOrExpiringSoon(leewaySeconds: TimeInterval = 60, now: Date = Date()) -> Bool {
        now.addingTimeInterval(leewaySeconds) >= expiresAt
    }
}

// MARK: - Spotify Client Actor

public actor SpotifyClient {
    public static var defaultSessionFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("iPod Sync", isDirectory: true)
            .appendingPathComponent("spotify-session.json", isDirectory: false)
    }

    private let sessionFileURL: URL
    private let urlSession: URLSession
    private var session: SpotifySessionBundle?

    private static let apiBaseURL = URL(string: "https://api.spotify.com/v1")!
    private static let tokenEndpoint = URL(string: "https://accounts.spotify.com/api/token")!

    public init(sessionFileURL: URL? = nil, urlSession: URLSession = .shared) {
        self.sessionFileURL = sessionFileURL ?? Self.defaultSessionFileURL
        self.urlSession = urlSession
        self.session = Self.loadSessionFromDisk(at: self.sessionFileURL)
    }

    // MARK: - Public Session Lifecycle

    public var isSignedIn: Bool {
        guard let session else { return false }
        return !session.refreshToken.isEmpty
    }

    public var cachedUser: SpotifyUser? {
        session?.cachedUser
    }

    /// Restores a previously saved Spotify session from disk.
    /// Automatically refreshes the access token if expired or expiring within 60s.
    /// Returns `nil` only if there is no refresh token on disk or Spotify rejects the refresh token with 400/401.
    public func restoreSession() async -> SpotifyUser? {
        if session == nil {
            session = Self.loadSessionFromDisk(at: sessionFileURL)
        }
        guard let active = session, !active.refreshToken.isEmpty else {
            return nil
        }

        if active.isExpiredOrExpiringSoon(leewaySeconds: 60) {
            do {
                try await refreshAccessToken()
            } catch let error as SpotifyError {
                switch error {
                case .notAuthenticated, .authorizationDenied:
                    clearSession()
                    return nil
                case .httpError(let code, _) where code == 400 || code == 401:
                    clearSession()
                    return nil
                default:
                    // Offline or transient network error: return cached user so UI still shows signed-in state
                    return session?.cachedUser
                }
            } catch {
                return session?.cachedUser
            }
        }

        if let user = session?.cachedUser {
            return user
        }

        do {
            return try await currentUser()
        } catch let error as SpotifyError {
            if case .httpError(let code, _) = error, code == 401 {
                clearSession()
                return nil
            }
            return session?.cachedUser
        } catch {
            return session?.cachedUser
        }
    }

    /// Launches the OAuth 2.0 PKCE sign-in flow via system browser and loopback listener on `127.0.0.1:8888`.
    public func signIn() async throws -> SpotifyUser {
        let clientID = SpotifyPKCEAuth.resolveClientID()
        guard !clientID.isEmpty else {
            throw SpotifyError.missingClientID
        }

        let verifier = SpotifyPKCEAuth.generateCodeVerifier(length: 64)
        let challenge = SpotifyPKCEAuth.codeChallenge(for: verifier)
        let state = SpotifyPKCEAuth.generateState()

        let authorizeURL = try SpotifyPKCEAuth.buildAuthorizeURL(
            clientID: clientID,
            redirectURI: SpotifyEmbeddedConfig.redirectURI,
            codeChallenge: challenge,
            state: state
        )

        let callbackResult = try await LoopbackCallbackServer.listenForCallback(
            port: SpotifyEmbeddedConfig.callbackPort,
            expectedState: state,
            timeoutSeconds: 180,
            onListeningReady: {
                Task { @MainActor in
                    _ = SpotifyPKCEAuth.openInBrowser(authorizeURL)
                }
            }
        )

        let tokenResponse = try await exchangeCodeForTokens(
            code: callbackResult.code,
            codeVerifier: verifier,
            clientID: clientID
        )

        let expiresAt = Date().addingTimeInterval(TimeInterval(max(60, tokenResponse.expires_in)))
        let newBundle = SpotifySessionBundle(
            accessToken: tokenResponse.access_token,
            refreshToken: tokenResponse.refresh_token ?? "",
            expiresAt: expiresAt,
            clientID: clientID,
            cachedUser: nil
        )
        self.session = newBundle
        Self.saveSessionToDisk(newBundle, at: sessionFileURL)

        let user = try await currentUser()
        if var updated = self.session {
            updated.cachedUser = user
            self.session = updated
            Self.saveSessionToDisk(updated, at: sessionFileURL)
        }
        return user
    }

    /// Signs out and removes the persisted session file from disk.
    public func signOut() async {
        clearSession()
    }

    // MARK: - Public Web API Endpoints

    public func currentUser() async throws -> SpotifyUser {
        let data = try await authorizedGET(url: Self.apiBaseURL.appendingPathComponent("me"))
        do {
            let user = try SpotifyAPIParser.decodeUser(from: data)
            if var updated = self.session {
                updated.cachedUser = user
                self.session = updated
                Self.saveSessionToDisk(updated, at: sessionFileURL)
            }
            return user
        } catch {
            throw SpotifyError.decodingFailed(error.localizedDescription)
        }
    }

    /// Fetches the user's library starting with a synthetic `"Liked Songs"` playlist at index 0
    /// (`isLikedSongs: true`, total populated from `GET /v1/me/tracks?limit=1`), followed by all pages of
    /// `GET /v1/me/playlists?limit=50`.
    public func fetchPlaylists() async throws -> [SpotifyPlaylist] {
        var likedTotal = 0
        do {
            var likedComponents = URLComponents(
                url: Self.apiBaseURL.appendingPathComponent("me/tracks"),
                resolvingAgainstBaseURL: false
            )!
            likedComponents.queryItems = [URLQueryItem(name: "limit", value: "1")]
            let likedData = try await authorizedGET(url: likedComponents.url!)
            let page = try SpotifyAPIParser.decodeTracksPage(from: likedData)
            likedTotal = page.total
        } catch let err as SpotifyError {
            // Re-throw fatal auth/permission issues; otherwise gracefully default liked count to 0
            switch err {
            case .notAuthenticated, .devModeUserNotRegistered:
                throw err
            default:
                likedTotal = 0
            }
        }

        let ownerName = session?.cachedUser?.displayName ?? "You"
        var allPlaylists: [SpotifyPlaylist] = [
            SpotifyPlaylist.likedSongs(trackCount: likedTotal, ownerName: ownerName)
        ]

        var seenIDs: Set<String> = [SpotifyPlaylist.likedSongsID]
        var nextURL: URL? = {
            var comps = URLComponents(
                url: Self.apiBaseURL.appendingPathComponent("me/playlists"),
                resolvingAgainstBaseURL: false
            )!
            comps.queryItems = [
                URLQueryItem(name: "limit", value: "50"),
                URLQueryItem(name: "offset", value: "0")
            ]
            return comps.url
        }()

        while let pageURL = nextURL {
            try Task.checkCancellation()
            let data = try await authorizedGET(url: pageURL)
            let page: SpotifyAPIParser.Page<SpotifyPlaylist>
            do {
                page = try SpotifyAPIParser.decodePlaylistsPage(from: data)
            } catch {
                throw SpotifyError.decodingFailed(error.localizedDescription)
            }

            for playlist in page.items where seenIDs.insert(playlist.id).inserted {
                allPlaylists.append(playlist)
            }
            nextURL = page.nextURL
        }

        return allPlaylists
    }

    /// Fetches all of the user's saved albums from `GET /v1/me/albums?limit=50` (covered by `user-library-read`).
    public func fetchSavedAlbums() async throws -> [SpotifyAlbum] {
        var allAlbums: [SpotifyAlbum] = []
        var seenIDs: Set<String> = []
        var nextURL: URL? = {
            var comps = URLComponents(
                url: Self.apiBaseURL.appendingPathComponent("me/albums"),
                resolvingAgainstBaseURL: false
            )!
            comps.queryItems = [
                URLQueryItem(name: "limit", value: "50"),
                URLQueryItem(name: "offset", value: "0")
            ]
            return comps.url
        }()

        while let pageURL = nextURL {
            try Task.checkCancellation()
            let data = try await authorizedGET(url: pageURL)
            let page: SpotifyAPIParser.Page<SpotifyAlbum>
            do {
                page = try SpotifyAPIParser.decodeSavedAlbumsPage(from: data)
            } catch {
                throw SpotifyError.decodingFailed(error.localizedDescription)
            }

            for album in page.items where seenIDs.insert(album.id).inserted {
                allAlbums.append(album)
            }
            nextURL = page.nextURL
        }

        return allAlbums
    }

    /// Fetches a full album object AND all of its tracks from `GET /v1/albums/{id}` (plus any remaining pages if >50 tracks).
    public func fetchAlbumWithTracks(id: String) async throws -> (album: SpotifyAlbum, tracks: [SpotifyTrack]) {
        let encodedID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let url = Self.apiBaseURL
            .appendingPathComponent("albums")
            .appendingPathComponent(encodedID)

        let data = try await authorizedGET(url: url)
        let decoded: (album: SpotifyAlbum, tracks: [SpotifyTrack], nextTrackPageURL: URL?)
        do {
            decoded = try SpotifyAPIParser.decodeAlbumDetail(from: data)
        } catch {
            throw SpotifyError.decodingFailed(error.localizedDescription)
        }

        var tracks = decoded.tracks
        var cursor = decoded.nextTrackPageURL
        while let pageURL = cursor {
            try Task.checkCancellation()
            let pageData = try await authorizedGET(url: pageURL)
            let page: SpotifyAPIParser.Page<SpotifyTrack>
            do {
                page = try SpotifyAPIParser.decodeAlbumTracksPage(from: pageData, album: decoded.album)
            } catch {
                throw SpotifyError.decodingFailed(error.localizedDescription)
            }
            tracks.append(contentsOf: page.items)
            cursor = page.nextURL
        }

        return (decoded.album, tracks)
    }

    /// Fetches all tracks for a given `SpotifyAlbum` from `GET /v1/albums/{id}/tracks?limit=50`.
    public func fetchTracks(for album: SpotifyAlbum) async throws -> [SpotifyTrack] {
        let encodedID = album.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? album.id
        var comps = URLComponents(
            url: Self.apiBaseURL
                .appendingPathComponent("albums")
                .appendingPathComponent(encodedID)
                .appendingPathComponent("tracks"),
            resolvingAgainstBaseURL: false
        )!
        comps.queryItems = [
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "offset", value: "0")
        ]

        var tracks: [SpotifyTrack] = []
        var cursor: URL? = comps.url
        while let pageURL = cursor {
            try Task.checkCancellation()
            let data = try await authorizedGET(url: pageURL)
            let page: SpotifyAPIParser.Page<SpotifyTrack>
            do {
                page = try SpotifyAPIParser.decodeAlbumTracksPage(from: data, album: album)
            } catch {
                throw SpotifyError.decodingFailed(error.localizedDescription)
            }
            tracks.append(contentsOf: page.items)
            cursor = page.nextURL
        }
        return tracks
    }

    /// Fetches all tracks in a playlist (or Liked Songs when `playlist.isLikedSongs == true`),
    /// reporting `(loadedCount, totalCount)` via `onProgress`.
    public func fetchTracks(
        for playlist: SpotifyPlaylist,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> [SpotifyTrack] {
        let batch = try await fetchTrackBatch(for: playlist, nextPageURL: nil, maxTracksToLoad: .max, onProgress: onProgress)
        return batch.tracks
    }

    /// Fetches up to `maxTracksToLoad` tracks starting from `nextPageURL` (or offset 0 when `nil`),
    /// returning the loaded chunk, the updated `totalCount`, and the cursor URL for the next page (if more remain).
    /// This powers instant 100-track initial rendering and infinite scroll on large 5,000+ song libraries!
    public func fetchTrackBatch(
        for playlist: SpotifyPlaylist,
        nextPageURL: URL? = nil,
        maxTracksToLoad: Int = 100,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> (tracks: [SpotifyTrack], totalCount: Int, nextPageURL: URL?) {
        var cursorURL: URL? = nextPageURL ?? initialTracksPageURL(for: playlist)
        var tracks: [SpotifyTrack] = []
        var reportedTotal = max(0, playlist.trackCount)

        while let pageURL = cursorURL, tracks.count < maxTracksToLoad {
            try Task.checkCancellation()
            let data = try await authorizedGET(url: pageURL)
            let page: SpotifyAPIParser.Page<SpotifyTrack>
            do {
                page = try SpotifyAPIParser.decodeTracksPage(from: data)
            } catch {
                throw SpotifyError.decodingFailed(error.localizedDescription)
            }

            reportedTotal = max(page.total, tracks.count + page.items.count)
            tracks.append(contentsOf: page.items)
            onProgress?(tracks.count, reportedTotal)
            cursorURL = page.nextURL
        }

        return (tracks, reportedTotal, cursorURL)
    }

    private func initialTracksPageURL(for playlist: SpotifyPlaylist) -> URL? {
        if playlist.isLikedSongs || playlist.id == SpotifyPlaylist.likedSongsID {
            var comps = URLComponents(
                url: Self.apiBaseURL.appendingPathComponent("me/tracks"),
                resolvingAgainstBaseURL: false
            )!
            comps.queryItems = [
                URLQueryItem(name: "limit", value: "50"),
                URLQueryItem(name: "offset", value: "0")
            ]
            return comps.url
        } else {
            let encodedID = playlist.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? playlist.id
            let base = Self.apiBaseURL
                .appendingPathComponent("playlists")
                .appendingPathComponent(encodedID)
                .appendingPathComponent("tracks")
            var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)!
            comps.queryItems = [
                URLQueryItem(name: "limit", value: "100"),
                URLQueryItem(name: "offset", value: "0")
            ]
            return comps.url
        }
    }

    // MARK: - Internal Authorized HTTP & Token Refresh

    private func validAccessToken() async throws -> String {
        guard let current = session else {
            throw SpotifyError.notAuthenticated
        }
        if current.isExpiredOrExpiringSoon(leewaySeconds: 60), !current.refreshToken.isEmpty {
            try await refreshAccessToken()
        }
        guard let refreshed = session, !refreshed.accessToken.isEmpty else {
            throw SpotifyError.notAuthenticated
        }
        return refreshed.accessToken
    }

    private func authorizedGET(url: URL) async throws -> Data {
        var didRefreshAfter401 = false
        var rateLimitRetries = 0
        let maxRateLimitRetries = 4

        while true {
            try Task.checkCancellation()
            let token = try await validAccessToken()

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 30

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await urlSession.data(for: request)
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                throw CancellationError()
            } catch {
                throw SpotifyError.networkFailure(error.localizedDescription)
            }

            guard let http = response as? HTTPURLResponse else {
                throw SpotifyError.networkFailure("Invalid non-HTTP response from Spotify")
            }

            switch http.statusCode {
            case 200...299:
                return data

            case 401:
                if !didRefreshAfter401, let refreshToken = session?.refreshToken, !refreshToken.isEmpty {
                    didRefreshAfter401 = true
                    try await refreshAccessToken()
                    continue
                }
                clearSession()
                throw SpotifyError.notAuthenticated

            case 403:
                let bodyText = Self.extractAPIErrorMessage(from: data)
                let lower = bodyText.lowercased()
                if lower.contains("user not registered")
                    || lower.contains("developer dashboard")
                    || lower.contains("check settings")
                    || bodyText.isEmpty
                    || !lower.contains("premium required") {
                    throw SpotifyError.devModeUserNotRegistered
                }
                throw SpotifyError.httpError(statusCode: 403, message: bodyText)

            case 429:
                let retryAfterHeader = http.value(forHTTPHeaderField: "Retry-After")
                let retrySeconds = min(max(Int(retryAfterHeader ?? "") ?? 2, 1), 30)
                if rateLimitRetries < maxRateLimitRetries {
                    rateLimitRetries += 1
                    try await Task.sleep(nanoseconds: UInt64(retrySeconds) * 1_000_000_000)
                    continue
                }
                throw SpotifyError.rateLimited(retryAfterSeconds: retrySeconds)

            default:
                let message = Self.extractAPIErrorMessage(from: data)
                throw SpotifyError.httpError(
                    statusCode: http.statusCode,
                    message: message.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: http.statusCode) : message
                )
            }
        }
    }

    private struct TokenEndpointResponse: Decodable {
        let access_token: String
        let token_type: String?
        let scope: String?
        let expires_in: Int
        let refresh_token: String?
    }

    private func exchangeCodeForTokens(
        code: String,
        codeVerifier: String,
        clientID: String
    ) async throws -> TokenEndpointResponse {
        let params: [(String, String)] = [
            ("client_id", clientID),
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", SpotifyEmbeddedConfig.redirectURI),
            ("code_verifier", codeVerifier)
        ]
        return try await postTokenRequest(params: params)
    }

    private func refreshAccessToken() async throws {
        guard let current = session, !current.refreshToken.isEmpty else {
            throw SpotifyError.notAuthenticated
        }
        let clientID = current.clientID.isEmpty ? SpotifyPKCEAuth.resolveClientID() : current.clientID
        guard !clientID.isEmpty else {
            throw SpotifyError.missingClientID
        }

        let params: [(String, String)] = [
            ("client_id", clientID),
            ("grant_type", "refresh_token"),
            ("refresh_token", current.refreshToken)
        ]

        let tokenResponse = try await postTokenRequest(params: params)
        let expiresAt = Date().addingTimeInterval(TimeInterval(max(60, tokenResponse.expires_in)))
        let updated = SpotifySessionBundle(
            accessToken: tokenResponse.access_token,
            refreshToken: tokenResponse.refresh_token ?? current.refreshToken,
            expiresAt: expiresAt,
            clientID: clientID,
            cachedUser: current.cachedUser
        )
        self.session = updated
        Self.saveSessionToDisk(updated, at: sessionFileURL)
    }

    private func postTokenRequest(params: [(String, String)]) async throws -> TokenEndpointResponse {
        var request = URLRequest(url: Self.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30
        request.httpBody = Self.formURLEncodedBody(params)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw CancellationError()
        } catch {
            throw SpotifyError.networkFailure(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw SpotifyError.networkFailure("Invalid token response")
        }

        guard (200...299).contains(http.statusCode) else {
            let msg = Self.extractAPIErrorMessage(from: data)
            if http.statusCode == 400 || http.statusCode == 401 {
                throw SpotifyError.httpError(
                    statusCode: http.statusCode,
                    message: msg.isEmpty ? "Invalid or expired Spotify authorization" : msg
                )
            }
            throw SpotifyError.httpError(statusCode: http.statusCode, message: msg)
        }

        do {
            return try JSONDecoder().decode(TokenEndpointResponse.self, from: data)
        } catch {
            throw SpotifyError.decodingFailed(error.localizedDescription)
        }
    }

    private static func formURLEncodedBody(_ params: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = params.map { key, value -> String in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }

    private static func extractAPIErrorMessage(from data: Data) -> String {
        guard !data.isEmpty else { return "" }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errDict = json["error"] as? [String: Any],
               let msg = errDict["message"] as? String {
                return msg
            }
            if let errDesc = json["error_description"] as? String {
                return errDesc
            }
            if let errStr = json["error"] as? String {
                return errStr
            }
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: - 0600 Session File Persistence

    private func clearSession() {
        self.session = nil
        try? FileManager.default.removeItem(at: sessionFileURL)
    }

    static func loadSessionFromDisk(at url: URL) -> SpotifySessionBundle? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SpotifySessionBundle.self, from: data)
    }

    static func saveSessionToDisk(_ bundle: SpotifySessionBundle, at url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [
            .posixPermissions: NSNumber(value: Int16(0o700))
        ])

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(bundle) else { return }

        let tempURL = dir.appendingPathComponent(".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
        do {
            try data.write(to: tempURL, options: .atomic)
            _ = Darwin.chmod(tempURL.path, mode_t(0o600))
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: url)
            }
            _ = Darwin.chmod(url.path, mode_t(0o600))
        } catch {
            try? fm.removeItem(at: tempURL)
        }
    }
}
