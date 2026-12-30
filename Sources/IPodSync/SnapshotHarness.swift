import SwiftUI
import AppKit
import IPodCore
import SpotifyAudioKit

@MainActor
enum SnapshotHarness {
    static func run(outputDir: URL) async {
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        for w in NSApplication.shared.windows {
            w.orderOut(nil)
        }

        let fixture = buildFixture()

        let themes: [(String, ThemePreference, NSAppearance.Name)] = [
            ("light", .light, .aqua),
            ("dark", .dark, .darkAqua)
        ]

        let scenes: [(String, CGSize, Bool, Bool, Bool, (AppCoordinator, Fixture) -> Void)] = [
            ("01-ipod-playlists", CGSize(width: 1180, height: 740), false, false, true, { app, fx in
                app.selection = .ipodAllSongs
                app.isSyncQueuePanelExpanded = false
                app.isSettingsPresented = false
                app.player.setSnapshotPlayback(track: fx.sampleTracks.first, isPlaying: true, currentTime: 86, duration: 243)
            }),
            ("02-ipod-playlist-sync-docked", CGSize(width: 1180, height: 740), true, false, true, { app, fx in
                app.selection = .ipodPlaylist(1001)
                app.isSyncQueuePanelExpanded = false
                app.isSettingsPresented = false
                app.player.setSnapshotPlayback(track: fx.sampleTracks.first, isPlaying: true, currentTime: 86, duration: 243)
            }),
            ("03-spotify-queue", CGSize(width: 1180, height: 740), true, false, true, { app, _ in
                app.selection = .spotifyPlaylist("sp-pl-1")
                app.isSyncQueuePanelExpanded = true
                app.isSettingsPresented = false
                app.player.setSnapshotPlayback(track: nil)
            }),
            ("04-settings-appearance", CGSize(width: 1180, height: 740), false, false, true, { app, _ in
                app.selection = .ipodAllSongs
                app.isSyncQueuePanelExpanded = false
                app.selectedSettingsTab = .appearance
                app.isSettingsPresented = true
                app.player.setSnapshotPlayback(track: nil)
            }),
            ("05-narrow-940x620", CGSize(width: 940, height: 620), false, false, true, { app, fx in
                app.selection = .ipodAllSongs
                app.isSyncQueuePanelExpanded = false
                app.isSettingsPresented = false
                app.player.setSnapshotPlayback(track: fx.sampleTracks.first, isPlaying: true, currentTime: 86, duration: 243)
            }),
            ("06-landing-ipod-connected", CGSize(width: 1180, height: 740), false, true, true, { app, _ in
                app.isSyncQueuePanelExpanded = false
                app.isSettingsPresented = false
                app.player.setSnapshotPlayback(track: nil)
            }),
            ("07-landing-no-ipod", CGSize(width: 1180, height: 740), false, true, false, { app, _ in
                app.isSyncQueuePanelExpanded = false
                app.isSettingsPresented = false
                app.player.setSnapshotPlayback(track: nil)
            }),
            ("08-popups-toast-backup-retry", CGSize(width: 1180, height: 740), true, false, true, { app, fx in
                app.selection = .spotifyPlaylist("sp-pl-1")
                app.isSyncQueuePanelExpanded = true
                app.isSettingsPresented = false
                app.toast = ToastMessage(kind: .success, text: "Queued 4 new songs from “On spruce st.”")
                app.applySnapshotFixture(
                    device: fx.device,
                    snapshot: fx.snapshot,
                    spotifyUser: fx.user,
                    spotifyPlaylists: fx.spotifyPlaylists,
                    tracksByPlaylistID: fx.tracksByPlaylistID,
                    activeSync: fx.activeSync,
                    activeBackup: ActiveBackupState(
                        destinationName: "CLASSIC IPOD Backup",
                        currentTrackTitle: "M83 — Midnight City.mp3",
                        completedCount: 3,
                        totalCount: 8
                    ),
                    syncQueueTracks: fx.queueTracks,
                    perTrackStages: [
                        "sp-t-6": .completed(fileURL: URL(fileURLWithPath: "/tmp/a.mp3")),
                        "sp-t-7": .downloading(progress: 0.64),
                        "sp-t-8": .tagging,
                        "sp-t-9": .failed(message: "YouTube match timed out — tap Retry")
                    ]
                )
                app.player.setSnapshotPlayback(track: fx.sampleTracks.first, isPlaying: true, currentTime: 86, duration: 243)
            }),
            ("09-spotify-album", CGSize(width: 1180, height: 740), false, false, true, { app, fx in
                app.selection = .spotifyAlbum("sp-al-1")
                app.previousSelectionBeforeAlbum = .spotifyPlaylist("sp-pl-1")
                app.isSyncQueuePanelExpanded = false
                app.isSettingsPresented = false
                app.player.setSnapshotPlayback(track: fx.sampleTracks[1], isPlaying: true, currentTime: 42, duration: 257)
            })
        ]

        for (prefix, pref, appearanceName) in themes {
            NSApplication.shared.appearance = NSAppearance(named: appearanceName)
            for (name, size, includeSync, showOnboarding, includeIPod, configure) in scenes {
                let app = AppCoordinator(snapshotMode: true)
                app.themePreference = pref
                app.applySnapshotFixture(
                    device: includeIPod ? fixture.device : nil,
                    snapshot: includeIPod ? fixture.snapshot : IPodLibrarySnapshot(),
                    spotifyUser: showOnboarding ? nil : fixture.user,
                    spotifyPlaylists: showOnboarding ? [] : fixture.spotifyPlaylists,
                    tracksByPlaylistID: showOnboarding ? [:] : fixture.tracksByPlaylistID,
                    spotifyAlbums: showOnboarding ? [] : fixture.spotifyAlbums,
                    tracksByAlbumID: showOnboarding ? [:] : fixture.tracksByAlbumID,
                    activeSync: includeSync ? fixture.activeSync : nil,
                    syncQueueTracks: includeSync ? fixture.queueTracks : [],
                    perTrackStages: includeSync ? fixture.stages : [:],
                    showOnboarding: showOnboarding
                )
                configure(app, fixture)

                let outURL = outputDir.appendingPathComponent("\(prefix)-\(name).png")
                let root = MainWindowView()
                    .environmentObject(app)
                    .preferredColorScheme(pref.preferredColorScheme)
                await render(view: root, size: size, appearanceName: appearanceName, to: outURL)
            }
        }
    }

    private static func render<V: View>(
        view: V,
        size: CGSize,
        appearanceName: NSAppearance.Name,
        to url: URL
    ) async {
        let appearance = NSAppearance(named: appearanceName)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = appearance

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = appearance
        window.contentView = hosting
        window.orderFrontRegardless()

        hosting.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 220_000_000)
        hosting.layoutSubtreeIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            fputs("snapshot failed: no bitmap rep for \(url.lastPathComponent)\n", stderr)
            window.orderOut(nil)
            return
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        if let data = rep.representation(using: .png, properties: [:]) {
            do {
                try data.write(to: url)
                print("wrote \(url.path) (\(data.count) bytes)")
            } catch {
                fputs("snapshot write error for \(url.lastPathComponent): \(error)\n", stderr)
            }
        }
        window.orderOut(nil)
    }

    private struct Fixture {
        let device: IPodDevice
        let snapshot: IPodLibrarySnapshot
        let sampleTracks: [IPodTrack]
        let user: SpotifyUser
        let spotifyPlaylists: [SpotifyPlaylist]
        let tracksByPlaylistID: [String: [SpotifyTrack]]
        let spotifyAlbums: [SpotifyAlbum]
        let tracksByAlbumID: [String: [SpotifyTrack]]
        let activeSync: ActiveSyncState
        let queueTracks: [SpotifyTrack]
        let stages: [String: TrackDownloadStage]
    }

    private static func buildFixture() -> Fixture {
        let device = IPodDevice(
            id: "mock-ipod-4g",
            mountPoint: URL(fileURLWithPath: "/tmp/mock-ipod"),
            volumeName: "CLASSIC IPOD",
            modelInfo: nil,
            generation: .fourth,
            isSimulated: true,
            databaseName: "CLASSIC IPOD"
        )

        let songData: [(UInt64, String, String, String, UInt32, UInt32)] = [
            (101, "Midnight City", "M83", "Hurry Up, We're Dreaming", 243_000, 5_840_000),
            (102, "Dreams", "Fleetwood Mac", "Rumours", 257_000, 6_180_000),
            (103, "Borderline", "Tame Impala", "The Slow Rush", 237_000, 5_710_000),
            (104, "Electric Feel", "MGMT", "Oracular Spectacular", 229_000, 5_520_000),
            (105, "Redbone", "Childish Gambino", "Awaken, My Love!", 326_000, 7_820_000),
            (106, "Instant Crush", "Daft Punk", "Random Access Memories", 337_000, 8_100_000),
            (107, "Chamber Of Reflection", "Mac DeMarco", "Salad Days", 231_000, 5_550_000),
            (108, "505", "Arctic Monkeys", "Favourite Worst Nightmare", 253_000, 6_070_000),
        ]

        var tracks: [IPodTrack] = songData.enumerated().map { idx, item in
            var t = IPodTrack(dbid: item.0)
            t.trackID = UInt32(idx + 1)
            t.title = item.1
            t.artist = item.2
            t.album = item.3
            t.durationMs = item.4
            t.fileSize = item.5
            t.bitrate = 192
            t.sampleRate = 44100
            t.mediaType = IPodMediaType.audio
            t.ipodPath = ":iPod_Control:Music:F0\(idx):SONG\(idx).mp3"
            t.filetypeDescription = "MPEG audio file"
            return t
        }

        let podData: [(UInt64, String, String, UInt32, UInt32)] = [
            (201, "The Making of the 4th Gen iPod Click Wheel", "Acquired", 4_120_000, 48_200_000),
            (202, "Why Physical Media Is Coming Back", "Decoder", 3_240_000, 38_900_000),
            (203, "Analog Warmth & MP3 Psychoacoustics", "Twenty Thousand Hertz", 2_180_000, 26_100_000),
        ]
        for (idx, p) in podData.enumerated() {
            var t = IPodTrack(dbid: p.0)
            t.trackID = UInt32(100 + idx)
            t.title = p.1
            t.artist = p.2
            t.album = p.2
            t.durationMs = p.3
            t.fileSize = p.4
            t.bitrate = 128
            t.mediaType = IPodMediaType.podcast
            t.rememberPlaybackPosition = 1
            t.ipodPath = ":iPod_Control:Music:F10:POD\(idx).mp3"
            tracks.append(t)
        }

        var master = IPodPlaylist(id: 1, name: "CLASSIC IPOD", memberDBIDs: tracks.map(\.dbid))
        master.isMaster = true
        let pl1 = IPodPlaylist(id: 1001, name: "On spruce st.", memberDBIDs: [101, 102, 103, 104, 105])
        let pl2 = IPodPlaylist(id: 1002, name: "bee", memberDBIDs: [103, 106, 107])
        let pl3 = IPodPlaylist(id: 1003, name: "some drive", memberDBIDs: [101, 105, 106, 108])
        let pl4 = IPodPlaylist(id: 1004, name: "Roadtrip Mix (Custom)", memberDBIDs: [102, 108])

        var meta = SyncMetadataIndex()
        meta.spotifyPlaylistToID = ["sp-pl-1": 1001, "sp-pl-2": 1002, "sp-pl-3": 1003]
        meta.spotifyTrackToDBID = [
            "sp-t-1": 101, "sp-t-2": 102, "sp-t-3": 103, "sp-t-4": 104, "sp-t-5": 105
        ]

        let snapshot = IPodLibrarySnapshot(tracks: tracks, playlists: [master, pl1, pl2, pl3, pl4], meta: meta)

        let user = SpotifyUser(id: "elliot", displayName: "elliot", email: nil, avatarURL: nil, product: "premium")
        let spPlaylists: [SpotifyPlaylist] = [
            SpotifyPlaylist.likedSongs(trackCount: 5395, ownerName: "elliot"),
            SpotifyPlaylist(id: "sp-pl-1", name: "On spruce st.", descriptionText: "Late night drives and warm synths", ownerName: "elliot", trackCount: 28),
            SpotifyPlaylist(id: "sp-pl-2", name: "bee", descriptionText: nil, ownerName: "elliot", trackCount: 25),
            SpotifyPlaylist(id: "sp-pl-3", name: "some drive", descriptionText: "Highway essentials", ownerName: "elliot", trackCount: 24),
            SpotifyPlaylist(id: "sp-pl-4", name: "septo", descriptionText: nil, ownerName: "elliot", trackCount: 40),
            SpotifyPlaylist(id: "sp-pl-5", name: "goopster", descriptionText: nil, ownerName: "elliot", trackCount: 13),
        ]

        let spTracks: [SpotifyTrack] = [
            SpotifyTrack(id: "sp-t-1", uri: "spotify:track:1", title: "Midnight City", artist: "M83", primaryArtist: "M83", artists: ["M83"], album: "Hurry Up, We're Dreaming", durationMS: 243_000),
            SpotifyTrack(id: "sp-t-2", uri: "spotify:track:2", title: "Dreams", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", durationMS: 257_000),
            SpotifyTrack(id: "sp-t-3", uri: "spotify:track:3", title: "Borderline", artist: "Tame Impala", primaryArtist: "Tame Impala", artists: ["Tame Impala"], album: "The Slow Rush", durationMS: 237_000),
            SpotifyTrack(id: "sp-t-6", uri: "spotify:track:6", title: "The Less I Know The Better", artist: "Tame Impala", primaryArtist: "Tame Impala", artists: ["Tame Impala"], album: "Currents", durationMS: 216_000),
            SpotifyTrack(id: "sp-t-7", uri: "spotify:track:7", title: "Nights", artist: "Frank Ocean", primaryArtist: "Frank Ocean", artists: ["Frank Ocean"], album: "Blonde", durationMS: 307_000),
            SpotifyTrack(id: "sp-t-8", uri: "spotify:track:8", title: "Pink + White", artist: "Frank Ocean", primaryArtist: "Frank Ocean", artists: ["Frank Ocean"], album: "Blonde", durationMS: 184_000),
            SpotifyTrack(id: "sp-t-9", uri: "spotify:track:9", title: "Space Song", artist: "Beach House", primaryArtist: "Beach House", artists: ["Beach House"], album: "Depression Cherry", durationMS: 320_000),
        ]

        let queueTracks = Array(spTracks.suffix(4))
        let stages: [String: TrackDownloadStage] = [
            "sp-t-6": .completed(fileURL: URL(fileURLWithPath: "/tmp/a.mp3")),
            "sp-t-7": .downloading(progress: 0.64),
            "sp-t-8": .matching,
            "sp-t-9": .queued,
        ]
        let activeSync = ActiveSyncState(
            headline: "Syncing On spruce st.",
            subheadline: "Downloading Frank Ocean — Nights (192 kbps MP3)…",
            currentCoverURL: nil,
            completedCount: 1,
            totalCount: 4,
            trackProgress: 0.64
        )

        let spAlbums: [SpotifyAlbum] = [
            SpotifyAlbum(id: "sp-al-1", name: "Rumours", artist: "Fleetwood Mac", releaseYear: 1977, trackCount: 4, albumType: "album"),
            SpotifyAlbum(id: "sp-al-2", name: "Blonde", artist: "Frank Ocean", releaseYear: 2016, trackCount: 17, albumType: "album"),
            SpotifyAlbum(id: "sp-al-3", name: "Currents", artist: "Tame Impala", releaseYear: 2015, trackCount: 13, albumType: "album"),
        ]
        let spAlbumTracks: [SpotifyTrack] = [
            SpotifyTrack(id: "sp-al-t1", uri: "spotify:track:alt1", title: "Second Hand News", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", albumID: "sp-al-1", albumArtist: "Fleetwood Mac", trackNumber: 1, trackCount: 4, discNumber: 1, releaseYear: 1977, durationMS: 176_000),
            SpotifyTrack(id: "sp-t-2", uri: "spotify:track:2", title: "Dreams", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", albumID: "sp-al-1", albumArtist: "Fleetwood Mac", trackNumber: 2, trackCount: 4, discNumber: 1, releaseYear: 1977, durationMS: 257_000),
            SpotifyTrack(id: "sp-al-t3", uri: "spotify:track:alt3", title: "Never Going Back Again", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", albumID: "sp-al-1", albumArtist: "Fleetwood Mac", trackNumber: 3, trackCount: 4, discNumber: 1, releaseYear: 1977, durationMS: 134_000),
            SpotifyTrack(id: "sp-al-t4", uri: "spotify:track:alt4", title: "The Chain", artist: "Fleetwood Mac", primaryArtist: "Fleetwood Mac", artists: ["Fleetwood Mac"], album: "Rumours", albumID: "sp-al-1", albumArtist: "Fleetwood Mac", trackNumber: 4, trackCount: 4, discNumber: 1, releaseYear: 1977, durationMS: 270_000),
        ]

        return Fixture(
            device: device,
            snapshot: snapshot,
            sampleTracks: tracks,
            user: user,
            spotifyPlaylists: spPlaylists,
            tracksByPlaylistID: ["sp-pl-1": spTracks],
            spotifyAlbums: spAlbums,
            tracksByAlbumID: ["sp-al-1": spAlbumTracks],
            activeSync: activeSync,
            queueTracks: queueTracks,
            stages: stages
        )
    }
}
