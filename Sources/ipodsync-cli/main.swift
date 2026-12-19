//
//  main.swift
//  ipodsync-cli
//
//  Command-line utility for inspecting, initializing simulated 4th Gen iPods, importing
//  music & podcasts (with 4th Gen bookmark flags), removing tracks, and safely ejecting.
//

import Foundation
import IPodCore

@main
struct IPodSyncCLI {
    static func main() async {
        do {
            try await run(arguments: Array(CommandLine.arguments.dropFirst()))
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func run(arguments: [String]) async throws {
        guard let subcommand = arguments.first else {
            printUsage()
            return
        }
        let rest = Array(arguments.dropFirst())

        switch subcommand {
        case "help", "--help", "-h":
            printUsage()
        case "init-sim":
            try runInitSim(rest)
        case "status":
            try runStatus(rest)
        case "list":
            try runList(rest)
        case "add-music":
            try runAdd(rest, isPodcast: false)
        case "add-podcasts":
            try runAdd(rest, isPodcast: true)
        case "remove-track":
            try runRemoveTrack(rest)
        case "keep-only-playlists":
            try runKeepOnlyPlaylists(rest)
        case "create-playlist":
            try runCreatePlaylist(rest)
        case "delete-playlist":
            try runDeletePlaylist(rest)
        case "migrate-m4a-to-mp3":
            try runMigrateM4AToMP3(rest)
        case "organize-backup":
            try runOrganizeBackup(rest)
        case "eject":
            try await runEject(rest)
        default:
            throw CLIError("Unknown command '\(subcommand)'. Run 'ipodsync-cli --help' for usage.")
        }
    }

    // MARK: - Subcommands

    private static func runInitSim(_ args: [String]) throws {
        var pathArg: String?
        var volumeName = "Elliot's iPod"
        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "--name" {
                guard i + 1 < args.count else { throw CLIError("--name requires a value") }
                volumeName = args[i + 1]
                i += 2
            } else if a.hasPrefix("--") {
                throw CLIError("Unknown flag '\(a)' for init-sim")
            } else {
                pathArg = a
                i += 1
            }
        }
        guard let pathArg else {
            throw CLIError("Usage: ipodsync-cli init-sim <path> [--name \"Elliot's iPod\"]")
        }
        let url = URL(fileURLWithPath: (pathArg as NSString).expandingTildeInPath).standardizedFileURL
        let device = try DeviceMonitor.createSimulated4thGen(at: url, volumeName: volumeName)
        print("Initialized simulated 4th Gen iPod '\(device.displayName)' at \(device.mountPoint.path)")
        print("  Model:    \(device.displayModelName) (\(device.modelNumberString ?? "M9268"))")
        print("  Board:    \(device.boardHwName ?? "iPod Q21")")
        print("  Serial:   \(device.serialNumber ?? "-")")
        print("  FireWire: \(device.firewireGUID ?? "-")")
    }

    private static func runStatus(_ args: [String]) throws {
        let parsed = try parseCommonFlags(args)
        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        let store = IPodLibraryStore(device: device)
        let snapshot = try store.load()

        let fmt = ByteCountFormatter()
        fmt.countStyle = .file

        print("iPod:       \(device.displayName)\(device.isSimulated ? " (Simulated)" : "")")
        print("Mount:      \(device.mountPoint.path)")
        print("Model:      \(device.displayModelName) (\(device.modelNumberString ?? "Unknown"))")
        print("Generation: \(device.generation.rawValue) [checksum: \(device.checksumType.rawValue)]")
        if let serial = device.serialNumber {
            print("Serial:     \(serial)")
        }
        if let fw = device.firewireGUID {
            print("FireWire:   \(fw)")
        }
        print("Capacity:   \(fmt.string(fromByteCount: device.freeBytes)) free of \(fmt.string(fromByteCount: device.totalBytes)) (\(fmt.string(fromByteCount: device.usedBytes)) used)")
        print("Library:    \(snapshot.musicTracks.count) songs, \(snapshot.podcastTracks.count) podcasts, \(snapshot.userPlaylists.count) playlists")
        if let syncedAt = snapshot.meta.lastSyncedAt {
            print("Last Sync:  \(ISO8601DateFormatter().string(from: syncedAt))")
        }
    }

    private static func runList(_ args: [String]) throws {
        let parsed = try parseCommonFlags(args)
        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        let store = IPodLibraryStore(device: device)
        let snapshot = try store.load()

        if parsed.showPlaylists {
            if snapshot.playlists.isEmpty {
                print("No playlists on \(device.displayName).")
                return
            }
            for pl in snapshot.playlists {
                let badge = pl.isMaster ? " [Master]" : (pl.isPodcasts ? " [Podcasts]" : "")
                print("[\(pl.id)] \(pl.name)\(badge) — \(pl.memberDBIDs.count) track(s)")
            }
            return
        }

        if snapshot.tracks.isEmpty {
            print("No tracks on \(device.displayName).")
            return
        }

        for track in snapshot.tracks {
            let kind = track.isPodcast ? "[PODCAST]" : "[MUSIC]  "
            let artist = track.artist ?? "Unknown Artist"
            let title = track.title ?? "Untitled"
            let secs = Int((Double(track.durationMs) / 1000.0).rounded())
            let mins = secs / 60
            let rem = secs % 60
            print(String(format: "%llu  %@  %@ — %@ (%d:%02d)  %@", track.dbid, kind, artist, title, mins, rem, track.ipodPath))
        }
    }

    private static func runAdd(_ args: [String], isPodcast: Bool) throws {
        let parsed = try parseCommonFlags(args, allowPlaylistFlag: !isPodcast)
        guard !parsed.positional.isEmpty else {
            let cmd = isPodcast ? "add-podcasts" : "add-music [--playlist <name>]"
            throw CLIError("Usage: ipodsync-cli \(cmd) [--ipod <path>] <file-or-dir...>")
        }

        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        let audioFiles = try collectAudioFiles(from: parsed.positional)
        guard !audioFiles.isEmpty else {
            throw CLIError("No supported audio files found in input paths.")
        }

        let items = audioFiles.map { url in
            TrackImportItem(sourceFileURL: url, isPodcast: isPodcast)
        }

        let store = IPodLibraryStore(device: device)
        let result = try store.importTracks(items) { idx, total, title in
            if idx < total {
                print("[\(idx + 1)/\(total)] Importing \(title)...")
            }
        }
        for track in result.addedTracks {
            let artist = track.artist ?? "Unknown Artist"
            let title = track.title ?? "Untitled"
            print("  + \(artist) — \(title) -> \(track.ipodPath)")
        }

        if let playlistName = parsed.playlistName, !playlistName.isEmpty, !isPodcast {
            let existingUserPL = result.snapshot.userPlaylists.first {
                $0.name.caseInsensitiveCompare(playlistName) == .orderedSame
            }
            if let pl = existingUserPL {
                var merged = pl.memberDBIDs
                for id in result.allResolvedDBIDs where !merged.contains(id) {
                    merged.append(id)
                }
                _ = try store.updatePlaylist(id: pl.id, name: pl.name, trackDBIDs: merged)
                print("Updated playlist '\(pl.name)' (\(merged.count) tracks).")
            } else {
                _ = try store.createCustomPlaylist(name: playlistName, trackDBIDs: result.allResolvedDBIDs)
                print("Created playlist '\(playlistName)' (\(result.allResolvedDBIDs.count) tracks).")
            }
        }

        let label = isPodcast ? "podcast episode(s)" : "song(s)"
        print("Done: added \(result.addedTracks.count) new \(label), skipped \(result.existingTracks.count) duplicate(s).")
    }

    private static func runRemoveTrack(_ args: [String]) throws {
        let parsed = try parseCommonFlags(args)
        guard !parsed.positional.isEmpty else {
            throw CLIError("Usage: ipodsync-cli remove-track [--ipod <path>] <dbid...>")
        }

        var ids = Set<UInt64>()
        for token in parsed.positional {
            guard let id = UInt64(token) else {
                throw CLIError("Invalid track dbid '\(token)' (expected unsigned 64-bit integer).")
            }
            ids.insert(id)
        }

        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        let store = IPodLibraryStore(device: device)
        let snap = try store.removeTracks(dbids: ids)
        print("Removed \(ids.count) track ID(s). \(snap.tracks.count) track(s) remaining on \(device.displayName).")
    }

    private static func runKeepOnlyPlaylists(_ args: [String]) throws {
        let parsed = try parseCommonFlags(args)
        guard !parsed.positional.isEmpty else {
            throw CLIError("Usage: ipodsync-cli keep-only-playlists [--ipod <path>] <playlist-id...>")
        }
        var keepIDs = Set<UInt64>()
        for token in parsed.positional {
            guard let id = UInt64(token) else {
                throw CLIError("Invalid playlist ID '\(token)'.")
            }
            keepIDs.insert(id)
        }
        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        let store = IPodLibraryStore(device: device)
        let outcome = try store.keepOnlyPlaylists(ids: keepIDs)
        print("Cleaned \(device.displayName): removed \(outcome.removedPlaylists) playlist(s) and \(outcome.removedTracks) song(s).")
        print("Remaining: \(outcome.snapshot.userPlaylists.count) playlist(s), \(outcome.snapshot.tracks.count) song(s).")
    }

    private static func runCreatePlaylist(_ args: [String]) throws {
        let parsed = try parseCommonFlags(args)
        guard parsed.positional.count >= 1 else {
            throw CLIError("Usage: ipodsync-cli create-playlist [--ipod <path>] <name> [dbid...]")
        }
        let name = parsed.positional[0]
        let dbids = try parsed.positional.dropFirst().map { token -> UInt64 in
            guard let id = UInt64(token) else { throw CLIError("Invalid dbid '\(token)'") }
            return id
        }
        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        let store = IPodLibraryStore(device: device)
        let snap = try store.load()
        if let existing = snap.userPlaylists.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            _ = try store.updatePlaylist(id: existing.id, name: name, trackDBIDs: dbids)
            print("Updated playlist '\(name)' with \(dbids.count) track(s).")
        } else {
            _ = try store.createCustomPlaylist(name: name, trackDBIDs: dbids)
            print("Created playlist '\(name)' with \(dbids.count) track(s).")
        }
    }

    private static func runDeletePlaylist(_ args: [String]) throws {
        let parsed = try parseCommonFlags(args)
        guard let first = parsed.positional.first, let id = UInt64(first) else {
            throw CLIError("Usage: ipodsync-cli delete-playlist [--ipod <path>] <playlist-id>")
        }
        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        let store = IPodLibraryStore(device: device)
        _ = try store.deletePlaylist(id: id)
        print("Deleted playlist \(id).")
    }

    private static func runMigrateM4AToMP3(_ args: [String]) throws {
        let parsed = try parseCommonFlags(args)
        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        guard let ffmpegURL = LocalAudioProber.locateFFmpeg() else {
            throw CLIError("Could not locate ffmpeg binary.")
        }
        let cacheDir = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("iPod Sync/SpotifyMP3Cache", isDirectory: true)
        let store = IPodLibraryStore(device: device)
        let res = try store.migrateM4ATracksToMP3(ffmpegURL: ffmpegURL, mp3CacheDir: cacheDir)
        print("Converted \(res.convertedCount) M4A song(s) in-place to 192 kbps MP3 on \(device.displayName).")
    }

    private static func runEject(_ args: [String]) async throws {
        let parsed = try parseCommonFlags(args)
        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        if device.isSimulated {
            print("Simulated iPod '\(device.displayName)' at \(device.mountPoint.path) detached (no disk unmount required).")
            return
        }
        try await IPodLibraryStore.eject(device: device)
        print("Safely ejected \(device.displayName) (\(device.mountPoint.path)).")
    }

    private static func safeBackupName(_ raw: String) -> String {
        let cleaned = raw.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Untitled" : String(cleaned.prefix(90))
    }

    /// Organizes an existing flat Mac backup folder in place into playlist subfolders (zero USB re-copy!).
    private static func runOrganizeBackup(_ args: [String]) throws {
        let parsed = try parseCommonFlags(args)
        guard let backupPath = parsed.positional.first else {
            throw CLIError("Usage: ipodsync-cli organize-backup [--ipod <path>] <backup-folder>")
        }
        let destDir = URL(fileURLWithPath: (backupPath as NSString).expandingTildeInPath).standardizedFileURL
        let device = try resolveDevice(explicitPath: parsed.ipodPath)
        let snapshot = try IPodLibraryStore(device: device).load()
        let fm = FileManager.default

        var foldersByDBID: [UInt64: [String]] = [:]
        for pl in snapshot.userPlaylists {
            let folder = safeBackupName(pl.name)
            for memberID in pl.memberDBIDs {
                if !(foldersByDBID[memberID]?.contains(folder) ?? false) {
                    foldersByDBID[memberID, default: []].append(folder)
                }
            }
        }

        // Group tracks by expected base filename `<artist> - <title>.<ext>` so duplicate artist/title tracks (`(2)`) map cleanly
        var organizedCount = 0
        for track in snapshot.musicTracks {
            guard let ipodSrc = track.fileURL(mountPoint: device.mountPoint) else { continue }
            let artist = safeBackupName(track.artist ?? "Unknown Artist")
            let title = safeBackupName(track.title ?? ipodSrc.deletingPathExtension().lastPathComponent)
            let ext = ipodSrc.pathExtension.isEmpty ? "mp3" : ipodSrc.pathExtension

            // Find matching flat file in `destDir` root
            var matchedFlatURL: URL?
            let primary = destDir.appendingPathComponent("\(artist) - \(title).\(ext)")
            if fm.fileExists(atPath: primary.path) {
                matchedFlatURL = primary
            } else {
                for s in 2...15 {
                    let cand = destDir.appendingPathComponent("\(artist) - \(title) (\(s)).\(ext)")
                    if fm.fileExists(atPath: cand.path) {
                        matchedFlatURL = cand
                        break
                    }
                }
            }
            guard let flatFile = matchedFlatURL else { continue }

            let assigned = foldersByDBID[track.dbid]
            let subNames = (assigned?.isEmpty == false) ? assigned! : ["Unsorted Songs"]

            var firstTarget: URL?
            for (idx, subName) in subNames.enumerated() {
                let subDir = destDir.appendingPathComponent(subName, isDirectory: true)
                try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
                var target = subDir.appendingPathComponent("\(artist) - \(title).\(ext)")
                var suffix = 2
                while fm.fileExists(atPath: target.path) {
                    target = subDir.appendingPathComponent("\(artist) - \(title) (\(suffix)).\(ext)")
                    suffix += 1
                }
                if idx == 0 {
                    try fm.moveItem(at: flatFile, to: target)
                    firstTarget = target
                    organizedCount += 1
                } else if let first = firstTarget {
                    if (try? fm.linkItem(at: first, to: target)) == nil {
                        try? fm.copyItem(at: first, to: target)
                    }
                }
            }
        }
        print("Organized \(organizedCount) backed-up track(s) into playlist subfolders inside \(destDir.path).")
    }

    // MARK: - Helpers

    private struct ParsedFlags {
        var ipodPath: String?
        var playlistName: String?
        var showPlaylists: Bool = false
        var positional: [String] = []
    }

    private static func parseCommonFlags(_ args: [String], allowPlaylistFlag: Bool = false) throws -> ParsedFlags {
        var out = ParsedFlags()
        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--ipod":
                guard i + 1 < args.count else { throw CLIError("--ipod requires a path") }
                out.ipodPath = args[i + 1]
                i += 2
            case "--playlist" where allowPlaylistFlag:
                guard i + 1 < args.count else { throw CLIError("--playlist requires a name") }
                out.playlistName = args[i + 1]
                i += 2
            case "--playlists":
                out.showPlaylists = true
                i += 1
            default:
                if arg.hasPrefix("--") {
                    throw CLIError("Unknown option '\(arg)'")
                }
                out.positional.append(arg)
                i += 1
            }
        }
        return out
    }

    private static func resolveDevice(explicitPath: String?) throws -> IPodDevice {
        if let explicitPath {
            let url = URL(fileURLWithPath: (explicitPath as NSString).expandingTildeInPath).standardizedFileURL
            guard let dev = IPodDevice.detect(volume: url) else {
                throw CLIError("No iPod found at \(url.path) (missing iPod_Control directory).")
            }
            return dev
        }
        let connected = DeviceMonitor.scanVolumes()
        guard let first = connected.first else {
            throw CLIError("No mounted iPod detected under /Volumes. Pass '--ipod <path>' to target a simulated folder.")
        }
        return first
    }

    private static func collectAudioFiles(from rawPaths: [String]) throws -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []
        for raw in rawPaths {
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
                throw CLIError("File or directory not found: \(url.path)")
            }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    var dirFiles: [URL] = []
                    for case let fileURL as URL in enumerator where LocalAudioProber.isSupportedAudioFile(fileURL) {
                        dirFiles.append(fileURL)
                    }
                    results.append(contentsOf: dirFiles.sorted { $0.path < $1.path })
                }
            } else if LocalAudioProber.isSupportedAudioFile(url) {
                results.append(url)
            }
        }
        return results
    }

    private static func printUsage() {
        print("""
        ipodsync-cli — Direct Click-Wheel / 4th Gen iPod Music & Podcast Manager

        USAGE:
          ipodsync-cli init-sim <path> [--name "Elliot's iPod"]
          ipodsync-cli status [--ipod <path>]
          ipodsync-cli list [--ipod <path>] [--playlists]
          ipodsync-cli add-music [--ipod <path>] [--playlist <name>] <file-or-dir...>
          ipodsync-cli add-podcasts [--ipod <path>] <file-or-dir...>
          ipodsync-cli remove-track [--ipod <path>] <dbid...>
          ipodsync-cli eject [--ipod <path>]
        """)
    }
}

struct CLIError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
