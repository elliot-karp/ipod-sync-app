import Foundation
import AVFoundation
import Combine
import IPodCore

@MainActor
final class AudioPlayerManager: ObservableObject {
    @Published private(set) var currentTrack: IPodTrack?
    @Published private(set) var queue: [IPodTrack] = []
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var playbackRate: Float = 1.0 {
        didSet {
            if isPlaying {
                player?.rate = playbackRate
            }
        }
    }
    @Published var volume: Float = 0.85 {
        didSet {
            player?.volume = volume
        }
    }

    private var player: AVPlayer?
    private var timeObserverToken: Any?
    private var endObserver: NSObjectProtocol?
    private var activeMountPoint: URL?
    /// Direct local file URLs for Mac-cached tracks (`dbid -> localFileURL`), allowing seamless Next/Prev across mixed iPod + Mac-cached queues!
    private var localFileURLByDBID: [UInt64: URL] = [:]

    deinit {
        if let player, let timeObserverToken {
            player.removeTimeObserver(timeObserverToken)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }

    func setSnapshotPlayback(track: IPodTrack?, isPlaying: Bool = true, currentTime: Double = 74, duration: Double = 218) {
        self.currentTrack = track
        self.isPlaying = track != nil && isPlaying
        self.currentTime = currentTime
        self.duration = duration
    }

    func isCurrent(_ track: IPodTrack) -> Bool {
        currentTrack?.dbid == track.dbid
    }

    var canStepPrevious: Bool {
        !queue.isEmpty && currentTrack != nil
    }

    var canStepNext: Bool {
        guard let current = currentTrack,
              let idx = queue.firstIndex(where: { $0.dbid == current.dbid }) else { return false }
        return idx + 1 < queue.count
    }

    func play(
        track: IPodTrack,
        in contextQueue: [IPodTrack],
        mountPoint: URL?,
        localURLOverrides: [UInt64: URL] = [:],
        onError: ((String) -> Void)? = nil
    ) {
        if currentTrack?.dbid == track.dbid, player != nil {
            togglePlayPause()
            return
        }

        let mergedOverrides = self.localFileURLByDBID.merging(localURLOverrides) { _, new in new }
        guard let fileURL = resolvePlayableURL(for: track, mountPoint: mountPoint, overrides: mergedOverrides) else {
            onError?("Audio file not found (\(track.title ?? track.ipodPath))")
            return
        }

        tearDownPlayerOnly()

        self.activeMountPoint = mountPoint
        self.localFileURLByDBID = mergedOverrides
        self.queue = contextQueue.isEmpty ? [track] : contextQueue
        self.currentTrack = track
        self.currentTime = 0
        self.duration = max(1.0, Double(track.durationMs) / 1000.0)
        if !track.isPodcast {
            self.playbackRate = 1.0
        }

        let item = AVPlayerItem(url: fileURL)
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.volume = volume
        self.player = avPlayer

        if track.isPodcast, track.bookmarkTimeMs > 2000,
           Double(track.bookmarkTimeMs) < Double(track.durationMs) - 5000 {
            let cm = CMTime(seconds: Double(track.bookmarkTimeMs) / 1000.0, preferredTimescale: 600)
            avPlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
            self.currentTime = Double(track.bookmarkTimeMs) / 1000.0
        }

        let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let secs = CMTimeGetSeconds(time)
                if secs.isFinite && secs >= 0 {
                    self.currentTime = secs
                }
                if let itemDur = self.player?.currentItem?.duration {
                    let d = CMTimeGetSeconds(itemDur)
                    if d.isFinite && d > 0.5 {
                        self.duration = d
                    }
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTrackEnded()
            }
        }

        avPlayer.playImmediately(atRate: playbackRate)
        self.isPlaying = true
    }

    func playDirectLocalFile(
        track: IPodTrack,
        fileURL: URL,
        in contextQueue: [IPodTrack] = [],
        mountPoint: URL? = nil,
        localURLOverrides: [UInt64: URL] = [:],
        onError: ((String) -> Void)? = nil
    ) {
        var overrides = localURLOverrides
        overrides[track.dbid] = fileURL
        play(
            track: track,
            in: contextQueue.isEmpty ? [track] : contextQueue,
            mountPoint: mountPoint,
            localURLOverrides: overrides,
            onError: onError
        )
    }

    func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
        }
    }

    func seek(toFraction fraction: Double) {
        guard let player, duration > 0 else { return }
        let clamped = min(1.0, max(0.0, fraction))
        let targetSeconds = clamped * duration
        currentTime = targetSeconds
        let cm = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(by deltaSeconds: Double) {
        guard duration > 0 else { return }
        let next = min(duration, max(0, currentTime + deltaSeconds))
        seek(toFraction: next / duration)
    }

    func playNext() {
        guard let current = currentTrack else { return }
        guard let idx = queue.firstIndex(where: { $0.dbid == current.dbid }), idx + 1 < queue.count else {
            isPlaying = false
            seek(toFraction: 0)
            player?.pause()
            return
        }
        let nextTrack = queue[idx + 1]
        let mount = activeMountPoint
        let overrides = localFileURLByDBID
        let currentQueue = queue
        currentTrack = nil // force load even if duplicate entry
        play(track: nextTrack, in: currentQueue, mountPoint: mount, localURLOverrides: overrides)
    }

    func playPrevious() {
        guard let current = currentTrack else { return }
        if currentTime > 3.5 {
            seek(toFraction: 0)
            if !isPlaying {
                player?.playImmediately(atRate: playbackRate)
                isPlaying = true
            }
            return
        }
        guard let idx = queue.firstIndex(where: { $0.dbid == current.dbid }), idx > 0 else {
            seek(toFraction: 0)
            if !isPlaying {
                player?.playImmediately(atRate: playbackRate)
                isPlaying = true
            }
            return
        }
        let prevTrack = queue[idx - 1]
        let mount = activeMountPoint
        let overrides = localFileURLByDBID
        let currentQueue = queue
        currentTrack = nil
        play(track: prevTrack, in: currentQueue, mountPoint: mount, localURLOverrides: overrides)
    }

    /// Completely stops playback and releases open file descriptors on the iPod volume (critical before eject/delete).
    func stop() {
        tearDownPlayerOnly()
        currentTrack = nil
        queue = []
        activeMountPoint = nil
        localFileURLByDBID = [:]
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    private func handleTrackEnded() {
        guard let current = currentTrack,
              let idx = queue.firstIndex(where: { $0.dbid == current.dbid }),
              idx + 1 < queue.count else {
            isPlaying = false
            seek(toFraction: 0)
            return
        }
        let nextTrack = queue[idx + 1]
        let mount = activeMountPoint
        let overrides = localFileURLByDBID
        let currentQueue = queue
        currentTrack = nil
        play(track: nextTrack, in: currentQueue, mountPoint: mount, localURLOverrides: overrides)
    }

    private func tearDownPlayerOnly() {
        player?.pause()
        if let player, let timeObserverToken {
            player.removeTimeObserver(timeObserverToken)
        }
        timeObserverToken = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func resolvePlayableURL(
        for track: IPodTrack,
        mountPoint: URL?,
        overrides: [UInt64: URL]
    ) -> URL? {
        if let directLocal = overrides[track.dbid],
           FileManager.default.fileExists(atPath: directLocal.path) {
            return directLocal
        }
        if let mountPoint {
            return resolveFileURL(for: track, mountPoint: mountPoint)
        }
        return nil
    }

    /// Resolves colon-separated `:iPod_Control:Music:F26:BETA.mp3` with case-insensitive fallback for FAT32 volumes.
    private func resolveFileURL(for track: IPodTrack, mountPoint: URL) -> URL? {
        let fm = FileManager.default
        if let direct = track.fileURL(mountPoint: mountPoint), fm.fileExists(atPath: direct.path) {
            return direct
        }
        let components = track.ipodPath
            .split(separator: ":")
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !components.isEmpty else { return nil }

        var cursor = mountPoint
        for comp in components {
            let exact = cursor.appendingPathComponent(comp)
            if fm.fileExists(atPath: exact.path) {
                cursor = exact
                continue
            }
            guard let siblings = try? fm.contentsOfDirectory(at: cursor, includingPropertiesForKeys: nil),
                  let match = siblings.first(where: { $0.lastPathComponent.caseInsensitiveCompare(comp) == .orderedSame }) else {
                return nil
            }
            cursor = match
        }
        return fm.fileExists(atPath: cursor.path) ? cursor : nil
    }
}
