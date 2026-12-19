import Darwin
import Foundation

public enum BundledBinaryError: LocalizedError, Sendable, Equatable {
    case binaryNotFound(name: String)
    case installFailed(name: String, detail: String)
    case executionFailed(command: String, exitCode: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound(let name):
            return "Required helper binary '\(name)' could not be found in the app bundle or Application Support."
        case .installFailed(let name, let detail):
            return "Failed to prepare helper binary '\(name)': \(detail)"
        case .executionFailed(let command, let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "\(command) exited with code \(code)."
            }
            return "\(command) failed (exit \(code)): \(trimmed)"
        }
    }
}

public final class BundledBinaries: Sendable {
    public static let shared = BundledBinaries()

    public let appSupportBinDirectory: URL
    private let setupSentinelURL: URL

    public static var defaultAppSupportBinDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("iPod Sync", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
    }

    public init(appSupportBinDirectory: URL? = nil) {
        let dir = appSupportBinDirectory ?? Self.defaultAppSupportBinDirectory
        self.appSupportBinDirectory = dir
        self.setupSentinelURL = dir.appendingPathComponent(".yt-dlp-source-stamp", isDirectory: false)
    }

    // MARK: - Binary Resolution

    /// Resolves a writable, executable `yt-dlp` binary inside `~/Library/Application Support/iPod Sync/bin/yt-dlp`
    /// so self-updates (`yt-dlp -U`) work seamlessly without modifying the signed `.app` bundle.
    public func resolveYtDlp() throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: appSupportBinDirectory, withIntermediateDirectories: true)

        let managedYtDlp = appSupportBinDirectory.appendingPathComponent("yt-dlp", isDirectory: false)
        let bundledSource = Self.locateSourceYtDlp()

        if let sourceURL = bundledSource {
            let sourceStamp = Self.fileStamp(for: sourceURL)
            let recordedStamp = (try? String(contentsOf: setupSentinelURL, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let managedExists = fm.isExecutableFile(atPath: managedYtDlp.path)
            // Copy if missing, or if the bundled binary itself changed since initial setup
            let shouldCopy: Bool = {
                if !managedExists { return true }
                if sourceStamp != nil, recordedStamp == nil {
                    // First setup check against existing managed copy: overwrite if bundled mtime is newer
                    let bundledMtime = Self.modificationDate(of: sourceURL) ?? .distantPast
                    let managedMtime = Self.modificationDate(of: managedYtDlp) ?? .distantPast
                    return bundledMtime > managedMtime
                }
                if let sourceStamp, let recordedStamp, sourceStamp != recordedStamp {
                    let bundledMtime = Self.modificationDate(of: sourceURL) ?? .distantPast
                    let managedMtime = Self.modificationDate(of: managedYtDlp) ?? .distantPast
                    return bundledMtime > managedMtime
                }
                return false
            }()

            if shouldCopy && sourceURL.standardizedFileURL != managedYtDlp.standardizedFileURL {
                let tempDest = appSupportBinDirectory.appendingPathComponent(".yt-dlp.tmp.\(UUID().uuidString)")
                do {
                    if fm.fileExists(atPath: tempDest.path) {
                        try? fm.removeItem(at: tempDest)
                    }
                    try fm.copyItem(at: sourceURL, to: tempDest)
                    Self.makeExecutableAndUnquarantine(at: tempDest)
                    if fm.fileExists(atPath: managedYtDlp.path) {
                        _ = try fm.replaceItemAt(managedYtDlp, withItemAt: tempDest)
                    } else {
                        try fm.moveItem(at: tempDest, to: managedYtDlp)
                    }
                    if let sourceStamp {
                        try? sourceStamp.write(to: setupSentinelURL, atomically: true, encoding: .utf8)
                    }
                } catch {
                    try? fm.removeItem(at: tempDest)
                    if !managedExists {
                        throw BundledBinaryError.installFailed(name: "yt-dlp", detail: error.localizedDescription)
                    }
                }
            } else if let sourceStamp, recordedStamp == nil {
                try? sourceStamp.write(to: setupSentinelURL, atomically: true, encoding: .utf8)
            }
        }

        guard fm.fileExists(atPath: managedYtDlp.path) else {
            throw BundledBinaryError.binaryNotFound(name: "yt-dlp")
        }

        Self.makeExecutableAndUnquarantine(at: managedYtDlp)
        return managedYtDlp
    }

    /// Resolves `ffmpeg` in priority order:
    /// 1. `Bundle.main.resourceURL/bin/ffmpeg`
    /// 2. `<repoRoot>/Resources/bin/ffmpeg` (development / `swift test`)
    /// 3. `/opt/homebrew/bin/ffmpeg` (or `/usr/local/bin/ffmpeg` / `PATH`)
    public func resolveFFmpeg() throws -> URL {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("bin/ffmpeg", isDirectory: false))
        }
        candidates.append(Self.devRepoRoot.appendingPathComponent("Resources/bin/ffmpeg", isDirectory: false))
        candidates.append(appSupportBinDirectory.appendingPathComponent("ffmpeg", isDirectory: false))
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/ffmpeg"))
        if let pathFFmpeg = Self.findInPATH("ffmpeg") {
            candidates.append(pathFFmpeg)
        }

        for candidate in candidates where fm.fileExists(atPath: candidate.path) {
            // Ensure executable & strip quarantine if user-writable
            if fm.isWritableFile(atPath: candidate.path) {
                Self.makeExecutableAndUnquarantine(at: candidate)
            }
            if fm.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }

        throw BundledBinaryError.binaryNotFound(name: "ffmpeg")
    }

    /// Self-heals `yt-dlp` in place by executing `<appSupport>/bin/yt-dlp -U` and returning a human-readable summary.
    public func updateYtDlp() async throws -> String {
        let ytDlpURL = try resolveYtDlp()
        Self.makeExecutableAndUnquarantine(at: ytDlpURL)

        let output = try await Self.runProcessCapture(
            executableURL: ytDlpURL,
            arguments: ["-U"],
            extraPATHDirectory: ytDlpURL.deletingLastPathComponent()
        )
        Self.makeExecutableAndUnquarantine(at: ytDlpURL)

        let combined = [output.stdout, output.stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        if output.exitCode != 0 {
            throw BundledBinaryError.executionFailed(
                command: "yt-dlp -U",
                exitCode: output.exitCode,
                stderr: combined
            )
        }

        return combined.isEmpty ? "yt-dlp is up to date." : combined
    }

    /// Reads the currently installed `yt-dlp --version` string (e.g. `2026.12.12`).
    public func currentYtDlpVersion() async -> String? {
        guard let ytDlpURL = try? resolveYtDlp(),
              let output = try? await Self.runProcessCapture(
                  executableURL: ytDlpURL,
                  arguments: ["--version"]
              ),
              output.exitCode == 0 else {
            return nil
        }
        let trimmed = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Helpers

    private static var devRepoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // SpotifyAudioKit
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // repo root
    }

    private static func locateSourceYtDlp() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("bin/yt-dlp", isDirectory: false))
            candidates.append(resURL.appendingPathComponent("bin/yt-dlp_macos", isDirectory: false))
        }
        candidates.append(devRepoRoot.appendingPathComponent("Resources/bin/yt-dlp", isDirectory: false))
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/yt-dlp"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/yt-dlp"))
        if let pathBinary = findInPATH("yt-dlp") {
            candidates.append(pathBinary)
        }

        for url in candidates where fm.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    private static func findInPATH(_ binaryName: String) -> URL? {
        let fm = FileManager.default
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        for dir in pathEnv.split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(dir), isDirectory: true)
                .appendingPathComponent(binaryName, isDirectory: false)
            if fm.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    static func makeExecutableAndUnquarantine(at url: URL) {
        _ = Darwin.chmod(url.path, mode_t(0o755))
        _ = Darwin.removexattr(url.path, "com.apple.quarantine", 0)
    }

    private static func modificationDate(of url: URL) -> Date? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs?[.modificationDate] as? Date
    }

    private static func fileStamp(for url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int64((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        return "\(size):\(mtime)"
    }

    struct ProcessOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    static func runProcessCapture(
        executableURL: URL,
        arguments: [String],
        extraPATHDirectory: URL? = nil
    ) async throws -> ProcessOutput {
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
                // Drain pipes asynchronously to prevent 64 KB pipe buffer deadlocks
                final class DataCollector: @unchecked Sendable {
                    let lock = NSLock()
                    var stdoutData = Data()
                    var stderrData = Data()
                }
                let collector = DataCollector()

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if !chunk.isEmpty {
                        collector.lock.lock()
                        collector.stdoutData.append(chunk)
                        collector.lock.unlock()
                    }
                }
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if !chunk.isEmpty {
                        collector.lock.lock()
                        collector.stderrData.append(chunk)
                        collector.lock.unlock()
                    }
                }

                process.terminationHandler = { proc in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let remErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                    collector.lock.lock()
                    collector.stdoutData.append(remOut)
                    collector.stderrData.append(remErr)
                    let outStr = String(data: collector.stdoutData, encoding: .utf8) ?? ""
                    let errStr = String(data: collector.stderrData, encoding: .utf8) ?? ""
                    collector.lock.unlock()

                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: ProcessOutput(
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
