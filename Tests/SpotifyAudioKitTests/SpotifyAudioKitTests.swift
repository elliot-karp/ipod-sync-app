import AVFoundation
import Foundation
import XCTest
@testable import SpotifyAudioKit

final class SpotifyAudioKitTests: XCTestCase {

    // MARK: - 1. PKCE S256 & Client ID Resolution Tests

    func testPKCECodeVerifierLengthAndCharset() {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let verifier = SpotifyPKCEAuth.generateCodeVerifier()
        XCTAssertEqual(verifier.count, 64)
        XCTAssertTrue(verifier.unicodeScalars.allSatisfy { allowed.contains($0) })

        let verifier2 = SpotifyPKCEAuth.generateCodeVerifier()
        XCTAssertNotEqual(verifier, verifier2, "Consecutive PKCE verifiers must be cryptographically random")
    }

    func testPKCERFC7636ExactS256TestVector() {
        // RFC 7636 Appendix B test vector
        let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        let computed = SpotifyPKCEAuth.codeChallenge(for: rfcVerifier)
        XCTAssertEqual(computed, expectedChallenge)
        XCTAssertFalse(computed.contains("="), "Base64URL PKCE challenge must strip '=' padding")
        XCTAssertFalse(computed.contains("+"))
        XCTAssertFalse(computed.contains("/"))
    }

    func testClientIDResolutionOrderAndAuthorizeURL() throws {
        let suiteName = "com.elliot.ipodsync.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        // 1. Fallback to embedded Client ID (populated locally via Info.plist / .spotify-client-id, or "" on fresh clone)
        XCTAssertEqual(
            SpotifyPKCEAuth.resolveClientID(userDefaults: defaults, environment: [:]),
            SpotifyEmbeddedConfig.defaultClientID
        )

        // 2. Environment variable overrides embedded
        XCTAssertEqual(
            SpotifyPKCEAuth.resolveClientID(
                userDefaults: defaults,
                environment: ["SPOTIFY_CLIENT_ID": "  env_client_id_123  "]
            ),
            "env_client_id_123"
        )

        // 3. Non-empty UserDefaults custom Client ID overrides both
        defaults.set("custom_override_id_456", forKey: SpotifyPKCEAuth.customClientIDDefaultsKey)
        XCTAssertEqual(
            SpotifyPKCEAuth.resolveClientID(
                userDefaults: defaults,
                environment: ["SPOTIFY_CLIENT_ID": "env_client_id_123"]
            ),
            "custom_override_id_456"
        )

        // Blank custom override falls through to env
        defaults.set("   ", forKey: SpotifyPKCEAuth.customClientIDDefaultsKey)
        XCTAssertEqual(
            SpotifyPKCEAuth.resolveClientID(
                userDefaults: defaults,
                environment: ["SPOTIFY_CLIENT_ID": "env_client_id_123"]
            ),
            "env_client_id_123"
        )

        let url = try SpotifyPKCEAuth.buildAuthorizeURL(
            clientID: "test_client",
            codeChallenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
            state: "xyz_state"
        )
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["client_id"], "test_client")
        XCTAssertEqual(q["redirect_uri"], "http://127.0.0.1:8888/callback")
        XCTAssertEqual(q["code_challenge_method"], "S256")
        XCTAssertEqual(q["state"], "xyz_state")
        XCTAssertTrue(q["scope"]?.contains("playlist-read-private") == true)
        XCTAssertTrue(q["scope"]?.contains("user-library-read") == true)
    }

    func testLoopbackCallbackListenerHandlesAuthorizeCode() async throws {
        let testPort: UInt16 = UInt16.random(in: 24000...38000)
        let expectedState = "state-\(UUID().uuidString)"

        let listenerTask = Task {
            try await LoopbackCallbackServer.listenForCallback(
                port: testPort,
                expectedState: expectedState,
                timeoutSeconds: 10
            )
        }

        // Give socket a moment to bind & listen
        try await Task.sleep(nanoseconds: 80_000_000)

        let callbackURL = URL(string: "http://127.0.0.1:\(testPort)/callback?code=auth_code_987&state=\(expectedState)")!
        let (htmlData, response) = try await URLSession.shared.data(from: callbackURL)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        let html = String(data: htmlData, encoding: .utf8) ?? ""
        XCTAssertTrue(html.contains("Connected to iPod Sync"))

        let result = try await listenerTask.value
        XCTAssertEqual(result.code, "auth_code_987")
        XCTAssertEqual(result.state, expectedState)
    }

    // MARK: - 2. Spotify JSON Decoding Resilience Tests

    func testDecodeUserAndPlaylistsPage() throws {
        let userJSON = """
        {
          "id": "sister_ipod",
          "display_name": "Sister",
          "email": "sister@example.com",
          "product": "premium",
          "images": [
            { "url": "https://i.scdn.co/image/small", "width": 64, "height": 64 },
            { "url": "https://i.scdn.co/image/large", "width": 300, "height": 300 }
          ]
        }
        """.data(using: .utf8)!

        let user = try SpotifyAPIParser.decodeUser(from: userJSON)
        XCTAssertEqual(user.id, "sister_ipod")
        XCTAssertEqual(user.displayName, "Sister")
        XCTAssertEqual(user.product, "premium")
        XCTAssertEqual(user.avatarURL?.absoluteString, "https://i.scdn.co/image/large")

        let playlistsJSON = """
        {
          "href": "https://api.spotify.com/v1/me/playlists?offset=0&limit=50",
          "items": [
            null,
            {
              "id": "37i9dQZF1DXcBWIGoYBM5M",
              "name": "Road Trip &amp; Classics",
              "description": "2000s hits &amp; deep cuts",
              "owner": { "id": "sister_ipod", "display_name": "Sister" },
              "tracks": { "href": "https://api.spotify.com/v1/playlists/37i9dQZF1DXcBWIGoYBM5M/tracks", "total": 42 },
              "images": [{ "url": "https://i.scdn.co/image/cover1", "width": 640, "height": 640 }],
              "snapshot_id": "MTY5ODc2"
            },
            {
              "id": "2026_items_field_pl",
              "name": "New Format Playlist",
              "owner": { "id": "spotify" },
              "items": { "total": 19 }
            }
          ],
          "limit": 50,
          "next": null,
          "offset": 0,
          "total": 2
        }
        """.data(using: .utf8)!

        let page = try SpotifyAPIParser.decodePlaylistsPage(from: playlistsJSON)
        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.items[0].id, "37i9dQZF1DXcBWIGoYBM5M")
        XCTAssertEqual(page.items[0].name, "Road Trip &amp; Classics")
        XCTAssertEqual(page.items[0].descriptionText, "2000s hits & deep cuts")
        XCTAssertEqual(page.items[0].ownerName, "Sister")
        XCTAssertEqual(page.items[0].trackCount, 42)
        XCTAssertFalse(page.items[0].isLikedSongs)
        XCTAssertEqual(page.items[0].snapshotID, "MTY5ODc2")

        // Verify fallback `items.total` and `owner.id`
        XCTAssertEqual(page.items[1].trackCount, 19)
        XCTAssertEqual(page.items[1].ownerName, "spotify")
    }

    func testDecodePlaylistAndLikedTracksResilience() throws {
        // Includes:
        // 1. Standard `/v1/me/tracks` / `/v1/playlists/{id}/tracks` item under `"track"` with ISRC + full date
        // 2. 2025/2026 Spotify format nested under `"item"` with year-only `release_date`
        // 3. `track: null` (deleted/unavailable song) -> skipped
        // 4. Local-only track (`is_local: true`, `id: null`) -> skipped
        // 5. Podcast episode object (`type: "episode"`) -> skipped
        // 6. Malformed podcast object lacking `artists` -> skipped
        let tracksJSON = """
        {
          "items": [
            {
              "added_at": "2026-01-12T10:00:00Z",
              "is_local": false,
              "track": {
                "id": "3n3Ppam7vgaVa1iaRUc9Lp",
                "uri": "spotify:track:3n3Ppam7vgaVa1iaRUc9Lp",
                "name": "Mr. Brightside",
                "type": "track",
                "duration_ms": 222973,
                "explicit": false,
                "track_number": 2,
                "disc_number": 1,
                "artists": [
                  { "id": "0C0XlULifJtAgn6ZNCW2eu", "name": "The Killers" }
                ],
                "album": {
                  "id": "4piJq7R3gjUOxnYs6lDCTg",
                  "name": "Hot Fuss",
                  "release_date": "2004-06-15",
                  "total_tracks": 11,
                  "artists": [{ "name": "The Killers" }],
                  "images": [{ "url": "https://i.scdn.co/image/hotfuss", "width": 640, "height": 640 }]
                },
                "external_ids": { "isrc": "USIR20400274" },
                "external_urls": { "spotify": "https://open.spotify.com/track/3n3Ppam7vgaVa1iaRUc9Lp" }
              }
            },
            {
              "added_at": "2026-02-01T08:00:00Z",
              "item": {
                "id": "0VjIjW4GlUZAMYd2vXMi3b",
                "uri": "spotify:track:0VjIjW4GlUZAMYd2vXMi3b",
                "name": "Get Lucky",
                "type": "track",
                "duration_ms": 248413,
                "explicit": true,
                "track_number": 8,
                "disc_number": 1,
                "artists": [
                  { "name": "Daft Punk" },
                  { "name": "Pharrell Williams" },
                  { "name": "Nile Rodgers" }
                ],
                "album": {
                  "name": "Random Access Memories",
                  "release_date": "2013",
                  "total_tracks": 13,
                  "artists": [{ "name": "Daft Punk" }]
                },
                "external_ids": { "isrc": "USQX91300108" }
              }
            },
            {
              "added_at": "2026-02-02T00:00:00Z",
              "track": null
            },
            {
              "is_local": true,
              "track": {
                "id": null,
                "uri": "spotify:local:Demo::My+Demo:180",
                "name": "My Demo",
                "is_local": true,
                "duration_ms": 180000,
                "artists": [{ "name": "Demo" }],
                "album": { "name": "Local" }
              }
            },
            {
              "track": {
                "id": "ep_dateline_1",
                "uri": "spotify:episode:ep_dateline_1",
                "name": "Dateline: The Mystery on Oak Street",
                "type": "episode",
                "episode": true,
                "duration_ms": 2840000
              }
            },
            {
              "track": {
                "id": "ep_no_type_field",
                "name": "Podcast Without Artists Array",
                "duration_ms": 1800000
              }
            }
          ],
          "limit": 50,
          "offset": 0,
          "total": 6,
          "next": null
        }
        """.data(using: .utf8)!

        let page = try SpotifyAPIParser.decodeTracksPage(from: tracksJSON)
        XCTAssertEqual(page.items.count, 2, "Should decode valid 'track' and 'item' songs while skipping null/local/episodes")

        let first = page.items[0]
        XCTAssertEqual(first.id, "3n3Ppam7vgaVa1iaRUc9Lp")
        XCTAssertEqual(first.title, "Mr. Brightside")
        XCTAssertEqual(first.artist, "The Killers")
        XCTAssertEqual(first.primaryArtist, "The Killers")
        XCTAssertEqual(first.album, "Hot Fuss")
        XCTAssertEqual(first.releaseYear, 2004)
        XCTAssertEqual(first.trackNumber, 2)
        XCTAssertEqual(first.trackCount, 11)
        XCTAssertEqual(first.isrc, "USIR20400274")
        XCTAssertEqual(first.durationFormatted, "3:43")
        XCTAssertFalse(first.explicit)

        let second = page.items[1]
        XCTAssertEqual(second.id, "0VjIjW4GlUZAMYd2vXMi3b")
        XCTAssertEqual(second.artist, "Daft Punk, Pharrell Williams, Nile Rodgers")
        XCTAssertEqual(second.primaryArtist, "Daft Punk")
        XCTAssertEqual(second.albumArtist, "Daft Punk")
        XCTAssertEqual(second.releaseYear, 2013)
        XCTAssertEqual(second.isrc, "USQX91300108")
        XCTAssertEqual(second.durationFormatted, "4:08")
        XCTAssertTrue(second.explicit)
    }

    func testSessionPersistence0600AndSpotifyClientMockedPaginationAnd403() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spotifykit-session-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let sessionFile = tempDir.appendingPathComponent("spotify-session.json")

        let initialSession = SpotifySessionBundle(
            accessToken: "expired_token",
            refreshToken: "valid_refresh_token",
            expiresAt: Date().addingTimeInterval(-300),
            clientID: "mock_client_id",
            cachedUser: SpotifyUser(id: "u1", displayName: "Sister")
        )
        SpotifyClient.saveSessionToDisk(initialSession, at: sessionFile)

        // Verify POSIX 0600 permissions (no group/other read bits)
        let attrs = try FileManager.default.attributesOfItem(atPath: sessionFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perms & 0o777, 0o600)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSpotifyURLProtocol.self]
        let mockSession = URLSession(configuration: config)

        MockSpotifyURLProtocol.requestHandler = { request in
            let url = request.url!
            if url.host == "accounts.spotify.com" && url.path == "/api/token" {
                let json = """
                {"access_token":"fresh_token_123","token_type":"Bearer","expires_in":3600,"refresh_token":"valid_refresh_token"}
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fresh_token_123")

            if url.path == "/v1/me/tracks" {
                let json = """
                {"items":[],"total":128,"limit":1,"offset":0,"next":null}
                """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
            }
            if url.path == "/v1/me/playlists" {
                let offset = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "offset" })?.value ?? "0"
                if offset == "0" {
                    let json = """
                    {"items":[{"id":"pl1","name":"Chill Mix","owner":{"display_name":"Sister"},"tracks":{"total":12}}],"total":2,"limit":1,"offset":0,"next":"https://api.spotify.com/v1/me/playlists?offset=1&limit=1"}
                    """
                    return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
                } else {
                    let json = """
                    {"items":[{"id":"pl2","name":"Gym Beats","owner":{"display_name":"Sister"},"tracks":{"total":25}}],"total":2,"limit":1,"offset":1,"next":null}
                    """
                    return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
                }
            }
            if url.path == "/v1/me" {
                return (
                    HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!,
                    Data("Check settings on developer.spotify.com/dashboard, the user may not be registered.".utf8)
                )
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let client = SpotifyClient(sessionFileURL: sessionFile, urlSession: mockSession)
        let restoredUser = await client.restoreSession()
        XCTAssertEqual(restoredUser?.displayName, "Sister")

        let playlists = try await client.fetchPlaylists()
        XCTAssertEqual(playlists.count, 3)
        XCTAssertTrue(playlists[0].isLikedSongs)
        XCTAssertEqual(playlists[0].id, SpotifyPlaylist.likedSongsID)
        XCTAssertEqual(playlists[0].name, "Liked Songs")
        XCTAssertEqual(playlists[0].trackCount, 128)
        XCTAssertEqual(playlists[1].id, "pl1")
        XCTAssertEqual(playlists[2].id, "pl2")

        // Verify friendly Dev Mode 403 error message mentioning User Management in Developer Dashboard
        do {
            _ = try await client.currentUser()
            XCTFail("Expected 403 devModeUserNotRegistered error")
        } catch let error as SpotifyError {
            XCTAssertEqual(error, .devModeUserNotRegistered)
            XCTAssertTrue(
                error.localizedDescription.contains("User Management in the Spotify Developer Dashboard"),
                "Unexpected error description: \(error.localizedDescription)"
            )
        }
    }

    func testFetchTrackBatchLoads100AtATimeWithNextPageCursor() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spotifykit-batch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let sessionFile = tempDir.appendingPathComponent("spotify-session.json")

        let activeSession = SpotifySessionBundle(
            accessToken: "valid_token",
            refreshToken: "valid_refresh",
            expiresAt: Date().addingTimeInterval(3600),
            clientID: "mock_client_id",
            cachedUser: SpotifyUser(id: "u1", displayName: "Elliot")
        )
        SpotifyClient.saveSessionToDisk(activeSession, at: sessionFile)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSpotifyURLProtocol.self]
        let mockSession = URLSession(configuration: config)

        func makeItemsJSON(start: Int, count: Int) -> String {
            (start..<(start + count)).map { i in
                """
                {"track":{"id":"trk_\(i)","uri":"spotify:track:trk_\(i)","name":"Song \(i)","type":"track","duration_ms":200000,"artists":[{"name":"Artist"}],"album":{"name":"Album"}}}
                """
            }.joined(separator: ",")
        }

        var requestedOffsets: [Int] = []
        MockSpotifyURLProtocol.requestHandler = { request in
            let url = request.url!
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            let offset = Int(comps.queryItems?.first(where: { $0.name == "offset" })?.value ?? "0") ?? 0
            requestedOffsets.append(offset)
            let nextOffset = offset + 50
            let nextField = nextOffset < 150 ? "\"https://api.spotify.com/v1/me/tracks?offset=\(nextOffset)&limit=50\"" : "null"
            let json = """
            {"items":[\(makeItemsJSON(start: offset, count: 50))],"total":5400,"limit":50,"offset":\(offset),"next":\(nextField)}
            """
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
        }

        let client = SpotifyClient(sessionFileURL: sessionFile, urlSession: mockSession)
        let liked = SpotifyPlaylist.likedSongs(trackCount: 5400, ownerName: "Elliot")

        // First batch should stop right at 100 songs (2 pages of 50) and return the offset=100 cursor
        let firstBatch = try await client.fetchTrackBatch(for: liked, nextPageURL: nil, maxTracksToLoad: 100)
        XCTAssertEqual(firstBatch.tracks.count, 100)
        XCTAssertEqual(firstBatch.totalCount, 5400)
        XCTAssertEqual(requestedOffsets, [0, 50])
        let cursor = try XCTUnwrap(firstBatch.nextPageURL)

        // Scrolling down loads the next batch from offset=100
        let secondBatch = try await client.fetchTrackBatch(for: liked, nextPageURL: cursor, maxTracksToLoad: 100)
        XCTAssertEqual(secondBatch.tracks.count, 50)
        XCTAssertNil(secondBatch.nextPageURL)
        XCTAssertEqual(requestedOffsets, [0, 50, 100])
    }

    // MARK: - 3. YouTube Candidate Scoring Tests

    func testYouTubeCandidateScoringPrefersTopicAndOfficialAudioAndPenalizesUnwantedModifiers() {
        let studioTrack = SpotifyTrack(
            id: "t1",
            uri: "spotify:track:t1",
            title: "Dreams",
            artist: "Fleetwood Mac",
            primaryArtist: "Fleetwood Mac",
            artists: ["Fleetwood Mac"],
            album: "Rumours",
            durationMS: 257_000 // 4:17
        )

        let topicCandidate = YouTubeSearchCandidate(
            id: "vid_topic",
            title: "Dreams",
            channel: "Fleetwood Mac - Topic",
            durationSeconds: 258
        )
        let officialAudioCandidate = YouTubeSearchCandidate(
            id: "vid_official",
            title: "Fleetwood Mac - Dreams (Official Audio)",
            channel: "Fleetwood Mac",
            durationSeconds: 257
        )
        let liveCandidate = YouTubeSearchCandidate(
            id: "vid_live",
            title: "Fleetwood Mac - Dreams (Live at The Forum 1977)",
            channel: "Fleetwood Mac",
            durationSeconds: 262
        )
        let slowedReverbCandidate = YouTubeSearchCandidate(
            id: "vid_slowed",
            title: "Fleetwood Mac - Dreams (Slowed + Reverb)",
            channel: "Vibes",
            durationSeconds: 275
        )
        let karaokeCandidate = YouTubeSearchCandidate(
            id: "vid_karaoke",
            title: "Dreams - Fleetwood Mac (Karaoke Instrumental Version)",
            channel: "Sing King Karaoke",
            durationSeconds: 257
        )
        let hourLoopCandidate = YouTubeSearchCandidate(
            id: "vid_1hr",
            title: "Fleetwood Mac - Dreams (Official Audio) 1 Hour Loop",
            channel: "Loops",
            durationSeconds: 3600
        )

        // Duration mismatch (> max(22s, 20%)) must be completely rejected (`nil`)
        XCTAssertNil(YouTubeAudioDownloader.scoreCandidate(hourLoopCandidate, for: studioTrack))

        let topicScore = try! XCTUnwrap(YouTubeAudioDownloader.scoreCandidate(topicCandidate, for: studioTrack))
        let officialScore = try! XCTUnwrap(YouTubeAudioDownloader.scoreCandidate(officialAudioCandidate, for: studioTrack))
        let liveScore = try! XCTUnwrap(YouTubeAudioDownloader.scoreCandidate(liveCandidate, for: studioTrack))
        let slowedScore = try! XCTUnwrap(YouTubeAudioDownloader.scoreCandidate(slowedReverbCandidate, for: studioTrack))
        let karaokeScore = try! XCTUnwrap(YouTubeAudioDownloader.scoreCandidate(karaokeCandidate, for: studioTrack))

        XCTAssertGreaterThan(topicScore, liveScore + 40)
        XCTAssertGreaterThan(officialScore, liveScore + 40)
        XCTAssertGreaterThan(officialScore, slowedScore + 80)
        XCTAssertGreaterThan(officialScore, karaokeScore + 80)

        let winner = YouTubeAudioDownloader.selectBestCandidate(
            from: [liveCandidate, slowedReverbCandidate, karaokeCandidate, hourLoopCandidate, officialAudioCandidate, topicCandidate],
            for: studioTrack
        )
        XCTAssertTrue(winner?.id == "vid_official" || winner?.id == "vid_topic")
    }

    func testYouTubeCandidateScoringAllowsLiveModifierWhenSpotifyTrackIsActuallyLive() {
        let liveSpotifyTrack = SpotifyTrack(
            id: "t_live",
            uri: "spotify:track:t_live",
            title: "Hotel California - Live on MTV, 1994",
            artist: "Eagles",
            primaryArtist: "Eagles",
            artists: ["Eagles"],
            album: "Hell Freezes Over",
            durationMS: 432_000
        )

        let matchingLiveCandidate = YouTubeSearchCandidate(
            id: "vid_mtv_live",
            title: "Eagles - Hotel California (Live on MTV, 1994) [Official Audio]",
            channel: "Eagles - Topic",
            durationSeconds: 432
        )
        let karaokeLiveCandidate = YouTubeSearchCandidate(
            id: "vid_karaoke_live",
            title: "Eagles - Hotel California Live (Karaoke Version)",
            channel: "Karaoke Hits",
            durationSeconds: 432
        )

        let liveScore = try! XCTUnwrap(YouTubeAudioDownloader.scoreCandidate(matchingLiveCandidate, for: liveSpotifyTrack))
        let karaokeScore = try! XCTUnwrap(YouTubeAudioDownloader.scoreCandidate(karaokeLiveCandidate, for: liveSpotifyTrack))

        // Unpenalized matching Live track should score high (> 140) and easily beat Karaoke
        XCTAssertGreaterThan(liveScore, 140.0)
        XCTAssertGreaterThan(liveScore, karaokeScore + 50.0)

        // Word-boundary check: "Stayin' Alive" must NOT false-positive match "live"!
        XCTAssertFalse(YouTubeAudioDownloader.containsModifier("live", in: "bee gees - stayin' alive (official audio)"))
        XCTAssertTrue(YouTubeAudioDownloader.containsModifier("live", in: "daft punk - alive 2007 (live in paris)"))
    }

    func testYtDlpProgressLineParsing() {
        XCTAssertEqual(
            YouTubeAudioDownloader.parseYtDlpProgressPercentage(
                from: "[download]  42.3% of    3.48MiB at    2.10MiB/s ETA 00:01"
            )!,
            0.423,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            YouTubeAudioDownloader.parseYtDlpProgressPercentage(from: "[download] 100% of 3.48MiB in 00:01")!,
            1.0,
            accuracy: 0.0001
        )
        XCTAssertNil(YouTubeAudioDownloader.parseYtDlpProgressPercentage(from: "[youtube] Extracting URL"))
    }

    // MARK: - 4. BundledBinaries & 4th-Gen `ffmpeg -f ipod` Container Normalization Tests

    func testBundledBinariesResolutionAndIPodM4ANormalizationFromFragmentedAndOpusSources() async throws {
        let tempAppSupportBin = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipodsync-bins-\(UUID().uuidString)", isDirectory: true)
        let tempWorkDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipodsync-audio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempWorkDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempAppSupportBin)
            try? FileManager.default.removeItem(at: tempWorkDir)
        }

        let binaries = BundledBinaries(appSupportBinDirectory: tempAppSupportBin)
        let ytDlpURL = try binaries.resolveYtDlp()
        let ffmpegURL = try binaries.resolveFFmpeg()

        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: ytDlpURL.path))
        XCTAssertEqual(ytDlpURL.deletingLastPathComponent().standardizedFileURL, tempAppSupportBin.standardizedFileURL)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: ffmpegURL.path))

        let testTrack = SpotifyTrack(
            id: "4g_test_track",
            uri: "spotify:track:4g_test_track",
            title: "1979",
            artist: "The Smashing Pumpkins",
            primaryArtist: "The Smashing Pumpkins",
            artists: ["The Smashing Pumpkins"],
            album: "Mellon Collie and the Infinite Sadness",
            albumArtist: "The Smashing Pumpkins",
            trackNumber: 5,
            trackCount: 14,
            discNumber: 2,
            releaseYear: 1995,
            durationMS: 1200,
            isrc: "USVI29500215"
        )

        // Case A: Synthesize a fragmented DASH-style MP4 (`-movflags frag_keyframe+empty_moov`) mimicking YouTube `itag 140`
        let fragmentedRawM4A = tempWorkDir.appendingPathComponent("raw_fragmented_dash.m4a")
        let synthFrag = try await BundledBinaries.runProcessCapture(
            executableURL: ffmpegURL,
            arguments: [
                "-y", "-hide_banner", "-loglevel", "error",
                "-f", "lavfi", "-i", "sine=frequency=440:duration=1.0",
                "-c:a", "aac", "-b:a", "128k", "-ar", "44100", "-ac", "2",
                "-movflags", "frag_keyframe+empty_moov+default_base_moof",
                fragmentedRawM4A.path
            ]
        )
        XCTAssertEqual(synthFrag.exitCode, 0, "Failed to synthesize fragmented DASH m4a: \(synthFrag.stderr)")

        // Confirm raw input genuinely contains `moof` fragments
        let rawFragBytes = try Data(contentsOf: fragmentedRawM4A)
        XCTAssertTrue(Self.containsFourCC("moof", in: rawFragBytes), "Synthesized DASH input should contain moof boxes")

        let normalizedFromDashURL = tempWorkDir.appendingPathComponent("ipod_from_dash.m4a")
        try await YouTubeAudioDownloader.normalizeToIPodM4A(
            rawAudioURL: fragmentedRawM4A,
            outputURL: normalizedFromDashURL,
            track: testTrack,
            stripArtwork: true,
            ffmpegURL: ffmpegURL
        )

        try await assertValid4thGenIPodM4A(at: normalizedFromDashURL, expectedTrack: testTrack)

        // Case B: Synthesize an Opus/WebM audio stream (which fails `-c:a copy` into `-f ipod` and triggers AAC fallback)
        let opusWebmURL = tempWorkDir.appendingPathComponent("raw_youtube.webm")
        let synthOpus = try await BundledBinaries.runProcessCapture(
            executableURL: ffmpegURL,
            arguments: [
                "-y", "-hide_banner", "-loglevel", "error",
                "-f", "lavfi", "-i", "sine=frequency=523.25:duration=1.0",
                "-c:a", "libopus", "-b:a", "96k",
                opusWebmURL.path
            ]
        )
        if synthOpus.exitCode == 0 {
            let normalizedFromOpusURL = tempWorkDir.appendingPathComponent("ipod_from_opus.m4a")
            try await YouTubeAudioDownloader.normalizeToIPodM4A(
                rawAudioURL: opusWebmURL,
                outputURL: normalizedFromOpusURL,
                track: testTrack,
                stripArtwork: true,
                ffmpegURL: ffmpegURL
            )
            try await assertValid4thGenIPodM4A(at: normalizedFromOpusURL, expectedTrack: testTrack)

            // Case C: Verify 4th-Gen 192 kbps CBR LAME MP3 normalization (ID3v2.3 + -1.5 dB headroom)
            let normalizedMP3URL = tempWorkDir.appendingPathComponent("ipod_from_opus.mp3")
            try await YouTubeAudioDownloader.normalizeToIPodMP3(
                rawAudioURL: opusWebmURL,
                outputURL: normalizedMP3URL,
                track: testTrack,
                stripArtwork: true,
                ffmpegURL: ffmpegURL
            )
            let mp3Data = try Data(contentsOf: normalizedMP3URL)
            XCTAssertGreaterThan(mp3Data.count, 4096)
            XCTAssertEqual(String(decoding: mp3Data[0..<3], as: UTF8.self), "ID3", "4th Gen MP3 must write ID3v2.3 header")
            let mp3Asset = AVURLAsset(url: normalizedMP3URL)
            let mp3Meta = try await mp3Asset.load(.commonMetadata)
            let mp3Title = try await AVMetadataItem.metadataItems(from: mp3Meta, filteredByIdentifier: .commonIdentifierTitle).first?.load(.stringValue)
            XCTAssertEqual(mp3Title, testTrack.title)
        }
    }

    // MARK: - Album Decoding, URL Extraction & Client Fetching

    func testSpotifyAlbumIDExtraction() {
        XCTAssertEqual(
            SpotifyAlbum.extractAlbumID(from: "https://open.spotify.com/album/1bt6q2SruMsBtcerNVtpZB?si=abc123"),
            "1bt6q2SruMsBtcerNVtpZB"
        )
        XCTAssertEqual(
            SpotifyAlbum.extractAlbumID(from: "spotify:album:1bt6q2SruMsBtcerNVtpZB"),
            "1bt6q2SruMsBtcerNVtpZB"
        )
        XCTAssertEqual(
            SpotifyAlbum.extractAlbumID(from: "  1bt6q2SruMsBtcerNVtpZB  "),
            "1bt6q2SruMsBtcerNVtpZB"
        )
        XCTAssertNil(SpotifyAlbum.extractAlbumID(from: "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M"))
        XCTAssertNil(SpotifyAlbum.extractAlbumID(from: "not an album"))
    }

    func testDecodeSavedAlbumsAndAlbumDetailTracksInheritAlbumMetadata() throws {
        let savedJSON = """
        {
          "items": [
            null,
            {
              "added_at": "2026-01-01T00:00:00Z",
              "album": {
                "id": "1bt6q2SruMsBtcerNVtpZB",
                "uri": "spotify:album:1bt6q2SruMsBtcerNVtpZB",
                "name": "Rumours",
                "album_type": "album",
                "total_tracks": 11,
                "release_date": "1977-02-04",
                "artists": [{ "id": "a1", "name": "Fleetwood Mac" }],
                "images": [
                  { "url": "https://i.scdn.co/image/rumours-300", "width": 300, "height": 300 },
                  { "url": "https://i.scdn.co/image/rumours-640", "width": 640, "height": 640 }
                ],
                "external_urls": { "spotify": "https://open.spotify.com/album/1bt6q2SruMsBtcerNVtpZB" }
              }
            }
          ],
          "total": 1,
          "limit": 50,
          "offset": 0,
          "next": null
        }
        """.data(using: .utf8)!

        let savedPage = try SpotifyAPIParser.decodeSavedAlbumsPage(from: savedJSON)
        XCTAssertEqual(savedPage.items.count, 1)
        let savedAlbum = savedPage.items[0]
        XCTAssertEqual(savedAlbum.id, "1bt6q2SruMsBtcerNVtpZB")
        XCTAssertEqual(savedAlbum.name, "Rumours")
        XCTAssertEqual(savedAlbum.artist, "Fleetwood Mac")
        XCTAssertEqual(savedAlbum.releaseYear, 1977)
        XCTAssertEqual(savedAlbum.trackCount, 11)
        XCTAssertEqual(savedAlbum.imageURL?.absoluteString, "https://i.scdn.co/image/rumours-640")
        XCTAssertEqual(savedAlbum.displayTypeLabel, "Album")

        let detailJSON = """
        {
          "id": "1bt6q2SruMsBtcerNVtpZB",
          "uri": "spotify:album:1bt6q2SruMsBtcerNVtpZB",
          "name": "Rumours",
          "album_type": "album",
          "total_tracks": 11,
          "release_date": "1977-02-04",
          "artists": [{ "id": "a1", "name": "Fleetwood Mac" }],
          "images": [{ "url": "https://i.scdn.co/image/rumours-640", "width": 640, "height": 640 }],
          "tracks": {
            "items": [
              {
                "id": "t1",
                "uri": "spotify:track:t1",
                "name": "Dreams",
                "type": "track",
                "duration_ms": 257000,
                "track_number": 2,
                "disc_number": 1,
                "explicit": false,
                "artists": [{ "id": "a1", "name": "Fleetwood Mac" }]
              }
            ],
            "total": 11,
            "limit": 50,
            "offset": 0,
            "next": "https://api.spotify.com/v1/albums/1bt6q2SruMsBtcerNVtpZB/tracks?offset=50&limit=50"
          }
        }
        """.data(using: .utf8)!

        let detail = try SpotifyAPIParser.decodeAlbumDetail(from: detailJSON)
        XCTAssertEqual(detail.album.name, "Rumours")
        XCTAssertEqual(detail.tracks.count, 1)
        XCTAssertEqual(detail.tracks[0].album, "Rumours")
        XCTAssertEqual(detail.tracks[0].albumID, "1bt6q2SruMsBtcerNVtpZB")
        XCTAssertEqual(detail.tracks[0].albumArtist, "Fleetwood Mac")
        XCTAssertEqual(detail.tracks[0].releaseYear, 1977)
        XCTAssertEqual(detail.tracks[0].trackCount, 11)
        XCTAssertEqual(detail.tracks[0].albumArtURL?.absoluteString, "https://i.scdn.co/image/rumours-640")
        XCTAssertEqual(
            detail.nextTrackPageURL?.absoluteString,
            "https://api.spotify.com/v1/albums/1bt6q2SruMsBtcerNVtpZB/tracks?offset=50&limit=50"
        )
    }

    func testSpotifyClientFetchSavedAlbumsAndAlbumWithTracksPagination() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spotify-album-client-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sessionURL = tempDir.appendingPathComponent("session.json")
        let bundle = SpotifySessionBundle(
            accessToken: "valid_token",
            refreshToken: "valid_refresh",
            expiresAt: Date().addingTimeInterval(3600),
            clientID: "test_client",
            cachedUser: SpotifyUser(id: "u1", displayName: "Elliot")
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(bundle).write(to: sessionURL)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSpotifyURLProtocol.self]
        let mockSession = URLSession(configuration: config)

        MockSpotifyURLProtocol.requestHandler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if urlStr.contains("/v1/me/albums") {
                let body = """
                {
                  "items": [
                    {
                      "album": {
                        "id": "al1",
                        "name": "Discovery",
                        "album_type": "album",
                        "total_tracks": 2,
                        "release_date": "2001-03-12",
                        "artists": [{ "name": "Daft Punk" }]
                      }
                    }
                  ],
                  "total": 1,
                  "next": null
                }
                """.data(using: .utf8)!
                return (resp, body)
            } else if urlStr.contains("/v1/albums/al1/tracks") {
                let body = """
                {
                  "items": [
                    {
                      "id": "tr2",
                      "name": "Aerodynamic",
                      "type": "track",
                      "duration_ms": 212000,
                      "track_number": 2,
                      "disc_number": 1,
                      "artists": [{ "name": "Daft Punk" }]
                    }
                  ],
                  "total": 2,
                  "next": null
                }
                """.data(using: .utf8)!
                return (resp, body)
            } else if urlStr.contains("/v1/albums/al1") {
                let body = """
                {
                  "id": "al1",
                  "name": "Discovery",
                  "album_type": "album",
                  "total_tracks": 2,
                  "release_date": "2001-03-12",
                  "artists": [{ "name": "Daft Punk" }],
                  "tracks": {
                    "items": [
                      {
                        "id": "tr1",
                        "name": "One More Time",
                        "type": "track",
                        "duration_ms": 320000,
                        "track_number": 1,
                        "disc_number": 1,
                        "artists": [{ "name": "Daft Punk" }]
                      }
                    ],
                    "total": 2,
                    "next": "https://api.spotify.com/v1/albums/al1/tracks?offset=1&limit=50"
                  }
                }
                """.data(using: .utf8)!
                return (resp, body)
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }
        defer { MockSpotifyURLProtocol.requestHandler = nil }

        let client = SpotifyClient(sessionFileURL: sessionURL, urlSession: mockSession)
        let savedAlbums = try await client.fetchSavedAlbums()
        XCTAssertEqual(savedAlbums.count, 1)
        XCTAssertEqual(savedAlbums[0].name, "Discovery")

        let (album, tracks) = try await client.fetchAlbumWithTracks(id: "al1")
        XCTAssertEqual(album.name, "Discovery")
        XCTAssertEqual(tracks.map(\.title), ["One More Time", "Aerodynamic"])
        XCTAssertEqual(tracks.map(\.albumID), ["al1", "al1"])
    }

    // MARK: - Verification Helpers

    private func assertValid4thGenIPodM4A(at fileURL: URL, expectedTrack: SpotifyTrack) async throws {
        let data = try Data(contentsOf: fileURL)
        XCTAssertGreaterThan(data.count, 1024)

        // 1. Verify `ftyp` major brand is Apple's `"M4A "` (`0x4D 0x34 0x41 0x20`) at bytes 4..11
        let ftypTag = String(decoding: data[4..<8], as: UTF8.self)
        let majorBrand = String(decoding: data[8..<12], as: UTF8.self)
        XCTAssertEqual(ftypTag, "ftyp")
        XCTAssertEqual(majorBrand, "M4A ", "4th Gen iPod requires Apple 'M4A ' ftyp major brand, got '\(majorBrand)'")

        // 2. Verify NO fragmented `moof` boxes exist and `moov` appears BEFORE `mdat` (`+faststart`)
        let topLevelAtoms = Self.readTopLevelMP4Atoms(in: data)
        XCTAssertFalse(topLevelAtoms.contains("moof"), "4th Gen iPod cannot play fragmented MP4 ('moof') containers")
        let moovIndex = try XCTUnwrap(topLevelAtoms.firstIndex(of: "moov"), "Missing moov atom")
        let mdatIndex = try XCTUnwrap(topLevelAtoms.firstIndex(of: "mdat"), "Missing mdat atom")
        XCTAssertLessThan(moovIndex, mdatIndex, "+faststart must place moov atom ahead of mdat")

        // 3. Verify embedded metadata tags via AVURLAsset
        let asset = AVURLAsset(url: fileURL)
        let metadata = try await asset.load(.commonMetadata)

        let titleValue = try await AVMetadataItem.metadataItems(
            from: metadata,
            filteredByIdentifier: .commonIdentifierTitle
        ).first?.load(.stringValue)
        let artistValue = try await AVMetadataItem.metadataItems(
            from: metadata,
            filteredByIdentifier: .commonIdentifierArtist
        ).first?.load(.stringValue)
        let albumValue = try await AVMetadataItem.metadataItems(
            from: metadata,
            filteredByIdentifier: .commonIdentifierAlbumName
        ).first?.load(.stringValue)

        XCTAssertEqual(titleValue, expectedTrack.title)
        XCTAssertEqual(artistValue, expectedTrack.artist)
        XCTAssertEqual(albumValue, expectedTrack.album)
    }

    private static func readTopLevelMP4Atoms(in data: Data) -> [String] {
        var atoms: [String] = []
        var offset = 0
        while offset + 8 <= data.count {
            let size32 = data[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            let type = String(decoding: data[(offset + 4)..<(offset + 8)], as: UTF8.self)
            atoms.append(type)
            let step = Int(size32)
            if step < 8 { break }
            offset += step
        }
        return atoms
    }

    private static func containsFourCC(_ fourCC: String, in data: Data) -> Bool {
        let needle = Data(fourCC.utf8)
        return data.range(of: needle) != nil
    }
}

// MARK: - Mock URLProtocol for SpotifyClient Tests

private final class MockSpotifyURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
