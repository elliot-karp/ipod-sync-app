import Foundation
import AppKit
import CryptoKit

/// Persistent Mac-side cover art disk + memory cache (`~/Library/Caches/iPod Sync/ArtworkCache/`).
/// Enables instant offline album thumbnails for iPod tracks, Now Playing bar, and color-iPod `ArtworkDB` generation.
final class ArtworkDiskCache: @unchecked Sendable {
    static let shared = ArtworkDiskCache()

    let cacheDir: URL
    private let memoryCache = NSCache<NSString, NSImage>()
    private let inFlightLock = NSLock()
    private var inFlightURLs = Set<String>()

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base
            .appendingPathComponent("iPod Sync", isDirectory: true)
            .appendingPathComponent("ArtworkCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheDir = dir
        self.memoryCache.countLimit = 800
    }

    func cachedFileURL(for remoteURL: URL) -> URL {
        if remoteURL.isFileURL { return remoteURL }
        let digest = SHA256.hash(data: Data(remoteURL.absoluteString.utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent("\(hex).jpg")
    }

    func cachedImage(for remoteURL: URL) -> NSImage? {
        let key = remoteURL.absoluteString as NSString
        if let mem = memoryCache.object(forKey: key) {
            return mem
        }
        let fileURL = cachedFileURL(for: remoteURL)
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let img = NSImage(contentsOf: fileURL) else {
            return nil
        }
        memoryCache.setObject(img, forKey: key)
        return img
    }

    private func claimInFlight(_ urlStr: String) -> Bool {
        inFlightLock.lock()
        defer { inFlightLock.unlock() }
        return inFlightURLs.insert(urlStr).inserted
    }

    private func releaseInFlight(_ urlStr: String) {
        inFlightLock.lock()
        inFlightURLs.remove(urlStr)
        inFlightLock.unlock()
    }

    /// Downloads `remoteURL` to disk cache if not already present, returning the local cached file URL.
    @discardableResult
    func ensureCachedFile(for remoteURL: URL) async -> URL? {
        if remoteURL.isFileURL {
            return FileManager.default.fileExists(atPath: remoteURL.path) ? remoteURL : nil
        }
        let dest = cachedFileURL(for: remoteURL)
        if FileManager.default.fileExists(atPath: dest.path) {
            return dest
        }

        let urlStr = remoteURL.absoluteString
        let alreadyRunning = !claimInFlight(urlStr)

        if alreadyRunning {
            // Brief wait if another row already requested the exact same album cover
            for _ in 0..<15 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                if FileManager.default.fileExists(atPath: dest.path) {
                    return dest
                }
            }
            return FileManager.default.fileExists(atPath: dest.path) ? dest : nil
        }

        defer {
            releaseInFlight(urlStr)
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: remoteURL)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard data.count > 128, let img = NSImage(data: data) else { return nil }
            let tmp = cacheDir.appendingPathComponent(".\(UUID().uuidString).tmp")
            try data.write(to: tmp, options: .atomic)
            if FileManager.default.fileExists(atPath: dest.path) {
                _ = try? FileManager.default.replaceItemAt(dest, withItemAt: tmp)
            } else {
                try? FileManager.default.moveItem(at: tmp, to: dest)
            }
            memoryCache.setObject(img, forKey: urlStr as NSString)
            return dest
        } catch {
            return nil
        }
    }
}
