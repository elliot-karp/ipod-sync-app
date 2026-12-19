import Foundation
import AppKit

struct GitHubReleaseAssetInfo: Sendable, Equatable {
    let name: String
    let downloadURL: URL
    let sizeBytes: Int64
}

struct GitHubReleaseInfo: Sendable, Equatable {
    let tagName: String
    let versionString: String
    let releaseNotes: String
    let htmlURL: URL
    let publishedAt: String?
    let dmgAsset: GitHubReleaseAssetInfo?
    let zipAsset: GitHubReleaseAssetInfo?

    var installableAsset: GitHubReleaseAssetInfo? {
        dmgAsset ?? zipAsset
    }
}

enum AppUpdaterError: LocalizedError {
    case invalidRepoSlug
    case releaseNotFound(String)
    case httpStatus(Int)
    case noInstallableAsset
    case mountFailed(String)
    case appBundleNotFoundInUpdate
    case replaceFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidRepoSlug:
            return "Enter a valid GitHub repository in owner/repo format (e.g. elliot-karp/ipod-sync-app)."
        case .releaseNotFound(let repo):
            return "No published GitHub Releases found yet on \(repo)."
        case .httpStatus(let code):
            return "GitHub Releases API returned HTTP \(code)."
        case .noInstallableAsset:
            return "Latest GitHub release does not have a .dmg or .zip app bundle attached."
        case .mountFailed(let detail):
            return "Could not mount downloaded update DMG: \(detail)"
        case .appBundleNotFoundInUpdate:
            return "Could not find 'iPod Sync.app' inside the downloaded update."
        case .replaceFailed(let detail):
            return "Could not install updated app bundle: \(detail)"
        }
    }
}

enum AppUpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case updateAvailable(GitHubReleaseInfo)
    case downloading(version: String)
    case installing(version: String)
    case error(String)
}

enum YtDlpUpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(version: String)
    case updateAvailable(latestVersion: String)
    case updating(targetVersion: String)
    case error(String)
}

@MainActor
final class AppUpdateManager: ObservableObject {
    static let autoCheckAppDefaultsKey = "updates.autoCheckAppOnLaunch"
    static let autoUpdateYtDlpDefaultsKey = "updates.autoUpdateYtDlpOnLaunch"
    static let githubRepoSlug = "elliot-karp/ipod-sync-app"

    @Published var autoCheckAppUpdates: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckAppUpdates, forKey: Self.autoCheckAppDefaultsKey)
        }
    }

    @Published var autoUpdateYtDlp: Bool {
        didSet {
            UserDefaults.standard.set(autoUpdateYtDlp, forKey: Self.autoUpdateYtDlpDefaultsKey)
        }
    }

    @Published private(set) var status: AppUpdateStatus = .idle
    @Published var ytDlpStatus: YtDlpUpdateStatus = .idle
    @Published private(set) var latestRelease: GitHubReleaseInfo?
    @Published var ytDlpVersion: String = "—"

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.autoCheckAppDefaultsKey) == nil {
            defaults.set(true, forKey: Self.autoCheckAppDefaultsKey)
        }
        if defaults.object(forKey: Self.autoUpdateYtDlpDefaultsKey) == nil {
            defaults.set(true, forKey: Self.autoUpdateYtDlpDefaultsKey)
        }
        self.autoCheckAppUpdates = defaults.bool(forKey: Self.autoCheckAppDefaultsKey)
        self.autoUpdateYtDlp = defaults.bool(forKey: Self.autoUpdateYtDlpDefaultsKey)
    }

    var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    var currentBuildNumber: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    var currentAppBundleURL: URL {
        Bundle.main.bundleURL
    }

    var isInstalledAsAppBundle: Bool {
        currentAppBundleURL.pathExtension.lowercased() == "app"
    }

    /// Checks GitHub Releases (`https://api.github.com/repos/elliot-karp/ipod-sync-app/releases/latest`) for a newer version.
    func checkForAppUpdates(silentIfNoRelease: Bool = false) async {
        let slug = Self.githubRepoSlug
        status = .checking
        guard let apiURL = URL(string: "https://api.github.com/repos/\(slug)/releases/latest") else {
            status = .error(AppUpdaterError.invalidRepoSlug.localizedDescription)
            return
        }

        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("iPodSync/\(currentAppVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                status = .error("Invalid response from GitHub.")
                return
            }
            if http.statusCode == 404 {
                if silentIfNoRelease {
                    status = .idle
                } else {
                    status = .error(AppUpdaterError.releaseNotFound(slug).localizedDescription)
                }
                return
            }
            guard (200...299).contains(http.statusCode) else {
                if silentIfNoRelease {
                    status = .idle
                } else {
                    status = .error(AppUpdaterError.httpStatus(http.statusCode).localizedDescription)
                }
                return
            }

            let release = try Self.parseReleaseJSON(data)
            self.latestRelease = release

            if Self.isRemoteVersionNewer(remote: release.versionString, local: currentAppVersion) {
                status = .updateAvailable(release)
            } else {
                status = .upToDate(currentVersion: currentAppVersion)
            }
        } catch {
            if silentIfNoRelease {
                status = .idle
            } else {
                status = .error(error.localizedDescription)
            }
        }
    }

    /// Downloads the `.dmg` (or `.zip`) from GitHub Releases, strips macOS Gatekeeper quarantine,
    /// swaps `iPod Sync.app` in place, and relaunches automatically!
    func downloadAndInstallUpdate(_ release: GitHubReleaseInfo) async throws {
        guard let asset = release.installableAsset else {
            throw AppUpdaterError.noInstallableAsset
        }

        // If running from raw `swift run` instead of `.app`, open the release page / download in browser
        guard isInstalledAsAppBundle else {
            NSWorkspace.shared.open(asset.downloadURL)
            return
        }

        status = .downloading(version: release.versionString)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipodsync-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let downloadedFile = tempRoot.appendingPathComponent(asset.name)
        var req = URLRequest(url: asset.downloadURL)
        req.setValue("iPodSync/\(currentAppVersion)", forHTTPHeaderField: "User-Agent")
        let (tempDownloadURL, resp) = try await URLSession.shared.download(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AppUpdaterError.httpStatus(http.statusCode)
        }
        try FileManager.default.moveItem(at: tempDownloadURL, to: downloadedFile)

        status = .installing(version: release.versionString)
        let targetAppPath = currentAppBundleURL.path
        let currentPID = ProcessInfo.processInfo.processIdentifier

        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var mountedVolumePath: String?
            defer {
                if let mount = mountedVolumePath {
                    _ = Self.runCommand("/usr/bin/hdiutil", ["detach", mount, "-quiet", "-force"])
                }
            }

            let stagedNewApp: URL
            if downloadedFile.pathExtension.lowercased() == "dmg" {
                let mountDir = tempRoot.appendingPathComponent("mnt", isDirectory: true)
                try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)
                let attach = Self.runCommand(
                    "/usr/bin/hdiutil",
                    ["attach", downloadedFile.path, "-nobrowse", "-readonly", "-mountpoint", mountDir.path]
                )
                guard attach.exitCode == 0 else {
                    throw AppUpdaterError.mountFailed(attach.stderr)
                }
                mountedVolumePath = mountDir.path

                let items = (try? fm.contentsOfDirectory(at: mountDir, includingPropertiesForKeys: nil)) ?? []
                guard let foundApp = items.first(where: { $0.pathExtension.lowercased() == "app" }) else {
                    throw AppUpdaterError.appBundleNotFoundInUpdate
                }
                let copyDest = tempRoot.appendingPathComponent(foundApp.lastPathComponent, isDirectory: true)
                try fm.copyItem(at: foundApp, to: copyDest)
                stagedNewApp = copyDest
            } else {
                let unpackDir = tempRoot.appendingPathComponent("unpacked", isDirectory: true)
                try fm.createDirectory(at: unpackDir, withIntermediateDirectories: true)
                let unzip = Self.runCommand("/usr/bin/ditto", ["-x", "-k", downloadedFile.path, unpackDir.path])
                guard unzip.exitCode == 0 else {
                    throw AppUpdaterError.replaceFailed(unzip.stderr)
                }
                let items = (try? fm.contentsOfDirectory(at: unpackDir, includingPropertiesForKeys: nil)) ?? []
                guard let foundApp = items.first(where: { $0.pathExtension.lowercased() == "app" }) else {
                    throw AppUpdaterError.appBundleNotFoundInUpdate
                }
                stagedNewApp = foundApp
            }

            // Strip Apple quarantine xattrs on the downloaded bundle so Sister never hits "App is damaged / unverified developer"!
            _ = Self.runCommand("/usr/bin/xattr", ["-cr", stagedNewApp.path])

            if let mount = mountedVolumePath {
                _ = Self.runCommand("/usr/bin/hdiutil", ["detach", mount, "-quiet", "-force"])
                mountedVolumePath = nil
            }

            // Spawn a detached shell script that waits for this PID to exit, swaps the `.app`, cleans temp, and relaunches!
            let swapScript = """
            while kill -0 \(currentPID) 2>/dev/null; do sleep 0.2; done
            rm -rf "\(targetAppPath)"
            mv "\(stagedNewApp.path)" "\(targetAppPath)"
            xattr -cr "\(targetAppPath)" 2>/dev/null || true
            open "\(targetAppPath)"
            rm -rf "\(tempRoot.path)"
            """

            let relauncher = Process()
            relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
            relauncher.arguments = ["-c", swapScript]
            relauncher.standardOutput = FileHandle.nullDevice
            relauncher.standardError = FileHandle.nullDevice
            try relauncher.run()
        }.value

        // Quit cleanly so the background swapper replaces `.app` and re-opens immediately
        NSApplication.shared.terminate(nil)
    }

    /// Lightweight (~150ms) GitHub API check for `yt-dlp/yt-dlp` latest version BEFORE spawning heavy `yt-dlp -U`.
    func checkForYtDlpUpdate(installedVersion: String) async {
        ytDlpStatus = .checking
        guard let apiURL = URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest") else {
            ytDlpStatus = .idle
            return
        }
        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("iPodSync/\(currentAppVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 10

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = obj["tag_name"] as? String else {
                ytDlpStatus = .upToDate(version: installedVersion)
                return
            }
            let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            if Self.isRemoteVersionNewer(remote: latest, local: installedVersion) {
                ytDlpStatus = .updateAvailable(latestVersion: latest)
            } else {
                ytDlpStatus = .upToDate(version: installedVersion)
            }
        } catch {
            ytDlpStatus = .error("Check failed")
        }
    }

    // MARK: - SemVer & JSON Helpers

    nonisolated static func isRemoteVersionNewer(remote: String, local: String) -> Bool {
        let rParts = cleanVersionComponents(remote)
        let lParts = cleanVersionComponents(local)
        let count = max(rParts.count, lParts.count)
        for i in 0..<count {
            let r = i < rParts.count ? rParts[i] : 0
            let l = i < lParts.count ? lParts[i] : 0
            if r != l { return r > l }
        }
        return false
    }

    private nonisolated static func cleanVersionComponents(_ raw: String) -> [Int] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let core = trimmed.split(separator: "-").first.map(String.init) ?? trimmed
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    private nonisolated static func parseReleaseJSON(_ data: Data) throws -> GitHubReleaseInfo {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String else {
            throw AppUpdaterError.noInstallableAsset
        }
        let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let body = (obj["body"] as? String) ?? ""
        let htmlStr = (obj["html_url"] as? String) ?? "https://github.com"
        let htmlURL = URL(string: htmlStr) ?? URL(string: "https://github.com")!
        let published = obj["published_at"] as? String

        var dmg: GitHubReleaseAssetInfo?
        var zip: GitHubReleaseAssetInfo?

        if let assets = obj["assets"] as? [[String: Any]] {
            for asset in assets {
                guard let name = asset["name"] as? String,
                      let dlStr = asset["browser_download_url"] as? String,
                      let dlURL = URL(string: dlStr) else { continue }
                let size = (asset["size"] as? NSNumber)?.int64Value ?? 0
                let info = GitHubReleaseAssetInfo(name: name, downloadURL: dlURL, sizeBytes: size)
                if name.lowercased().hasSuffix(".dmg") && dmg == nil {
                    dmg = info
                } else if name.lowercased().hasSuffix(".zip") && zip == nil {
                    zip = info
                }
            }
        }

        return GitHubReleaseInfo(
            tagName: tag,
            versionString: version.isEmpty ? tag : version,
            releaseNotes: body,
            htmlURL: htmlURL,
            publishedAt: published,
            dmgAsset: dmg,
            zipAsset: zip
        )
    }

    private nonisolated static func runCommand(_ path: String, _ args: [String]) -> (exitCode: Int32, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let errPipe = Pipe()
        p.standardOutput = FileHandle.nullDevice
        p.standardError = errPipe
        do {
            try p.run()
            p.waitUntilExit()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            return (p.terminationStatus, String(data: errData, encoding: .utf8) ?? "")
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
