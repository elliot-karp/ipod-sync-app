//
//  LocalAudioProber.swift
//  IPodCore
//
//  Probes local audio files (.mp3, .m4a, .aac, .wav, .aiff, .flac, .ogg, .opus, etc.) via
//  macOS AVFoundation and/or bundled ffmpeg, and transcodes non-iPod formats (e.g. .flac / .ogg)
//  to iPod 4th Gen compatible 192k AAC .m4a files.
//

import Foundation
import AVFoundation
import CoreMedia

public struct ProbedAudioInfo: Sendable, Equatable {
    public var durationMS: UInt32
    public var bitrate: UInt32
    public var sampleRate: UInt32
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var genre: String?
    public var trackNumber: UInt32
    public var trackCount: UInt32
    public var discNumber: UInt32
    public var discCount: UInt32
    public var year: UInt32
    public var isLossless: Bool
    /// e.g. `"MPEG audio file"` for `.mp3`, `"AAC audio file"` for `.m4a`
    public var fileType: String
    public var fileExtension: String

    public init(
        durationMS: UInt32 = 0,
        bitrate: UInt32 = 0,
        sampleRate: UInt32 = 44100,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        albumArtist: String? = nil,
        genre: String? = nil,
        trackNumber: UInt32 = 0,
        trackCount: UInt32 = 0,
        discNumber: UInt32 = 0,
        discCount: UInt32 = 0,
        year: UInt32 = 0,
        isLossless: Bool = false,
        fileType: String = "AAC audio file",
        fileExtension: String = "m4a"
    ) {
        self.durationMS = durationMS
        self.bitrate = bitrate
        self.sampleRate = sampleRate
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.genre = genre
        self.trackNumber = trackNumber
        self.trackCount = trackCount
        self.discNumber = discNumber
        self.discCount = discCount
        self.year = year
        self.isLossless = isLossless
        self.fileType = fileType
        self.fileExtension = fileExtension
    }
}

public enum LocalAudioProber {
    public static let supportedExtensions: Set<String> = IPodFileType.nativeExtensions.union(IPodFileType.transcodableExtensions)

    public static func isSupportedAudioFile(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    public static func needsTranscoding(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        // Raw ADTS `.aac` or non-native formats like `.flac`/`.ogg` are remuxed/transcoded into `.m4a` (`ipod` container).
        if ext == "aac" { return true }
        return !IPodFileType.nativeExtensions.contains(ext)
    }

    /// Resolves the bundled or local `ffmpeg` binary path if available.
    public static func locateFFmpeg() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let env = ProcessInfo.processInfo.environment["IPODSYNC_FFMPEG_PATH"], !env.isEmpty {
            candidates.append(URL(fileURLWithPath: env))
        }
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("bin/ffmpeg"))
            candidates.append(resURL.appendingPathComponent("ffmpeg"))
        }
        let execDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "").deletingLastPathComponent()
        candidates.append(execDir.appendingPathComponent("ffmpeg"))
        candidates.append(execDir.appendingPathComponent("../Resources/bin/ffmpeg").standardizedFileURL)

        // Walk up from #filePath during `swift test` / `swift run` in development
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // IPodCore
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // repo root
        candidates.append(sourceRoot.appendingPathComponent("Resources/bin/ffmpeg"))
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/ffmpeg"))

        for url in candidates where fm.isExecutableFile(atPath: url.path) {
            return url
        }
        return nil
    }

    /// Synchronously probes an audio file on macOS (safe to call from synchronous or async contexts).
    public static func probe(url: URL) throws -> ProbedAudioInfo {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            throw IPodDBError.io("Audio file does not exist: \(url.path)")
        }

        let ext = url.pathExtension.lowercased()
        let box = ProbeResultBox()
        let sem = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            let info = await probeWithAVFoundation(url: url)
            box.set(info)
            sem.signal()
        }
        sem.wait()

        var info = box.get() ?? ProbedAudioInfo()
        let typeInfo = IPodFileType.info(forExtension: ext, isLossless: info.isLossless)
        info.fileExtension = typeInfo.ext
        info.fileType = typeInfo.description

        // Fall back to ffmpeg stderr parsing if AVFoundation couldn't decode the container (e.g. .ogg / .opus / .wma or odd .flac).
        if info.durationMS == 0, let ffmpeg = locateFFmpeg() {
            let ffInfo = probeWithFFmpeg(url: url, ffmpegURL: ffmpeg)
            if ffInfo.durationMS > 0 { info.durationMS = ffInfo.durationMS }
            if info.bitrate == 0 && ffInfo.bitrate > 0 { info.bitrate = ffInfo.bitrate }
            if ffInfo.sampleRate > 0 { info.sampleRate = ffInfo.sampleRate }
            if info.title == nil { info.title = ffInfo.title }
            if info.artist == nil { info.artist = ffInfo.artist }
            if info.album == nil { info.album = ffInfo.album }
            if info.albumArtist == nil { info.albumArtist = ffInfo.albumArtist }
            if info.genre == nil { info.genre = ffInfo.genre }
            if info.trackNumber == 0 { info.trackNumber = ffInfo.trackNumber }
            if info.trackCount == 0 { info.trackCount = ffInfo.trackCount }
            if info.year == 0 { info.year = ffInfo.year }
        }

        if info.bitrate == 0, info.durationMS > 0,
           let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize), fileSize > 0 {
            info.bitrate = UInt32(max(1, Int((Double(fileSize) * 8.0 / Double(info.durationMS)).rounded())))
        }
        if info.sampleRate == 0 {
            info.sampleRate = 44100
        }
        return info
    }

    /// Transcodes a non-iPod audio file (e.g. `.flac`, `.ogg`, `.opus`, `.aac`) to a temporary `.m4a`
    /// (`192k AAC`, `-vn`, `-movflags +faststart`, `-f ipod`) and returns the temporary file URL.
    public static func transcodeToIPodM4A(sourceURL: URL, destinationURL: URL? = nil) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw IPodDBError.io("Source audio file not found for transcoding: \(sourceURL.path)")
        }

        let targetURL = destinationURL ?? fm.temporaryDirectory
            .appendingPathComponent("ipodsync-transcode-\(UUID().uuidString)")
            .appendingPathExtension("m4a")

        try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: targetURL.path) {
            try? fm.removeItem(at: targetURL)
        }

        if let ffmpeg = locateFFmpeg() {
            let args = [
                "-y",
                "-nostdin",
                "-i", sourceURL.path,
                "-vn",
                "-c:a", "aac",
                "-b:a", "192k",
                "-ar", "44100",
                "-movflags", "+faststart",
                "-f", "ipod",
                targetURL.path
            ]
            let result = try runProcess(executableURL: ffmpeg, arguments: args)
            if result.exitCode == 0, fm.fileExists(atPath: targetURL.path) {
                return targetURL
            }
            throw IPodDBError.io("ffmpeg transcode failed (exit \(result.exitCode)) for \(sourceURL.lastPathComponent): \(result.stderr)")
        }

        // Fallback to AVAssetExportSession when ffmpeg is not present
        let errBox = ErrorBox()
        let sem = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            do {
                let asset = AVURLAsset(url: sourceURL)
                guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                    throw IPodDBError.unsupported("Cannot transcode \(sourceURL.lastPathComponent) without ffmpeg.")
                }
                session.outputURL = targetURL
                session.outputFileType = .m4a
                session.metadata = try? await asset.load(.metadata)
                await session.export()
                if let error = session.error {
                    throw error
                }
                if session.status != .completed {
                    throw IPodDBError.io("AVAssetExportSession failed with status \(session.status.rawValue)")
                }
            } catch {
                errBox.set(error)
            }
            sem.signal()
        }
        sem.wait()

        if let err = errBox.get() {
            throw err
        }
        return targetURL
    }

    // MARK: - AVFoundation Inspector

    private static func probeWithAVFoundation(url: URL) async -> ProbedAudioInfo {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        var md = ProbedAudioInfo()

        if let duration = try? await asset.load(.duration), duration.isNumeric {
            let secs = CMTimeGetSeconds(duration)
            if secs.isFinite && secs > 0 {
                md.durationMS = UInt32(max(0, Int((secs * 1000.0).rounded())))
            }
        }

        if let track = (try? await asset.loadTracks(withMediaType: .audio))?.first {
            if let descs = try? await track.load(.formatDescriptions),
               let desc = descs.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                if asbd.mSampleRate > 0 {
                    md.sampleRate = UInt32(asbd.mSampleRate.rounded())
                }
                if asbd.mFormatID == kAudioFormatAppleLossless
                    || asbd.mFormatID == kAudioFormatFLAC
                    || asbd.mFormatID == kAudioFormatLinearPCM {
                    md.isLossless = true
                }
            }
            if let rate = try? await track.load(.estimatedDataRate), rate > 0 {
                md.bitrate = UInt32(max(1, Int((rate / 1000.0).rounded())))
            }
        }

        var items: [AVMetadataItem] = []
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for f in formats {
                if let fItems = try? await asset.loadMetadata(for: f) {
                    items.append(contentsOf: fItems)
                }
            }
        }
        if let common = try? await asset.load(.commonMetadata) {
            items.append(contentsOf: common)
        }

        for item in items {
            let id = item.identifier
            let key = item.commonKey

            func str() async -> String? {
                if let s = try? await item.load(.stringValue) {
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : trimmed
                }
                if let v = (try? await item.load(.value)) as? NSNumber {
                    return v.stringValue
                }
                return nil
            }

            func pair() async -> (UInt32, UInt32)? {
                if let d = try? await item.load(.dataValue), d.count >= 6 {
                    let b = [UInt8](d)
                    let n = UInt32(b[2]) << 8 | UInt32(b[3])
                    let total = UInt32(b[4]) << 8 | UInt32(b[5])
                    if n > 0 || total > 0 { return (n, total) }
                }
                if let s = await str() {
                    let parts = s.split(separator: "/")
                    let n = UInt32(parts.first?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
                    let total = parts.count > 1 ? (UInt32(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0) : 0
                    if n > 0 || total > 0 { return (n, total) }
                }
                if let n = try? await item.load(.numberValue), n.intValue > 0 {
                    return (UInt32(n.intValue), 0)
                }
                return nil
            }

            switch id {
            case .commonIdentifierTitle, .id3MetadataTitleDescription, .iTunesMetadataSongName:
                if md.title == nil { md.title = await str() }
            case .commonIdentifierArtist, .id3MetadataLeadPerformer, .iTunesMetadataArtist:
                if md.artist == nil { md.artist = await str() }
            case .commonIdentifierAlbumName, .id3MetadataAlbumTitle, .iTunesMetadataAlbum:
                if md.album == nil { md.album = await str() }
            case .id3MetadataBand, .iTunesMetadataAlbumArtist:
                if md.albumArtist == nil { md.albumArtist = await str() }
            case .id3MetadataContentType, .iTunesMetadataUserGenre, .iTunesMetadataPredefinedGenre, .commonIdentifierType:
                if md.genre == nil {
                    if id == .iTunesMetadataPredefinedGenre, let n = try? await item.load(.numberValue) {
                        md.genre = ID3GenreTable.name(forIndex: n.intValue - 1)
                    } else if let s = await str() {
                        md.genre = ID3GenreTable.normalize(s)
                    }
                }
            case .id3MetadataYear, .id3MetadataRecordingTime, .iTunesMetadataReleaseDate, .commonIdentifierCreationDate:
                if md.year == 0, let s = await str(), let y = UInt32(s.prefix(4)), y > 0 {
                    md.year = y
                }
            case .id3MetadataTrackNumber, .iTunesMetadataTrackNumber:
                if md.trackNumber == 0, let p = await pair() {
                    md.trackNumber = p.0
                    if p.1 > 0 { md.trackCount = p.1 }
                }
            case .id3MetadataPartOfASet, .iTunesMetadataDiscNumber:
                if md.discNumber == 0, let p = await pair() {
                    md.discNumber = p.0
                    if p.1 > 0 { md.discCount = p.1 }
                }
            default:
                if let vk = (item.key as? String)?.uppercased(),
                   item.keySpace == .init(rawValue: "vorb") || item.identifier?.rawValue.hasPrefix("vorb/") == true {
                    switch vk {
                    case "TITLE": if md.title == nil { md.title = await str() }
                    case "ARTIST": if md.artist == nil { md.artist = await str() }
                    case "ALBUM": if md.album == nil { md.album = await str() }
                    case "ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST":
                        if md.albumArtist == nil { md.albumArtist = await str() }
                    case "GENRE": if md.genre == nil { md.genre = await str() }
                    case "DATE", "YEAR", "ORIGINALDATE":
                        if md.year == 0, let s = await str(), let y = UInt32(s.prefix(4)) { md.year = y }
                    case "TRACKNUMBER":
                        if md.trackNumber == 0, let p = await pair() {
                            md.trackNumber = p.0
                            if p.1 > 0 { md.trackCount = p.1 }
                        }
                    case "TRACKTOTAL", "TOTALTRACKS":
                        if md.trackCount == 0, let s = await str(), let n = UInt32(s) { md.trackCount = n }
                    case "DISCNUMBER":
                        if md.discNumber == 0, let p = await pair() {
                            md.discNumber = p.0
                            if p.1 > 0 { md.discCount = p.1 }
                        }
                    default: break
                    }
                    continue
                }
                if key == .commonKeyTitle, md.title == nil { md.title = await str() }
                else if key == .commonKeyArtist, md.artist == nil { md.artist = await str() }
                else if key == .commonKeyAlbumName, md.album == nil { md.album = await str() }
                else if let raw = id?.rawValue, raw.hasSuffix("TPE2"), md.albumArtist == nil {
                    md.albumArtist = await str()
                }
            }
        }
        return md
    }

    // MARK: - FFmpeg Fallback Inspector

    private static func probeWithFFmpeg(url: URL, ffmpegURL: URL) -> ProbedAudioInfo {
        var md = ProbedAudioInfo()
        guard let res = try? runProcess(executableURL: ffmpegURL, arguments: ["-hide_banner", "-nostdin", "-i", url.path]) else {
            return md
        }
        let text = res.stderr
        var inMetadata = false
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "Metadata:" {
                inMetadata = true
                continue
            }
            if trimmed.hasPrefix("Duration:") {
                inMetadata = false
                // e.g. "Duration: 00:03:45.12, start: 0.000000, bitrate: 192 kb/s"
                if let durRange = trimmed.range(of: "Duration:") {
                    let after = trimmed[durRange.upperBound...].trimmingCharacters(in: .whitespaces)
                    let timeToken = after.split(separator: ",").first.map(String.init) ?? ""
                    let parts = timeToken.split(separator: ":")
                    if parts.count == 3,
                       let h = Double(parts[0]),
                       let m = Double(parts[1]),
                       let s = Double(parts[2]) {
                        let totalMs = ((h * 3600.0) + (m * 60.0) + s) * 1000.0
                        if totalMs > 0 { md.durationMS = UInt32(totalMs.rounded()) }
                    }
                }
                if let brRange = trimmed.range(of: "bitrate:") {
                    let after = trimmed[brRange.upperBound...].trimmingCharacters(in: .whitespaces)
                    if let kb = after.split(separator: " ").first, let val = UInt32(kb) {
                        md.bitrate = val
                    }
                }
                continue
            }
            if trimmed.hasPrefix("Stream #") && trimmed.contains("Audio:") {
                inMetadata = false
                // Look for "44100 Hz" or "48000 Hz"
                let segments = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                for seg in segments where seg.hasSuffix("Hz") {
                    if let numStr = seg.split(separator: " ").first, let hz = UInt32(numStr), hz > 0 {
                        md.sampleRate = hz
                    }
                }
                continue
            }
            if inMetadata, let colon = trimmed.firstIndex(of: ":") {
                let k = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                guard !v.isEmpty else { continue }
                switch k {
                case "title": if md.title == nil { md.title = v }
                case "artist": if md.artist == nil { md.artist = v }
                case "album": if md.album == nil { md.album = v }
                case "album_artist", "albumartist": if md.albumArtist == nil { md.albumArtist = v }
                case "genre": if md.genre == nil { md.genre = ID3GenreTable.normalize(v) }
                case "track", "tracknumber":
                    let parts = v.split(separator: "/")
                    if let n = UInt32(parts.first ?? "") { md.trackNumber = n }
                    if parts.count > 1, let c = UInt32(parts[1]) { md.trackCount = c }
                case "date", "year":
                    if md.year == 0, let y = UInt32(v.prefix(4)) { md.year = y }
                default: break
                }
            }
        }
        return md
    }

    // MARK: - Subprocess Helper

    struct ProcessResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    static func runProcess(executableURL: URL, arguments: [String]) throws -> ProcessResult {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        try process.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return ProcessResult(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }
}

private final class ProbeResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: ProbedAudioInfo?

    func set(_ v: ProbedAudioInfo) {
        lock.lock()
        value = v
        lock.unlock()
    }

    func get() -> ProbedAudioInfo? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private final class ErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var error: Error?

    func set(_ e: Error) {
        lock.lock()
        error = e
        lock.unlock()
    }

    func get() -> Error? {
        lock.lock()
        defer { lock.unlock() }
        return error
    }
}

enum ID3GenreTable {
    static let names: [String] = [
        "Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal", "New Age", "Oldies", "Other", "Pop", "R&B",
        "Rap", "Reggae", "Rock", "Techno", "Industrial", "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack", "Euro-Techno", "Ambient",
        "Trip-Hop", "Vocal", "Jazz+Funk", "Fusion", "Trance", "Classical", "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise",
        "AlternRock", "Bass", "Soul", "Punk", "Space", "Meditative", "Instrumental Pop", "Instrumental Rock", "Ethnic", "Gothic", "Darkwave",
        "Techno-Industrial", "Electronic", "Pop-Folk", "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta", "Top 40", "Christian Rap",
        "Pop/Funk", "Jungle", "Native American", "Cabaret", "New Wave", "Psychadelic", "Rave", "Showtunes", "Trailer", "Lo-Fi", "Tribal", "Acid Punk",
        "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock", "Folk", "Folk-Rock", "National Folk", "Swing", "Fast Fusion", "Bebob",
        "Latin", "Revival", "Celtic", "Bluegrass", "Avantgarde", "Gothic Rock", "Progressive Rock", "Psychedelic Rock", "Symphonic Rock", "Slow Rock",
        "Big Band", "Chorus", "Easy Listening", "Acoustic", "Humour", "Speech", "Chanson", "Opera", "Chamber Music", "Sonata", "Symphony", "Booty Bass",
        "Primus", "Porn Groove", "Satire", "Slow Jam", "Club", "Tango", "Samba", "Folklore", "Ballad", "Power Ballad", "Rhythmic Soul", "Freestyle",
        "Duet", "Punk Rock", "Drum Solo", "A capella", "Euro-House", "Dance Hall"
    ]

    static func name(forIndex i: Int) -> String? {
        guard i >= 0, i < names.count else { return nil }
        return names[i]
    }

    static func normalize(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("("),
           let close = trimmed.firstIndex(of: ")"),
           let n = Int(trimmed[trimmed.index(after: trimmed.startIndex)..<close]) {
            let rest = trimmed[trimmed.index(after: close)...].trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return rest }
            return name(forIndex: n) ?? trimmed
        }
        if let n = Int(trimmed), let name = name(forIndex: n) { return name }
        return trimmed
    }
}
