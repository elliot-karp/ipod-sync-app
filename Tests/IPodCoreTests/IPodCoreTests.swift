//
//  IPodCoreTests.swift
//  IPodCoreTests
//
//  Comprehensive end-to-end tests for 0-song 4th Gen iPod bootstrap, binary iTunesDB round-trip,
//  Spotify/Artist-Title deduplication, 1:1 linked Spotify playlist mirroring vs custom playlists,
//  Podcast bookmark flags, Play Counts merging, non-native FLAC transcoding, and track removal.
//

import XCTest
import Foundation
import CoreGraphics
import ImageIO
import IPodCore

final class IPodCoreTests: XCTestCase {
    private var tempRootURL: URL!
    private var simIPodURL: URL!
    private var backupRootURL: URL!
    private var audioFixturesURL: URL!
    private var ffmpegPath: String {
        let repoFFmpeg = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // IPodCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("Resources/bin/ffmpeg").path
        if FileManager.default.isExecutableFile(atPath: repoFFmpeg) {
            return repoFFmpeg
        }
        if FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/ffmpeg") {
            return "/opt/homebrew/bin/ffmpeg"
        }
        return "/usr/local/bin/ffmpeg"
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipodcore-tests-\(UUID().uuidString)", isDirectory: true)
        tempRootURL = base
        simIPodURL = base.appendingPathComponent("Sim4thGen", isDirectory: true)
        backupRootURL = base.appendingPathComponent("Backups", isDirectory: true)
        audioFixturesURL = base.appendingPathComponent("AudioFixtures", isDirectory: true)
        try FileManager.default.createDirectory(at: audioFixturesURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRootURL, FileManager.default.fileExists(atPath: tempRootURL.path) {
            try? FileManager.default.removeItem(at: tempRootURL)
        }
        try super.tearDownWithError()
    }

    // MARK: - Fixture Synthesis

    private func synthesizeTone(
        fileName: String,
        frequency: Int = 440,
        durationSeconds: Double = 1.0,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        genre: String? = nil,
        trackNumber: Int? = nil,
        year: Int? = nil
    ) throws -> URL {
        let outURL = audioFixturesURL.appendingPathComponent(fileName)
        let ext = outURL.pathExtension.lowercased()

        var args: [String] = [
            "-y",
            "-nostdin",
            "-f", "lavfi",
            "-i", "sine=frequency=\(frequency):duration=\(durationSeconds)"
        ]
        if let title { args += ["-metadata", "title=\(title)"] }
        if let artist { args += ["-metadata", "artist=\(artist)"] }
        if let album { args += ["-metadata", "album=\(album)"] }
        if let genre { args += ["-metadata", "genre=\(genre)"] }
        if let trackNumber { args += ["-metadata", "track=\(trackNumber)"] }
        if let year { args += ["-metadata", "date=\(year)"] }

        switch ext {
        case "m4a":
            args += ["-c:a", "aac", "-b:a", "128k", "-ar", "44100", "-movflags", "+faststart", "-f", "ipod", outURL.path]
        case "mp3":
            args += ["-c:a", "libmp3lame", "-b:a", "128k", "-ar", "44100", outURL.path]
        case "flac":
            args += ["-c:a", "flac", "-ar", "44100", outURL.path]
        default:
            args += [outURL.path]
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = args
        let errPipe = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = errPipe
        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8) ?? ""
            XCTFail("ffmpeg failed synthesizing \(fileName): \(errText)")
            throw IPodDBError.io("ffmpeg synthesis failed")
        }
        return outURL
    }

    // MARK: - Test 1: 0-Song Fresh 4th Gen Bootstrap, Round-Trip & Atomic Backup

    func testFreshZeroSong4thGenBootstrapAndRoundTrip() throws {
        let fm = FileManager.default
        let device = try DeviceMonitor.createSimulated4thGen(at: simIPodURL, volumeName: "Sister's iPod")

        // Verify 4th Gen Monochrome hardware detection & capacity helpers
        XCTAssertEqual(device.generation, .fourth)
        XCTAssertEqual(device.checksumType, .none)
        XCTAssertEqual(device.supportLevel, .full)
        XCTAssertEqual(device.serialNumber, "SIM4G000040G")
        XCTAssertEqual(device.firewireGUID, "0x000A270000000000")
        XCTAssertEqual(device.sysInfo["BoardHwName"], "iPod Q21")
        XCTAssertEqual(device.sysInfo["ModelNumStr"], "M9268")
        XCTAssertEqual(device.displayName, "Sister's iPod")
        XCTAssertEqual(device.musicFolderCount(), 20)
        XCTAssertGreaterThan(device.totalBytes, 0)
        XCTAssertGreaterThan(device.freeBytes, 0)
        XCTAssertFalse(fm.fileExists(atPath: device.iTunesDBURL.path), "Freshly restored 4th Gen starts with no iTunesDB")

        let store = IPodLibraryStore(device: device, backupRootURL: backupRootURL)

        // CRITICAL: load() on a 0-song iPod with no iTunesDB must return empty snapshot without throwing
        let initialSnapshot = try store.load()
        XCTAssertTrue(initialSnapshot.tracks.isEmpty)
        XCTAssertTrue(initialSnapshot.playlists.isEmpty)

        // Synthesize valid .m4a and .mp3 tones with embedded metadata tags
        let m4aURL = try synthesizeTone(
            fileName: "song1.m4a",
            frequency: 440,
            durationSeconds: 1.0,
            title: "Mr. Brightside",
            artist: "The Killers",
            album: "Hot Fuss",
            genre: "Alternative",
            trackNumber: 2,
            year: 2004
        )
        let mp3URL = try synthesizeTone(
            fileName: "song2.mp3",
            frequency: 660,
            durationSeconds: 1.0,
            title: "Feel Good Inc.",
            artist: "Gorillaz",
            album: "Demon Days",
            genre: "Alternative",
            trackNumber: 6,
            year: 2005
        )

        // First import writes brand-new iTunesDB from scratch
        let firstBatch = try store.importTracks([
            TrackImportItem(sourceFileURL: m4aURL, spotifyTrackID: "sp_brightside"),
            TrackImportItem(sourceFileURL: mp3URL, spotifyTrackID: "sp_feelgood")
        ])
        XCTAssertEqual(firstBatch.addedTracks.count, 2)
        XCTAssertEqual(firstBatch.existingTracks.count, 0)
        XCTAssertEqual(firstBatch.allResolvedDBIDs.count, 2)
        XCTAssertTrue(fm.fileExists(atPath: device.iTunesDBURL.path))
        XCTAssertTrue(fm.fileExists(atPath: device.syncMetaURL.path))

        // Perform a second mutation so the existing iTunesDB gets backed up before replacement
        let flacURL = try synthesizeTone(
            fileName: "song3.flac",
            frequency: 880,
            durationSeconds: 1.0,
            title: "Digital Love",
            artist: "Daft Punk",
            album: "Discovery",
            genre: "Electronic",
            trackNumber: 3,
            year: 2001
        )
        let secondBatch = try store.importTracks([
            TrackImportItem(sourceFileURL: flacURL, spotifyTrackID: "sp_digitallove")
        ])
        XCTAssertEqual(secondBatch.addedTracks.count, 1)

        // Fresh store load() must read back exact track metadata, duration, F00..F19 files, and backup file
        let freshStore = IPodLibraryStore(device: device, backupRootURL: backupRootURL)
        let reloaded = try freshStore.load()
        XCTAssertEqual(reloaded.tracks.count, 3)

        let brightside = try XCTUnwrap(reloaded.tracks.first(where: { $0.title == "Mr. Brightside" }))
        XCTAssertEqual(brightside.artist, "The Killers")
        XCTAssertEqual(brightside.sortArtist, "Killers, The")
        XCTAssertEqual(brightside.album, "Hot Fuss")
        XCTAssertEqual(brightside.genre, "Alternative")
        XCTAssertEqual(brightside.trackNumber, 2)
        XCTAssertEqual(brightside.year, 2004)
        XCTAssertEqual(brightside.filetypeDescription, "AAC audio file")
        XCTAssertGreaterThanOrEqual(brightside.durationMs, 900)
        XCTAssertLessThanOrEqual(brightside.durationMs, 1300)

        let feelGood = try XCTUnwrap(reloaded.tracks.first(where: { $0.title == "Feel Good Inc." }))
        XCTAssertEqual(feelGood.artist, "Gorillaz")
        XCTAssertEqual(feelGood.filetypeDescription, "MPEG audio file")
        XCTAssertGreaterThanOrEqual(feelGood.durationMs, 900)

        let digitalLove = try XCTUnwrap(reloaded.tracks.first(where: { $0.title == "Digital Love" }))
        XCTAssertEqual(digitalLove.artist, "Daft Punk")
        XCTAssertEqual(digitalLove.filetypeDescription, "AAC audio file")
        XCTAssertTrue(digitalLove.ipodPath.lowercased().hasSuffix(".m4a"), "FLAC should be transcoded to .m4a on iPod")

        // Verify F00..F19 colon-separated ipodPath & physical file existence
        for t in reloaded.tracks {
            XCTAssertTrue(t.ipodPath.hasPrefix(":iPod_Control:Music:F"))
            let fileURL = try XCTUnwrap(t.fileURL(mountPoint: device.mountPoint))
            XCTAssertTrue(fm.fileExists(atPath: fileURL.path), "Missing audio file at \(fileURL.path)")
            let baseName = fileURL.deletingPathExtension().lastPathComponent
            XCTAssertEqual(baseName.count, 4, "Expected short 4-char uppercase filename, got \(baseName)")
            XCTAssertEqual(baseName, baseName.uppercased())
        }

        // Verify DB backup file was created under deviceBackupDirectoryURL
        let backupEntries = try fm.contentsOfDirectory(at: freshStore.deviceBackupDirectoryURL, includingPropertiesForKeys: nil)
        XCTAssertFalse(backupEntries.isEmpty, "Expected timestamped iTunesDB backup folder")
        let firstBackupFolder = backupEntries[0]
        XCTAssertTrue(fm.fileExists(atPath: firstBackupFolder.appendingPathComponent("iTunesDB").path))
        XCTAssertTrue(fm.fileExists(atPath: firstBackupFolder.appendingPathComponent("ipodsync-meta.json").path))
    }

    // MARK: - Test 2: Deduplication by spotifyTrackID and Normalized (artist, title)

    func testDeduplicationBySpotifyTrackIDAndArtistTitle() throws {
        let device = try DeviceMonitor.createSimulated4thGen(at: simIPodURL)
        let store = IPodLibraryStore(device: device, backupRootURL: backupRootURL)

        let toneA = try synthesizeTone(fileName: "a.m4a", frequency: 440, title: " Karma Police ", artist: "Radiohead")
        let toneB = try synthesizeTone(fileName: "b.mp3", frequency: 523, title: "Clocks", artist: "Coldplay")
        let toneC = try synthesizeTone(fileName: "c.m4a", frequency: 659, title: "Time Is Running Out", artist: "Muse")

        // Initial import: Song A has a Spotify ID, Song B was added locally WITHOUT a Spotify ID
        let initial = try store.importTracks([
            TrackImportItem(sourceFileURL: toneA, spotifyTrackID: "sp_karma"),
            TrackImportItem(sourceFileURL: toneB, spotifyTrackID: nil)
        ])
        XCTAssertEqual(initial.addedTracks.count, 2)
        let dbidA = initial.allResolvedDBIDs[0]
        let dbidB = initial.allResolvedDBIDs[1]

        // Count physical files in F00..F19 before re-import
        let countFilesOnDevice: () -> Int = {
            let e = FileManager.default.enumerator(at: device.musicDir, includingPropertiesForKeys: [.isRegularFileKey])
            var c = 0
            while let u = e?.nextObject() as? URL {
                if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { c += 1 }
            }
            return c
        }
        XCTAssertEqual(countFilesOnDevice(), 2)

        // Verify SyncMetadataIndex.isTrackOnIPod helper for both Spotify ID and case-insensitive artist/title fallback
        XCTAssertEqual(
            initial.snapshot.meta.isTrackOnIPod(spotifyTrackID: "sp_karma", title: "Other", artist: "Other", snapshot: initial.snapshot),
            dbidA
        )
        XCTAssertEqual(
            initial.snapshot.meta.isTrackOnIPod(spotifyTrackID: "sp_clocks_new", title: "clocks", artist: "COLDPLAY", snapshot: initial.snapshot),
            dbidB
        )

        // Re-import: [Song B (matched by case-insensitive artist+title, now linking sp_clocks), Song C (new), Song A (matched by sp_karma)]
        let second = try store.importTracks([
            TrackImportItem(sourceFileURL: toneB, title: "CLOCKS", artist: "coldplay", spotifyTrackID: "sp_clocks"),
            TrackImportItem(sourceFileURL: toneC, spotifyTrackID: "sp_muse"),
            TrackImportItem(sourceFileURL: toneA, spotifyTrackID: "sp_karma")
        ])

        XCTAssertEqual(second.addedTracks.count, 1, "Only 1 new song should be copied")
        XCTAssertEqual(second.existingTracks.count, 2, "2 existing songs should be skipped")
        XCTAssertEqual(countFilesOnDevice(), 3, "Only 1 additional physical file should exist in F00..F19")

        let dbidC = second.addedTracks[0].dbid
        XCTAssertEqual(second.allResolvedDBIDs, [dbidB, dbidC, dbidA], "Resolved dbids must preserve exact input order")

        // Confirm sp_clocks was backfilled into ipodsync-meta.json on disk!
        let reloaded = try IPodLibraryStore(device: device, backupRootURL: backupRootURL).load()
        XCTAssertEqual(reloaded.meta.spotifyTrackToDBID["sp_karma"], dbidA)
        XCTAssertEqual(reloaded.meta.spotifyTrackToDBID["sp_clocks"], dbidB)
        XCTAssertEqual(reloaded.meta.spotifyTrackToDBID["sp_muse"], dbidC)
    }

    // MARK: - Test 3: Linked Spotify Playlist 1:1 Mirror vs Unlinked Custom Playlist

    func testSpotifyPlaylistMirrorPreservesAllSongsAndCustomPlaylists() throws {
        let device = try DeviceMonitor.createSimulated4thGen(at: simIPodURL)
        let store = IPodLibraryStore(device: device, backupRootURL: backupRootURL)

        let s1 = try synthesizeTone(fileName: "p1.m4a", frequency: 400, title: "Track One", artist: "Artist A")
        let s2 = try synthesizeTone(fileName: "p2.m4a", frequency: 500, title: "Track Two", artist: "Artist B")
        let s3 = try synthesizeTone(fileName: "p3.m4a", frequency: 600, title: "Track Three", artist: "Artist C")
        let s4 = try synthesizeTone(fileName: "p4.m4a", frequency: 700, title: "Track Four", artist: "Artist D")

        let imported = try store.importTracks([
            TrackImportItem(sourceFileURL: s1, spotifyTrackID: "sp1"),
            TrackImportItem(sourceFileURL: s2, spotifyTrackID: "sp2"),
            TrackImportItem(sourceFileURL: s3, spotifyTrackID: "sp3"),
            TrackImportItem(sourceFileURL: s4, spotifyTrackID: "sp4")
        ])
        let id1 = imported.allResolvedDBIDs[0]
        let id2 = imported.allResolvedDBIDs[1]
        let id3 = imported.allResolvedDBIDs[2]
        let id4 = imported.allResolvedDBIDs[3]

        // Create an unlinked custom playlist on the iPod
        let afterCustom = try store.createCustomPlaylist(name: "Road Trip Custom", trackDBIDs: [id2, id1])
        let customPL = try XCTUnwrap(afterCustom.userPlaylists.first(where: { $0.name == "Road Trip Custom" }))
        XCTAssertEqual(customPL.memberDBIDs, [id2, id1])

        // Sync linked Spotify playlist initially with [id1, id2, id3]
        let firstSync = try store.syncSpotifyPlaylist(
            spotifyPlaylistID: "spotify:playlist:999",
            name: "Sister Vibes",
            orderedTrackDBIDs: [id1, id2, id3]
        )
        let linkedID = try XCTUnwrap(firstSync.meta.spotifyPlaylistToID["spotify:playlist:999"])
        let linkedPL1 = try XCTUnwrap(firstSync.userPlaylists.first(where: { $0.id == linkedID }))
        XCTAssertEqual(linkedPL1.memberDBIDs, [id1, id2, id3])

        // Re-sync linked Spotify playlist with id2 removed, id4 added, and reordered: [id4, id3, id1]
        // Default `overwriteExistingName: false` preserves the existing iPod playlist name until user accepts upstream rename
        _ = try store.syncSpotifyPlaylist(
            spotifyPlaylistID: "spotify:playlist:999",
            name: "Sister Vibes 2026",
            orderedTrackDBIDs: [id4, id3, id1]
        )
        let beforeNameSync = try IPodLibraryStore(device: device, backupRootURL: backupRootURL).load()
        XCTAssertEqual(beforeNameSync.userPlaylists.first(where: { $0.id == linkedID })?.name, "Sister Vibes")

        // When user clicks "Sync Name" (`overwriteExistingName: true` or `updatePlaylist`), the upstream name is applied
        _ = try store.syncSpotifyPlaylist(
            spotifyPlaylistID: "spotify:playlist:999",
            name: "Sister Vibes 2026",
            orderedTrackDBIDs: [id4, id3, id1],
            overwriteExistingName: true
        )

        // Reload fresh from binary iTunesDB on disk
        let reloaded = try IPodLibraryStore(device: device, backupRootURL: backupRootURL).load()
        XCTAssertEqual(reloaded.meta.spotifyPlaylistToID["spotify:playlist:999"], linkedID, "Playlist ID must be reused across re-syncs")
        XCTAssertEqual(reloaded.userPlaylists.count, 2)

        let linkedPL2 = try XCTUnwrap(reloaded.userPlaylists.first(where: { $0.id == linkedID }))
        XCTAssertEqual(linkedPL2.name, "Sister Vibes 2026")
        XCTAssertEqual(linkedPL2.memberDBIDs, [id4, id3, id1], "Linked Spotify playlist must mirror new order 1:1")

        // Removed track id2 must STILL exist in All Songs (`tracks` and master playlist) with its audio file intact!
        let removedFromPlaylistTrack = try XCTUnwrap(reloaded.tracks.first(where: { $0.dbid == id2 }))
        let track2URL = try XCTUnwrap(removedFromPlaylistTrack.fileURL(mountPoint: device.mountPoint))
        XCTAssertTrue(FileManager.default.fileExists(atPath: track2URL.path))
        let masterPL = try XCTUnwrap(reloaded.playlists.first(where: { $0.isMaster }))
        XCTAssertTrue(masterPL.memberDBIDs.contains(id2))

        // Separate custom playlist must be 100% untouched!
        let untouchedCustom = try XCTUnwrap(reloaded.userPlaylists.first(where: { $0.id == customPL.id }))
        XCTAssertEqual(untouchedCustom.name, "Road Trip Custom")
        XCTAssertEqual(untouchedCustom.memberDBIDs, [id2, id1])
    }

    // MARK: - Test 4: Podcast Import Flags & Bookmark Binary Round-Trip

    func testPodcastFlagsRoundTripThroughBinaryITunesDB() throws {
        let device = try DeviceMonitor.createSimulated4thGen(at: simIPodURL, volumeName: "Elliot's 4th Gen")
        let store = IPodLibraryStore(device: device, backupRootURL: backupRootURL)

        let podcastMP3 = try synthesizeTone(
            fileName: "dateline_ep1.mp3",
            frequency: 330,
            durationSeconds: 1.5,
            title: "The Night of the Storm (no ads)",
            artist: "Keith Morrison",
            album: "Dateline NBC"
        )
        let songM4A = try synthesizeTone(
            fileName: "normal_song.m4a",
            frequency: 440,
            durationSeconds: 1.0,
            title: "Normal Song",
            artist: "Some Band",
            album: "Some Album",
            genre: "Rock"
        )

        _ = try store.importTracks([
            TrackImportItem(sourceFileURL: songM4A, isPodcast: false),
            TrackImportItem(sourceFileURL: podcastMP3, isPodcast: true)
        ])

        // Re-parse binary iTunesDB directly via ITunesDBReader AND via fresh IPodLibraryStore
        let rawDBData = try Data(contentsOf: device.iTunesDBURL)
        let parsedDB = try ITunesDBReader(data: rawDBData).parse()
        let reloaded = try IPodLibraryStore(device: device, backupRootURL: backupRootURL).load()

        let ep = try XCTUnwrap(reloaded.tracks.first(where: { $0.title == "The Night of the Storm (no ads)" }))
        XCTAssertEqual(ep.mediaType, IPodMediaType.podcast)
        XCTAssertTrue(ep.isPodcast)
        XCTAssertTrue(ep.rememberPosition)
        XCTAssertEqual(ep.rememberPlaybackPosition, 1)
        XCTAssertTrue(ep.shouldSkipWhenShuffling)
        XCTAssertEqual(ep.skipWhenShuffling, 1)
        XCTAssertEqual(ep.podcastFlag1, 1)
        XCTAssertEqual(ep.podcastFlag2, 1)
        XCTAssertEqual(ep.genre, "Podcast")

        // Master playlist excludes podcasts so shuffling Songs skips murder investigations, while Podcasts playlist contains it
        let master = try XCTUnwrap(parsedDB.masterPlaylist)
        XCTAssertFalse(master.memberDBIDs.contains(ep.dbid))
        let podcastsPL = try XCTUnwrap(parsedDB.podcastPlaylist)
        XCTAssertTrue(podcastsPL.isPodcasts)

        let normal = try XCTUnwrap(reloaded.tracks.first(where: { $0.title == "Normal Song" }))
        XCTAssertEqual(normal.mediaType, IPodMediaType.audio)
        XCTAssertFalse(normal.rememberPosition)
        XCTAssertFalse(normal.shouldSkipWhenShuffling)
        XCTAssertTrue(master.memberDBIDs.contains(normal.dbid))
    }

    // MARK: - Test 5: removeTracks Deletes F* File, Prunes Playlists & Meta, Leaves Valid DB

    func testRemoveTracksDeletesAudioFileAndPrunesPlaylistsAndMeta() throws {
        let fm = FileManager.default
        let device = try DeviceMonitor.createSimulated4thGen(at: simIPodURL)
        let store = IPodLibraryStore(device: device, backupRootURL: backupRootURL)

        let t1 = try synthesizeTone(fileName: "r1.m4a", frequency: 440, title: "Keep Me", artist: "Artist 1")
        let t2 = try synthesizeTone(fileName: "r2.mp3", frequency: 550, title: "Delete Me", artist: "Artist 2")

        let batch = try store.importTracks([
            TrackImportItem(sourceFileURL: t1, spotifyTrackID: "sp_keep"),
            TrackImportItem(sourceFileURL: t2, spotifyTrackID: "sp_delete")
        ])
        let keepID = batch.allResolvedDBIDs[0]
        let deleteID = batch.allResolvedDBIDs[1]

        let trackToDelete = try XCTUnwrap(batch.snapshot.tracks.first(where: { $0.dbid == deleteID }))
        let deletedFileURL = try XCTUnwrap(trackToDelete.fileURL(mountPoint: device.mountPoint))
        XCTAssertTrue(fm.fileExists(atPath: deletedFileURL.path))

        _ = try store.syncSpotifyPlaylist(
            spotifyPlaylistID: "sp_pl_1",
            name: "Synced List",
            orderedTrackDBIDs: [keepID, deleteID]
        )
        _ = try store.createCustomPlaylist(name: "Custom Mix", trackDBIDs: [deleteID, keepID])

        // Remove deleteID
        _ = try store.removeTracks(dbids: [deleteID])

        // Physical audio file under F00..F19 must be gone
        XCTAssertFalse(fm.fileExists(atPath: deletedFileURL.path), "Underlying F* audio file must be deleted")

        // Reload fresh from disk and verify tracks, playlists, and SyncMetadataIndex
        let reloaded = try IPodLibraryStore(device: device, backupRootURL: backupRootURL).load()
        XCTAssertEqual(reloaded.tracks.map(\.dbid), [keepID])
        XCTAssertNil(reloaded.meta.spotifyTrackToDBID["sp_delete"])
        XCTAssertEqual(reloaded.meta.spotifyTrackToDBID["sp_keep"], keepID)

        for pl in reloaded.playlists {
            XCTAssertFalse(pl.memberDBIDs.contains(deleteID), "Playlist '\(pl.name)' still references deleted dbid")
        }
        for pl in reloaded.userPlaylists {
            XCTAssertEqual(pl.memberDBIDs, [keepID])
        }
    }

    // MARK: - DeviceMonitor Simulated Attachment Test

    @MainActor
    func testDeviceMonitorPublishesSimulated4thGenDevice() throws {
        _ = try DeviceMonitor.createSimulated4thGen(at: simIPodURL, volumeName: "Sister's iPod")
        let monitor = DeviceMonitor(simulatedFolderURL: simIPodURL, startObservingWorkspace: false)
        XCTAssertTrue(monitor.devices.contains(where: { $0.mountPoint == simIPodURL.standardizedFileURL }))
        XCTAssertNotNil(monitor.activeDevice)
    }

    // MARK: - Test 6: Color-Screen iPod `ArtworkDB` + RGB565 `.ithmb` Deduplication & `iTunesDB` Round-Trip

    func testColorIPodArtworkDBAndRGB565IthmbGeneration() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: simIPodURL, withIntermediateDirectories: true)
        let colorDevice = IPodDevice(
            id: "sim-color-4g",
            mountPoint: simIPodURL,
            volumeName: "Color iPod",
            modelInfo: IPodModelInfo(modelNumber: "M9829", capacityGB: 20, generation: .photo),
            generation: .photo,
            isSimulated: true
        )
        XCTAssertTrue(colorDevice.supportsArtwork)

        let store = IPodLibraryStore(device: colorDevice, backupRootURL: backupRootURL)
        let t1 = try synthesizeTone(fileName: "a1.mp3", frequency: 440, title: "Inside Out", artist: "Duster", album: "Stratosphere")
        let t2 = try synthesizeTone(fileName: "a2.mp3", frequency: 520, title: "Gold Dust", artist: "Duster", album: "Stratosphere")

        let batch = try store.importTracks([
            TrackImportItem(sourceFileURL: t1, spotifyTrackID: "sp_1", artworkURL: URL(string: "https://i.scdn.co/image/strat")),
            TrackImportItem(sourceFileURL: t2, spotifyTrackID: "sp_2", artworkURL: URL(string: "https://i.scdn.co/image/strat"))
        ])
        let id1 = batch.allResolvedDBIDs[0]
        let id2 = batch.allResolvedDBIDs[1]
        XCTAssertEqual(batch.snapshot.meta.artworkURLByDBID[String(id1)], "https://i.scdn.co/image/strat")

        // Generate a tiny test PNG cover on disk
        let coverFile = tempRootURL.appendingPathComponent("cover.png")
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixel = [UInt8](repeating: 180, count: 16 * 16 * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &pixel,
            width: 16,
            height: 16,
            bitsPerComponent: 8,
            bytesPerRow: 16 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let cgImg = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(coverFile as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        _ = try store.syncColorIPodArtworkDatabase(
            imageFileByDBID: [id1: coverFile, id2: coverFile],
            enabled: true
        )
        let artworkDBURL = colorDevice.artworkDir.appendingPathComponent("ArtworkDB")
        let ithmb1016 = colorDevice.artworkDir.appendingPathComponent("F1016_1.ithmb")
        let ithmb1017 = colorDevice.artworkDir.appendingPathComponent("F1017_1.ithmb")
        XCTAssertTrue(fm.fileExists(atPath: artworkDBURL.path))
        XCTAssertTrue(fm.fileExists(atPath: ithmb1016.path))
        XCTAssertTrue(fm.fileExists(atPath: ithmb1017.path))

        // Both tracks share the same album cover file -> `.ithmb` must deduplicate to a single 140x140x2 = 39,200 byte slot!
        let size1016 = (try? ithmb1016.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        XCTAssertEqual(size1016, 140 * 140 * 2)

        // Verify ArtworkDB magic header "mhfd" and round-tripped iTunesDB track artwork pointers
        let dbBytes = try Data(contentsOf: artworkDBURL)
        XCTAssertEqual(String(data: dbBytes.prefix(4), encoding: .ascii), "mhfd")

        let reloaded = try IPodLibraryStore(device: colorDevice, backupRootURL: backupRootURL).load()
        for tr in reloaded.tracks {
            XCTAssertEqual(tr.hasArtwork, 0x01)
            XCTAssertEqual(tr.artworkCount, 1)
            XCTAssertGreaterThan(tr.mhiiLink, 0)
        }

        // Disabling artwork sync cleans up ArtworkDB and resets hasArtwork to 0x02
        let removed = try store.syncColorIPodArtworkDatabase(imageFileByDBID: [:], enabled: false)
        XCTAssertFalse(fm.fileExists(atPath: artworkDBURL.path))
        XCTAssertTrue(removed.tracks.allSatisfy { $0.hasArtwork == 0x02 && $0.mhiiLink == 0 })
    }

    // MARK: - Test 7: Backup & Offload Pauses Spotify Mirror Link, Restore Onloads & Re-Links Automatically

    func testBackupOffloadPausesSpotifyMirrorAndRestoreRelinksIt() throws {
        let fm = FileManager.default
        let device = try DeviceMonitor.createSimulated4thGen(at: simIPodURL)
        let store = IPodLibraryStore(device: device, backupRootURL: backupRootURL)

        let s1 = try synthesizeTone(fileName: "off1.mp3", frequency: 440, title: "Pool House", artist: "The Backseat Lovers")
        let s2 = try synthesizeTone(fileName: "off2.mp3", frequency: 523, title: "Kilby Girl", artist: "The Backseat Lovers")

        let imported = try store.importTracks([
            TrackImportItem(sourceFileURL: s1, spotifyTrackID: "sp_pool", artworkURL: URL(string: "https://i.scdn.co/image/bl")),
            TrackImportItem(sourceFileURL: s2, spotifyTrackID: "sp_kilby", artworkURL: URL(string: "https://i.scdn.co/image/bl"))
        ])
        let id1 = imported.allResolvedDBIDs[0]
        let id2 = imported.allResolvedDBIDs[1]

        let syncedSnap = try store.syncSpotifyPlaylist(
            spotifyPlaylistID: "sp_pl_spruce",
            name: "On spruce st.",
            orderedTrackDBIDs: [id1, id2]
        )
        let ipodPLID = try XCTUnwrap(syncedSnap.meta.spotifyPlaylistToID["sp_pl_spruce"])

        // Simulate exporting to a Mac backup folder + writing MacBackupManifest
        let macArchiveDir = tempRootURL.appendingPathComponent("MacArchive", isDirectory: true)
        let plFolder = macArchiveDir.appendingPathComponent("On spruce st.", isDirectory: true)
        try fm.createDirectory(at: plFolder, withIntermediateDirectories: true)
        let f1 = plFolder.appendingPathComponent("The Backseat Lovers - Pool House.mp3")
        let f2 = plFolder.appendingPathComponent("The Backseat Lovers - Kilby Girl.mp3")
        try fm.copyItem(at: s1, to: f1)
        try fm.copyItem(at: s2, to: f2)

        let manifest = MacBackupManifest(
            sourceIPodName: "CLASSIC IPOD",
            wasOffloaded: true,
            tracks: [
                .init(relativePath: "On spruce st./The Backseat Lovers - Pool House.mp3", title: "Pool House", artist: "The Backseat Lovers", album: nil, albumArtist: nil, genre: nil, trackNumber: 1, trackCount: 2, discNumber: 1, year: 2019, durationMS: 1000, isPodcast: false, spotifyTrackID: "sp_pool", artworkURL: "https://i.scdn.co/image/bl"),
                .init(relativePath: "On spruce st./The Backseat Lovers - Kilby Girl.mp3", title: "Kilby Girl", artist: "The Backseat Lovers", album: nil, albumArtist: nil, genre: nil, trackNumber: 2, trackCount: 2, discNumber: 1, year: 2019, durationMS: 1000, isPodcast: false, spotifyTrackID: "sp_kilby", artworkURL: "https://i.scdn.co/image/bl")
            ],
            playlists: [
                .init(
                    name: "On spruce st.",
                    linkedSpotifyPlaylistID: "sp_pl_spruce",
                    orderedRelativePaths: [
                        "On spruce st./The Backseat Lovers - Pool House.mp3",
                        "On spruce st./The Backseat Lovers - Kilby Girl.mp3"
                    ]
                )
            ]
        )
        try manifest.save(to: macArchiveDir)

        // Offload from iPod -> songs deleted, playlist removed, AND `sp_pl_spruce` unlinked so Spotify stops auto-syncing it!
        let offloaded = try store.offloadBackedUpTracks(dbids: [id1, id2], explicitPlaylistIDs: [ipodPLID])
        XCTAssertEqual(offloaded.removedTracks, 2)
        XCTAssertEqual(offloaded.offloadedPlaylists, 1)
        XCTAssertTrue(offloaded.snapshot.tracks.isEmpty)
        XCTAssertTrue(offloaded.snapshot.userPlaylists.isEmpty)
        XCTAssertNil(offloaded.snapshot.meta.spotifyPlaylistToID["sp_pl_spruce"], "Offloaded playlist must pause Spotify auto-sync")

        // Restore ("onload") back from Mac backup -> songs, playlist order, AND `sp_pl_spruce` Spotify mirror link are all restored!
        let restored = try store.restoreFromMacBackup(folderURL: macArchiveDir)
        XCTAssertEqual(restored.addedTracks, 2)
        XCTAssertEqual(restored.restoredPlaylists, 1)
        XCTAssertEqual(restored.relinkedSpotifyPlaylists, 1)
        XCTAssertNotNil(restored.snapshot.meta.spotifyPlaylistToID["sp_pl_spruce"], "Restored playlist must resume Spotify mirror link!")
        XCTAssertNotNil(restored.snapshot.meta.spotifyTrackToDBID["sp_pool"])
        XCTAssertEqual(restored.snapshot.userPlaylists.first?.name, "On spruce st.")
        XCTAssertEqual(restored.snapshot.userPlaylists.first?.memberDBIDs.count, 2)
    }
}
