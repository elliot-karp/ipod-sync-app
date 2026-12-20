import Foundation

// MARK: - Public Download Types

public enum TrackDownloadStage: Equatable, Sendable {
    case queued
    case matching
    case matched
    case downloading(progress: Double)
    case tagging
    case completed(fileURL: URL)
    case failed(message: String)
}

public struct DownloadedTrackFile: Sendable, Equatable {
    public let track: SpotifyTrack
    public let localFileURL: URL
    public let matchedVideoID: String
    public let matchedTitle: String

    public init(
        track: SpotifyTrack,
        localFileURL: URL,
        matchedVideoID: String,
        matchedTitle: String
    ) {
        self.track = track
        self.localFileURL = localFileURL
        self.matchedVideoID = matchedVideoID
        self.matchedTitle = matchedTitle
    }
}

public enum AudioDownloadError: LocalizedError, Sendable, Equatable {
    case noMatchingCandidate(trackTitle: String, artist: String)
    case searchFailed(detail: String)
    case downloadFailed(trackTitle: String, detail: String)
    case downloadedFileMissing(trackTitle: String)
    case normalizationFailed(trackTitle: String, detail: String)

    public var errorDescription: String? {
        switch self {
        case .noMatchingCandidate(let title, let artist):
            return "Could not find an accurate audio match on YouTube for \"\(artist) — \(title)\"."
        case .searchFailed(let detail):
            return "Audio search failed: \(detail)"
        case .downloadFailed(let title, let detail):
            return "Failed to download \"\(title)\": \(detail)"
        case .downloadedFileMissing(let title):
            return "Download finished for \"\(title)\", but no audio file was written."
        case .normalizationFailed(let title, let detail):
            return "Failed to convert \"\(title)\" into 4th Gen iPod M4A format: \(detail)"
        }
    }
}

// MARK: - Candidate Model

public struct YouTubeSearchCandidate: Sendable, Equatable {
    public let id: String
    public let title: String
    public let channel: String
    public let uploader: String?
    public let durationSeconds: Double?

    public init(
        id: String,
        title: String,
        channel: String,
        uploader: String? = nil,
        durationSeconds: Double?
    ) {
        self.id = id
        self.title = title
        self.channel = channel
        self.uploader = uploader
        self.durationSeconds = durationSeconds
    }
}

// MARK: - YouTube Audio Downloader (4th-Gen Safe M4A Pipeline)

public final class YouTubeAudioDownloader: Sendable {
    public let binaries: BundledBinaries

    private static let unwantedModifiers: [String] = [
        "live",
        "karaoke",
        "instrumental",
        "cover",
        "sped up",
        "slowed",
        "reverb",
        "8d audio",
        "nightcore",
        "remix"
    ]

    public init(binaries: BundledBinaries = .shared) {
        self.binaries = binaries
    }

    // MARK: - Candidate Scoring

    /// Scores a YouTube search candidate against a `SpotifyTrack`.
    /// Returns `nil` if the candidate's duration differs from the Spotify track's duration by more than
    /// `max(22.0, spotifySeconds * 0.20)` seconds (when `candidate.durationSeconds > 0`).
    public static func scoreCandidate(
        _ candidate: YouTubeSearchCandidate,
        for track: SpotifyTrack
    ) -> Double? {
        guard !candidate.id.isEmpty, !candidate.title.isEmpty else {
            return nil
        }

        let spotifySeconds = max(1.0, Double(track.durationMS) / 1000.0)
        let maxAllowedDiff = max(22.0, spotifySeconds * 0.20)

        var score: Double = 100.0

        if let candDuration = candidate.durationSeconds, candDuration > 0 {
            let diff = abs(candDuration - spotifySeconds)
            if diff > maxAllowedDiff {
                return nil
            }
            score -= diff * 2.5
        } else {
            // Slight penalty when flat metadata omits duration so verified-duration candidates win
            score -= 15.0
        }

        let candidateTitleLower = candidate.title.lowercased()
        let channelLower = candidate.channel.lowercased()
        let uploaderLower = (candidate.uploader ?? "").lowercased()
        let combinedChannelLower = "\(channelLower) \(uploaderLower)"
        let trackTitleLower = track.title.lowercased()
        let primaryArtistLower = track.primaryArtist.lowercased()

        // Reward YouTube Music auto-generated "- Topic" channels or "Official Audio" uploads
        let isTopicChannel = candidate.channel.hasSuffix(" - Topic")
            || (candidate.uploader?.hasSuffix(" - Topic") == true)
            || combinedChannelLower.contains(" - topic")
        let isOfficialAudio = candidateTitleLower.contains("official audio")
            || candidateTitleLower.contains("(audio)")
            || candidateTitleLower.contains("[audio]")
        if isTopicChannel || isOfficialAudio {
            score += 25.0
        }
        // Small extra tie-breaker when BOTH Topic channel and clean match
        if isTopicChannel {
            score += 5.0
        }

        // Reward artist match in candidate title or channel
        let normalizedPrimaryArtist = normalizeForComparison(primaryArtistLower)
        let normalizedCandidateTitle = normalizeForComparison(candidateTitleLower)
        let normalizedChannel = normalizeForComparison(combinedChannelLower)

        if !normalizedPrimaryArtist.isEmpty && (
            normalizedCandidateTitle.contains(normalizedPrimaryArtist)
            || normalizedChannel.contains(normalizedPrimaryArtist)
        ) {
            score += 20.0
        } else {
            // Check secondary featured artists
            for artist in track.artists.dropFirst() {
                let norm = normalizeForComparison(artist.lowercased())
                if !norm.isEmpty && (normalizedCandidateTitle.contains(norm) || normalizedChannel.contains(norm)) {
                    score += 10.0
                    break
                }
            }
        }

        // Reward track title match
        let strippedSpotifyTitle = normalizeForComparison(stripFeatSuffix(trackTitleLower))
        let fullSpotifyTitle = normalizeForComparison(trackTitleLower)
        if !fullSpotifyTitle.isEmpty && normalizedCandidateTitle.contains(fullSpotifyTitle) {
            score += 20.0
        } else if !strippedSpotifyTitle.isEmpty && normalizedCandidateTitle.contains(strippedSpotifyTitle) {
            score += 18.0
        }

        // Penalize unwanted modifiers ONLY IF that modifier does NOT appear in track.title.lowercased()
        let candidateCombinedMeta = "\(candidateTitleLower) \(channelLower)"
        for modifier in unwantedModifiers {
            if !containsModifier(modifier, in: trackTitleLower)
                && containsModifier(modifier, in: candidateCombinedMeta) {
                score -= 60.0
            }
        }

        // Mild penalty for "official music video" / "official video" vs pure audio (skits/intros)
        if !trackTitleLower.contains("video") && (
            candidateTitleLower.contains("official video")
            || candidateTitleLower.contains("official music video")
            || candidateTitleLower.contains("music video")
        ) {
            score -= 8.0
        }

        return score
    }

    /// Selects the highest-scoring candidate that passes duration verification.
    public static func selectBestCandidate(
        from candidates: [YouTubeSearchCandidate],
        for track: SpotifyTrack
    ) -> YouTubeSearchCandidate? {
        selectRankedCandidates(from: candidates, for: track, limit: 1).first
    }

    /// Returns up to `limit` distinct, duration-verified candidates sorted highest score first.
    public static func selectRankedCandidates(
        from candidates: [YouTubeSearchCandidate],
        for track: SpotifyTrack,
        limit: Int = 3
    ) -> [YouTubeSearchCandidate] {
        var scored: [(candidate: YouTubeSearchCandidate, score: Double)] = []
        var seenIDs = Set<String>()
        for candidate in candidates where seenIDs.insert(candidate.id).inserted {
            if let score = scoreCandidate(candidate, for: track) {
                scored.append((candidate, score))
            }
        }
        scored.sort { $0.score > $1.score }
        return Array(scored.prefix(max(1, limit)).map(\.candidate))
    }

    /// Produces a concise, human-readable 1-line failure summary for UI display.
    public static func friendlyFailureReason(from rawMessage: String) -> String {
        let lower = rawMessage.lowercased()
        if lower.contains("music premium") || lower.contains("premium members") {
            return "YouTube Music Premium-only upload"
        }
        if lower.contains("sign in to confirm your age") || lower.contains("age-restricted") {
            return "Age-restricted on YouTube"
        }
        if lower.contains("video unavailable") || lower.contains("not available in your country") || lower.contains("blocked it in your country") {
            return "Video unavailable or region-locked"
        }
        if lower.contains("private video") {
            return "Matched YouTube video is private"
        }
        if lower.contains("sign in to confirm you") || lower.contains("429") || lower.contains("too many requests") {
            return "YouTube rate limit — wait a moment & retry"
        }
        if lower.contains("could not find an accurate audio match") || lower.contains("no matching") {
            return "No matching song duration found on YouTube"
        }
        if lower.contains("timed out") || lower.contains("network") || lower.contains("unable to download webpage") {
            return "Network timeout — click Retry"
        }
        if lower.contains("cancelled") || lower.contains("canceled") {
            return "Cancelled"
        }
        // Strip verbose "Failed to download ...: ERROR: [youtube] id:" prefixes
        var cleaned = rawMessage
        if let errRange = cleaned.range(of: "ERROR:", options: .caseInsensitive) {
            cleaned = String(cleaned[errRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if cleaned.hasPrefix("[youtube]"), let colon = cleaned.firstIndex(of: ":") {
            cleaned = String(cleaned[cleaned.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let firstLine = cleaned.split(whereSeparator: \.isNewline).first.map(String.init) ?? cleaned
        return firstLine.isEmpty ? "Download failed — click Retry" : String(firstLine.prefix(95))
    }

    /// Checks whether a candidate is a high-confidence match (verified close duration, clean artist/title or Official/- Topic match,
    /// and free of unwanted live/cover/remix penalties) so we can skip running any secondary search.
    public static func isConfidentMatch(
        _ candidate: YouTubeSearchCandidate,
        for track: SpotifyTrack
    ) -> Bool {
        guard let dur = candidate.durationSeconds, dur > 0 else { return false }
        let spotifySeconds = max(1.0, Double(track.durationMS) / 1000.0)
        guard abs(dur - spotifySeconds) <= 10.0 else { return false }
        guard let score = scoreCandidate(candidate, for: track) else { return false }
        return score >= 118.0
    }

    // MARK: - Decoupled Match + Download Pipeline

    /// Stage 1 (8-way parallel pre-matcher): Resolves up to 3 ranked YouTube candidates for a Spotify track.
    public func matchCandidates(for track: SpotifyTrack) async throws -> [YouTubeSearchCandidate] {
        try Task.checkCancellation()
        let ytDlpURL = try binaries.resolveYtDlp()
        let ffmpegURL = try binaries.resolveFFmpeg()
        return try await findRankedYouTubeMatches(for: track, ytDlpURL: ytDlpURL, ffmpegURL: ffmpegURL)
    }

    /// Stage 2 (6-way parallel downloader): Downloads audio from pre-matched candidates (falling back automatically
    /// to candidate #2/#3 if candidate #1 fails at download time) and normalizes to 4th-Gen Apple `.m4a`.
    public func downloadMatchedTrack(
        _ track: SpotifyTrack,
        candidates: [YouTubeSearchCandidate],
        destinationDir: URL,
        stripArtwork: Bool = true,
        onStageChange: (@Sendable (TrackDownloadStage) -> Void)? = nil
    ) async throws -> DownloadedTrackFile {
        try Task.checkCancellation()
        guard !candidates.isEmpty else {
            throw AudioDownloadError.noMatchingCandidate(trackTitle: track.title, artist: track.primaryArtist)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        let ytDlpURL = try binaries.resolveYtDlp()
        let ffmpegURL = try binaries.resolveFFmpeg()

        onStageChange?(.downloading(progress: 0.0))

        var lastDownloadError: Error?
        var winningCandidate: YouTubeSearchCandidate?
        var downloadedRawURL: URL?

        let masterWorkDir = fm.temporaryDirectory
            .appendingPathComponent("ipodsync-dl-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: masterWorkDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: masterWorkDir)
        }

        for (attemptIdx, candidate) in candidates.enumerated() {
            try Task.checkCancellation()
            let attemptDir = masterWorkDir.appendingPathComponent("try-\(attemptIdx)", isDirectory: true)
            try? fm.createDirectory(at: attemptDir, withIntermediateDirectories: true)
            do {
                let raw = try await downloadRawYouTubeAudio(
                    videoID: candidate.id,
                    trackTitle: track.title,
                    workDir: attemptDir,
                    ytDlpURL: ytDlpURL,
                    ffmpegURL: ffmpegURL,
                    onProgress: { pct in
                        onStageChange?(.downloading(progress: pct))
                    }
                )
                winningCandidate = candidate
                downloadedRawURL = raw
                break
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastDownloadError = error
                try? fm.removeItem(at: attemptDir)
            }
        }

        // Lazy fallback: if Search #1 stopped early on a single confident ISRC match and that 1 upload failed to download
        // (e.g. region-locked Topic upload), run the Artist - Title Official Audio search ONLY now on failure!
        if downloadedRawURL == nil && candidates.count == 1 {
            let triedID = candidates[0].id
            let fallbackQuery = "ytsearch5:\(track.primaryArtist) - \(track.title) Official Audio"
            if let extraPool = try? await executeYtSearch(query: fallbackQuery, ytDlpURL: ytDlpURL, ffmpegURL: ffmpegURL) {
                let backups = Self.selectRankedCandidates(from: extraPool, for: track, limit: 3).filter { $0.id != triedID }
                for (bIdx, backup) in backups.enumerated() {
                    try Task.checkCancellation()
                    let attemptDir = masterWorkDir.appendingPathComponent("fallback-\(bIdx)", isDirectory: true)
                    try? fm.createDirectory(at: attemptDir, withIntermediateDirectories: true)
                    do {
                        let raw = try await downloadRawYouTubeAudio(
                            videoID: backup.id,
                            trackTitle: track.title,
                            workDir: attemptDir,
                            ytDlpURL: ytDlpURL,
                            ffmpegURL: ffmpegURL,
                            onProgress: { pct in
                                onStageChange?(.downloading(progress: pct))
                            }
                        )
                        winningCandidate = backup
                        downloadedRawURL = raw
                        break
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        lastDownloadError = error
                        try? fm.removeItem(at: attemptDir)
                    }
                }
            }
        }

        guard let rawAudioURL = downloadedRawURL, let winner = winningCandidate else {
            throw lastDownloadError ?? AudioDownloadError.noMatchingCandidate(trackTitle: track.title, artist: track.primaryArtist)
        }

        try Task.checkCancellation()
        onStageChange?(.tagging)

        let safeFilename = Self.sanitizedOutputFilename(for: track)
        let outputURL = Self.uniqueDestinationURL(in: destinationDir, preferredFilename: safeFilename)

        try await Self.normalizeToIPodMP3(
            rawAudioURL: rawAudioURL,
            outputURL: outputURL,
            track: track,
            stripArtwork: stripArtwork,
            ffmpegURL: ffmpegURL
        )

        onStageChange?(.completed(fileURL: outputURL))
        return DownloadedTrackFile(
            track: track,
            localFileURL: outputURL,
            matchedVideoID: winner.id,
            matchedTitle: winner.title
        )
    }

    // MARK: - Single & Batch Track Download Pipeline

    /// Downloads, normalizes (`ffmpeg -f ipod -movflags +faststart`), and tags a single Spotify track.
    public func downloadTrack(
        _ track: SpotifyTrack,
        destinationDir: URL,
        stripArtwork: Bool = true,
        onStageChange: (@Sendable (TrackDownloadStage) -> Void)? = nil
    ) async throws -> DownloadedTrackFile {
        onStageChange?(.matching)
        let candidates = try await matchCandidates(for: track)
        return try await downloadMatchedTrack(
            track,
            candidates: candidates,
            destinationDir: destinationDir,
            stripArtwork: stripArtwork,
            onStageChange: onStageChange
        )
    }

    /// Downloads a batch of tracks concurrently (up to `maxConcurrent` at once), preserving input order in the returned `[Result]` array
    /// and honoring structured Swift `Task` cancellation.
    public func downloadTracks(
        _ tracks: [SpotifyTrack],
        destinationDir: URL,
        maxConcurrent: Int = 6,
        stripArtwork: Bool = true,
        onStageChange: (@Sendable (String, TrackDownloadStage) -> Void)? = nil
    ) async -> [Result<DownloadedTrackFile, Error>] {
        guard !tracks.isEmpty else { return [] }
        let concurrency = max(1, min(maxConcurrent, tracks.count))

        for track in tracks {
            onStageChange?(track.id, .queued)
        }

        var orderedResults = [Result<DownloadedTrackFile, Error>?](repeating: nil, count: tracks.count)

        await withTaskGroup(of: (Int, Result<DownloadedTrackFile, Error>).self) { group in
            var nextIndex = 0

            // Seed initial worker tasks up to `concurrency`
            while nextIndex < concurrency && nextIndex < tracks.count {
                if Task.isCancelled { break }
                let idx = nextIndex
                let track = tracks[idx]
                nextIndex += 1

                group.addTask { [self] in
                    await self.runSingleBatchItem(
                        index: idx,
                        track: track,
                        destinationDir: destinationDir,
                        stripArtwork: stripArtwork,
                        onStageChange: onStageChange
                    )
                }
            }

            while let (finishedIdx, result) = await group.next() {
                orderedResults[finishedIdx] = result

                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }

                if nextIndex < tracks.count {
                    let idx = nextIndex
                    let track = tracks[idx]
                    nextIndex += 1

                    group.addTask { [self] in
                        await self.runSingleBatchItem(
                            index: idx,
                            track: track,
                            destinationDir: destinationDir,
                            stripArtwork: stripArtwork,
                            onStageChange: onStageChange
                        )
                    }
                }
            }
        }

        return orderedResults.enumerated().map { idx, existing in
            if let existing {
                return existing
            }
            let cancelledErr = CancellationError()
            onStageChange?(tracks[idx].id, .failed(message: "Cancelled"))
            return .failure(cancelledErr)
        }
    }

    private func runSingleBatchItem(
        index: Int,
        track: SpotifyTrack,
        destinationDir: URL,
        stripArtwork: Bool,
        onStageChange: (@Sendable (String, TrackDownloadStage) -> Void)?
    ) async -> (Int, Result<DownloadedTrackFile, Error>) {
        if Task.isCancelled {
            onStageChange?(track.id, .failed(message: "Cancelled"))
            return (index, .failure(CancellationError()))
        }
        do {
            let downloaded = try await downloadTrack(
                track,
                destinationDir: destinationDir,
                stripArtwork: stripArtwork,
                onStageChange: { stage in
                    onStageChange?(track.id, stage)
                }
            )
            return (index, .success(downloaded))
        } catch is CancellationError {
            onStageChange?(track.id, .failed(message: "Cancelled"))
            return (index, .failure(CancellationError()))
        } catch {
            onStageChange?(track.id, .failed(message: error.localizedDescription))
            return (index, .failure(error))
        }
    }

    // MARK: - Search Execution

    private func findRankedYouTubeMatches(
        for track: SpotifyTrack,
        ytDlpURL: URL,
        ffmpegURL: URL
    ) async throws -> [YouTubeSearchCandidate] {
        var collected: [YouTubeSearchCandidate] = []
        var seen = Set<String>()

        func appendRanked(_ pool: [YouTubeSearchCandidate]) {
            for c in Self.selectRankedCandidates(from: pool, for: track, limit: 3) where seen.insert(c.id).inserted {
                collected.append(c)
            }
        }

        // 1. Try exact ISRC query first when available
        if let rawISRC = track.isrc?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawISRC.isEmpty {
            let isrcQuery = "ytsearch5:\"\(rawISRC)\""
            if let candidates = try? await executeYtSearch(
                query: isrcQuery,
                ytDlpURL: ytDlpURL,
                ffmpegURL: ffmpegURL
            ) {
                let durationVerified = candidates.filter { ($0.durationSeconds ?? 0) > 0 }
                appendRanked(durationVerified.isEmpty ? candidates : durationVerified)
            }
        }

        // If the first result is already a verified, high-confidence match (close duration + artist/title/Official Audio),
        // go straight to downloading immediately without running a second search!
        if let best = collected.first, Self.isConfidentMatch(best, for: track) {
            return Array(collected.prefix(3))
        }

        try Task.checkCancellation()

        // 2. First search missed or wasn't confident -> run "Primary Artist - Title Official Audio"
        let artistTitleQuery = "ytsearch6:\(track.primaryArtist) - \(track.title) Official Audio"
        if let candidates = try? await executeYtSearch(
            query: artistTitleQuery,
            ytDlpURL: ytDlpURL,
            ffmpegURL: ffmpegURL
        ) {
            appendRanked(candidates)
        }

        if let best = collected.first, Self.isConfidentMatch(best, for: track) {
            return Array(collected.prefix(3))
        }

        // 3. Fallback broader search without "Official Audio" only if still empty
        if collected.isEmpty {
            let fallbackQuery = "ytsearch6:\(track.primaryArtist) \(track.title)"
            if let fallbackCandidates = try? await executeYtSearch(
                query: fallbackQuery,
                ytDlpURL: ytDlpURL,
                ffmpegURL: ffmpegURL
            ) {
                appendRanked(fallbackCandidates)
            }
        }

        guard !collected.isEmpty else {
            throw AudioDownloadError.noMatchingCandidate(trackTitle: track.title, artist: track.primaryArtist)
        }
        return Array(collected.prefix(3))
    }

    private func executeYtSearch(
        query: String,
        ytDlpURL: URL,
        ffmpegURL: URL
    ) async throws -> [YouTubeSearchCandidate] {
        let args = [
            "--dump-json",
            "--flat-playlist",
            "--no-playlist",
            "--no-warnings",
            "--skip-download",
            query
        ]
        let output = try await BundledBinaries.runProcessCapture(
            executableURL: ytDlpURL,
            arguments: args,
            extraPATHDirectory: ffmpegURL.deletingLastPathComponent()
        )
        if output.exitCode != 0 && output.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AudioDownloadError.searchFailed(
                detail: output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return Self.parseFlatSearchJSONLines(output.stdout)
    }

    static func parseFlatSearchJSONLines(_ stdout: String) -> [YouTubeSearchCandidate] {
        var results: [YouTubeSearchCandidate] = []
        let decoder = JSONDecoder()

        struct RawEntry: Decodable {
            let id: String?
            let title: String?
            let channel: String?
            let uploader: String?
            let duration: Double?
        }

        for line in stdout.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.first == "{", let data = trimmed.data(using: .utf8) else {
                continue
            }
            guard let raw = try? decoder.decode(RawEntry.self, from: data),
                  let id = raw.id, !id.isEmpty,
                  let title = raw.title, !title.isEmpty else {
                continue
            }
            let channel = raw.channel ?? raw.uploader ?? ""
            results.append(
                YouTubeSearchCandidate(
                    id: id,
                    title: title,
                    channel: channel,
                    uploader: raw.uploader,
                    durationSeconds: raw.duration
                )
            )
        }
        return results
    }

    // MARK: - Streaming yt-dlp Download With Live Percentage Parsing

    private func downloadRawYouTubeAudio(
        videoID: String,
        trackTitle: String,
        workDir: URL,
        ytDlpURL: URL,
        ffmpegURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let template = workDir.appendingPathComponent("raw.%(ext)s", isDirectory: false).path
        let videoURL = "https://www.youtube.com/watch?v=\(videoID)"
        let args = [
            "--newline",
            "--no-playlist",
            "--no-warnings",
            "--ffmpeg-location", ffmpegURL.path,
            "-f", "ba/bestaudio",
            "-o", template,
            videoURL
        ]

        let exitInfo = try await Self.runStreamingDownloadProcess(
            executableURL: ytDlpURL,
            arguments: args,
            extraPATHDirectory: ffmpegURL.deletingLastPathComponent(),
            onProgressLine: { line in
                if let pct = Self.parseYtDlpProgressPercentage(from: line) {
                    onProgress(pct)
                }
            }
        )

        guard exitInfo.exitCode == 0 else {
            let detail = exitInfo.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AudioDownloadError.downloadFailed(
                trackTitle: trackTitle,
                detail: detail.isEmpty ? "yt-dlp exited with code \(exitInfo.exitCode)" : detail
            )
        }

        let files = (try? FileManager.default.contentsOfDirectory(
            at: workDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let downloaded = files.first { url in
            let name = url.lastPathComponent
            return name.hasPrefix("raw.") && !name.hasSuffix(".part") && !name.hasSuffix(".ytdl")
        }

        guard let rawFile = downloaded else {
            throw AudioDownloadError.downloadedFileMissing(trackTitle: trackTitle)
        }

        onProgress(1.0)
        return rawFile
    }

    /// Parses `yt-dlp --newline` lines like `[download]  42.3% of    3.48MiB at    2.10MiB/s ETA 00:01` -> `0.423`.
    public static func parseYtDlpProgressPercentage(from line: String) -> Double? {
        guard line.contains("[download]"), let pctIdx = line.firstIndex(of: "%") else {
            return nil
        }
        let prefix = line[..<pctIdx]
        guard let token = prefix.split(whereSeparator: { $0 == " " || $0 == "\t" }).last,
              let value = Double(token) else {
            return nil
        }
        return min(max(value / 100.0, 0.0), 1.0)
    }

    // MARK: - 4th Gen iPod Safe 192 kbps LAME MP3 Normalization

    /// Encodes any downloaded YouTube audio stream (160 kbps Opus/WebM or AAC/M4A) directly into a 4th-Gen bulletproof
    /// `192 kbps` CBR `44.1 kHz` stereo LAME MP3 with `-1.5 dB` peak headroom and ID3v2.3 tags, completely bypassing
    /// the 2004 PortalPlayer PP5020 AAC decoder blip bug.
    public static func normalizeToIPodMP3(
        rawAudioURL: URL,
        outputURL: URL,
        track: SpotifyTrack,
        stripArtwork: Bool = true,
        ffmpegURL: URL
    ) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let tempOutURL = outputURL.deletingLastPathComponent()
            .appendingPathComponent(".\(outputURL.deletingPathExtension().lastPathComponent).\(UUID().uuidString).mp3")
        defer {
            try? fm.removeItem(at: tempOutURL)
        }

        var encodeArgs: [String] = [
            "-nostdin",
            "-y",
            "-hide_banner",
            "-loglevel", "error",
            "-i", rawAudioURL.path
        ]
        if stripArtwork {
            encodeArgs.append("-vn")
        }
        encodeArgs.append(contentsOf: [
            "-af", "volume=-1.5dB",
            "-c:a", "libmp3lame",
            "-b:a", "192k",
            "-q:a", "0",
            "-ar", "44100",
            "-ac", "2",
            "-id3v2_version", "3"
        ])
        encodeArgs.append(contentsOf: buildFFmpegMetadataArguments(for: track))
        encodeArgs.append(contentsOf: [
            "-f", "mp3",
            tempOutURL.path
        ])

        let encodeOutput = try await BundledBinaries.runProcessCapture(
            executableURL: ffmpegURL,
            arguments: encodeArgs
        )
        guard encodeOutput.exitCode == 0 else {
            throw AudioDownloadError.normalizationFailed(
                trackTitle: track.title,
                detail: encodeOutput.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        if fm.fileExists(atPath: outputURL.path) {
            _ = try fm.replaceItemAt(outputURL, withItemAt: tempOutURL)
        } else {
            try fm.moveItem(at: tempOutURL, to: outputURL)
        }
    }

    // MARK: - Legacy M4A Helper (Retained for Local FLAC/Non-Native Transcoding Tests)

    /// Converts any downloaded audio file (including YouTube's fragmented DASH `itag 140` `.m4a` or Opus/WebM)
    /// into a flat, non-fragmented Apple iPod `.m4a` (`M4A ` brand, `moov` atom at front, no `moof` fragments)
    /// compatible with 2004 4th Generation iPod (`M9268` / `A1059`) hardware decoders, writing clean iTunes metadata atoms.
    public static func normalizeToIPodM4A(
        rawAudioURL: URL,
        outputURL: URL,
        track: SpotifyTrack,
        stripArtwork: Bool = true,
        ffmpegURL: URL
    ) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let tempOutURL = outputURL.deletingLastPathComponent()
            .appendingPathComponent(".\(outputURL.deletingPathExtension().lastPathComponent).\(UUID().uuidString).m4a")
        defer {
            try? fm.removeItem(at: tempOutURL)
        }

        let metadataArgs = buildFFmpegMetadataArguments(for: track)
        let videoArgs = stripArtwork ? ["-vn"] : []

        // Step 1: Fast lossless AAC remux if source is already .m4a / AAC
        let isRawM4A = rawAudioURL.pathExtension.lowercased() == "m4a"
        var remuxSucceeded = false

        if isRawM4A {
            var remuxArgs: [String] = [
                "-y",
                "-hide_banner",
                "-loglevel", "error",
                "-i", rawAudioURL.path
            ]
            remuxArgs.append(contentsOf: videoArgs)
            remuxArgs.append(contentsOf: [
                "-c:a", "copy",
                "-movflags", "+faststart"
            ])
            remuxArgs.append(contentsOf: metadataArgs)
            remuxArgs.append(contentsOf: [
                "-f", "ipod",
                tempOutURL.path
            ])

            let remuxOutput = try await BundledBinaries.runProcessCapture(
                executableURL: ffmpegURL,
                arguments: remuxArgs
            )
            if remuxOutput.exitCode == 0,
               let size = (try? fm.attributesOfItem(atPath: tempOutURL.path)[.size] as? NSNumber)?.int64Value,
               size > 512 {
                remuxSucceeded = true
            } else {
                try? fm.removeItem(at: tempOutURL)
            }
        }

        // Step 2: Fallback 4th-Gen safe stereo 44.1 kHz 192 kbps AAC-LC encode (handles Opus/WebM/Vorbis/corrupt DASH)
        if !remuxSucceeded {
            var encodeArgs: [String] = [
                "-y",
                "-hide_banner",
                "-loglevel", "error",
                "-i", rawAudioURL.path
            ]
            encodeArgs.append(contentsOf: videoArgs)
            encodeArgs.append(contentsOf: [
                "-c:a", "aac",
                "-b:a", "192k",
                "-ar", "44100",
                "-ac", "2",
                "-movflags", "+faststart"
            ])
            encodeArgs.append(contentsOf: metadataArgs)
            encodeArgs.append(contentsOf: [
                "-f", "ipod",
                tempOutURL.path
            ])

            let encodeOutput = try await BundledBinaries.runProcessCapture(
                executableURL: ffmpegURL,
                arguments: encodeArgs
            )
            guard encodeOutput.exitCode == 0 else {
                throw AudioDownloadError.normalizationFailed(
                    trackTitle: track.title,
                    detail: encodeOutput.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
        }

        if fm.fileExists(atPath: outputURL.path) {
            _ = try fm.replaceItemAt(outputURL, withItemAt: tempOutURL)
        } else {
            try fm.moveItem(at: tempOutURL, to: outputURL)
        }
    }

    static func buildFFmpegMetadataArguments(for track: SpotifyTrack) -> [String] {
        var args: [String] = [
            "-metadata", "title=\(track.title)",
            "-metadata", "artist=\(track.artist)",
            "-metadata", "album=\(track.album)"
        ]

        let albumArtist = track.albumArtist ?? track.primaryArtist
        if !albumArtist.isEmpty {
            args.append(contentsOf: ["-metadata", "album_artist=\(albumArtist)"])
        }

        if let totalTracks = track.trackCount, totalTracks > 0 {
            args.append(contentsOf: ["-metadata", "track=\(track.trackNumber)/\(totalTracks)"])
        } else {
            args.append(contentsOf: ["-metadata", "track=\(track.trackNumber)"])
        }

        args.append(contentsOf: ["-metadata", "disc=\(track.discNumber)"])

        if let year = track.releaseYear {
            args.append(contentsOf: ["-metadata", "date=\(year)"])
        }

        if !track.id.isEmpty {
            args.append(contentsOf: ["-metadata", "comment=spotify:track:\(track.id)"])
        }

        return args
    }

    // MARK: - Internal String & Process Utilities

    private static func normalizeForComparison(_ input: String) -> String {
        let folded = input.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            return " "
        }
        return String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func stripFeatSuffix(_ lowerTitle: String) -> String {
        var result = lowerTitle
        for marker in [" (feat.", " [feat.", " - feat.", " feat.", " (ft.", " [ft.", " (with "] {
            if let range = result.range(of: marker) {
                result = String(result[..<range.lowerBound])
            }
        }
        return result
    }

    /// Word-boundary aware modifier check so `"alive"` or `"oliver"` or `"discover"` never false-triggers `"live"` or `"cover"`!
    static func containsModifier(_ modifier: String, in lowercaseText: String) -> Bool {
        let normalizedText = " \(normalizeForComparison(lowercaseText)) "
        let normalizedModifier = " \(normalizeForComparison(modifier)) "
        return normalizedText.contains(normalizedModifier)
    }

    private static func sanitizedOutputFilename(for track: SpotifyTrack) -> String {
        let rawBase = "\(track.primaryArtist) - \(track.title)"
        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleanedScalars = rawBase.unicodeScalars.map { scalar -> Character in
            if forbidden.contains(scalar) || scalar.value < 32 {
                return "_"
            }
            return Character(scalar)
        }
        var cleaned = String(cleanedScalars)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if cleaned.isEmpty {
            cleaned = track.id
        }
        if cleaned.count > 140 {
            cleaned = String(cleaned.prefix(140)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "\(cleaned).mp3"
    }

    private static func uniqueDestinationURL(in dir: URL, preferredFilename: String) -> URL {
        let fm = FileManager.default
        let candidate = dir.appendingPathComponent(preferredFilename, isDirectory: false)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        for counter in 2...999 {
            let alt = dir.appendingPathComponent("\(stem) (\(counter)).\(ext)", isDirectory: false)
            if !fm.fileExists(atPath: alt.path) {
                return alt
            }
        }
        return dir.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6)).\(ext)", isDirectory: false)
    }

    private static func runStreamingDownloadProcess(
        executableURL: URL,
        arguments: [String],
        extraPATHDirectory: URL?,
        onProgressLine: @escaping @Sendable (String) -> Void
    ) async throws -> BundledBinaries.ProcessOutput {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let basePath = env["PATH"] ?? "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        if let extraDir = extraPATHDirectory?.path {
            env["PATH"] = "\(extraDir):/opt/homebrew/bin:/usr/local/bin:\(basePath)"
        }
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                final class StreamBuffer: @unchecked Sendable {
                    let lock = NSLock()
                    var fullStdout = Data()
                    var lineAccumulator = Data()
                    var stderrData = Data()
                }
                let state = StreamBuffer()

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }

                    var completedLines: [String] = []
                    state.lock.lock()
                    state.fullStdout.append(chunk)
                    state.lineAccumulator.append(chunk)

                    while let sepIdx = state.lineAccumulator.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                        let lineData = state.lineAccumulator.subdata(in: 0..<sepIdx)
                        state.lineAccumulator.removeSubrange(0...sepIdx)
                        if let lineStr = String(data: lineData, encoding: .utf8), !lineStr.isEmpty {
                            completedLines.append(lineStr)
                        }
                    }
                    state.lock.unlock()

                    for line in completedLines {
                        onProgressLine(line)
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }
                    state.lock.lock()
                    state.stderrData.append(chunk)
                    state.lock.unlock()
                }

                process.terminationHandler = { proc in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let remErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                    state.lock.lock()
                    state.fullStdout.append(remOut)
                    state.stderrData.append(remErr)
                    let outStr = String(data: state.fullStdout, encoding: .utf8) ?? ""
                    let errStr = String(data: state.stderrData, encoding: .utf8) ?? ""
                    state.lock.unlock()

                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: BundledBinaries.ProcessOutput(
                            exitCode: proc.terminationStatus,
                            stdout: outStr,
                            stderr: errStr
                        ))
                    }
                }

                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}
