import AppKit
import CryptoKit
import Darwin
import Foundation
import Security

// MARK: - Spotify Errors

public enum SpotifyError: LocalizedError, Sendable, Equatable {
    case missingClientID
    case invalidAuthURL
    case browserLaunchFailed
    case callbackSocketFailed(String)
    case callbackTimedOut
    case authCancelled
    case stateMismatch
    case authorizationDenied(String)
    case notAuthenticated
    case devModeUserNotRegistered
    case rateLimited(retryAfterSeconds: Int)
    case httpError(statusCode: Int, message: String)
    case decodingFailed(String)
    case networkFailure(String)

    public var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "No Spotify Client ID is configured. Set a Client ID in Settings or SPOTIFY_CLIENT_ID."
        case .invalidAuthURL:
            return "Could not construct a valid Spotify authorization URL."
        case .browserLaunchFailed:
            return "Could not open your default web browser to sign in to Spotify."
        case .callbackSocketFailed(let detail):
            return "Could not start the local Spotify login listener on 127.0.0.1:8888 (\(detail)). Make sure no other app is using port 8888."
        case .callbackTimedOut:
            return "Spotify sign-in timed out after 3 minutes. Please try signing in again."
        case .authCancelled:
            return "Spotify sign-in was cancelled."
        case .stateMismatch:
            return "Spotify sign-in failed a security state check. Please try again."
        case .authorizationDenied(let reason):
            return "Spotify authorization was declined: \(reason)."
        case .notAuthenticated:
            return "You are not signed in to Spotify. Click Connect Spotify to continue."
        case .devModeUserNotRegistered:
            return "Spotify returned 403 Forbidden: This Spotify account needs to be added under User Management in the Spotify Developer Dashboard (developer.spotify.com/dashboard), and requires an active Spotify Premium subscription if the app is in Development Mode."
        case .rateLimited(let retryAfter):
            return "Spotify API rate limit reached. Please wait \(retryAfter) seconds and try again."
        case .httpError(let code, let message):
            return "Spotify API error (HTTP \(code)): \(message)"
        case .decodingFailed(let detail):
            return "Could not parse response from Spotify (\(detail))."
        case .networkFailure(let detail):
            return "Network error while contacting Spotify: \(detail)"
        }
    }
}

// MARK: - PKCE Cryptography & Client ID Resolution

public enum SpotifyPKCEAuth {
    public static let customClientIDDefaultsKey = "spotify.customClientID"

    public static let scopes: [String] = [
        "playlist-read-private",
        "playlist-read-collaborative",
        "user-library-read",
        "user-read-private",
        "user-read-email"
    ]

    private static let verifierCharset = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Generates a 64-character cryptographically random URL-safe PKCE code verifier (RFC 7636).
    public static func generateCodeVerifier(length: Int = 64) -> String {
        let clampedLength = min(max(length, 43), 128)
        var randomBytes = [UInt8](repeating: 0, count: clampedLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, clampedLength, &randomBytes)
        if status != errSecSuccess {
            for idx in randomBytes.indices {
                randomBytes[idx] = UInt8.random(in: 0...255)
            }
        }
        var chars = [Character]()
        chars.reserveCapacity(clampedLength)
        let alphabetCount = verifierCharset.count // 66
        for byte in randomBytes {
            chars.append(verifierCharset[Int(byte) % alphabetCount])
        }
        return String(chars)
    }

    /// Generates a short random OAuth `state` parameter.
    public static func generateState() -> String {
        generateCodeVerifier(length: 43)
    }

    /// Computes the RFC 7636 `S256` code challenge (`BASE64URL-ENCODE(SHA256(ASCII(code_verifier)))` without `=` padding).
    public static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Resolves the active Spotify Client ID in priority order:
    /// 1. Non-empty `UserDefaults.standard.string(forKey: "spotify.customClientID")`
    /// 2. Non-empty `SPOTIFY_CLIENT_ID` environment variable
    /// 3. `SpotifyEmbeddedConfig.defaultClientID`
    public static func resolveClientID(
        userDefaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        if let custom = userDefaults.string(forKey: customClientIDDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        if let envID = environment["SPOTIFY_CLIENT_ID"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envID.isEmpty {
            return envID
        }
        return SpotifyEmbeddedConfig.defaultClientID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func buildAuthorizeURL(
        clientID: String,
        redirectURI: String = SpotifyEmbeddedConfig.redirectURI,
        codeChallenge: String,
        state: String,
        scopes: [String] = SpotifyPKCEAuth.scopes
    ) throws -> URL {
        guard !clientID.isEmpty else {
            throw SpotifyError.missingClientID
        }
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " "))
        ]
        guard let url = components?.url else {
            throw SpotifyError.invalidAuthURL
        }
        return url
    }

    @MainActor
    public static func openInBrowser(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Loopback OAuth Callback Listener (127.0.0.1:8888)

public struct SpotifyAuthCallbackResult: Sendable, Equatable {
    public let code: String
    public let state: String?
}

enum LoopbackCallbackServer {
    private final class SocketBox: @unchecked Sendable {
        private let lock = NSLock()
        private var fd: Int32

        init(fd: Int32) {
            self.fd = fd
        }

        func closeIfNeeded() {
            lock.lock()
            let current = fd
            fd = -1
            lock.unlock()
            if current >= 0 {
                _ = Darwin.shutdown(current, SHUT_RDWR)
                _ = Darwin.close(current)
            }
        }

        var rawFD: Int32 {
            lock.lock()
            defer { lock.unlock() }
            return fd
        }
    }

    static func listenForCallback(
        port: UInt16 = SpotifyEmbeddedConfig.callbackPort,
        expectedState: String,
        timeoutSeconds: TimeInterval = 180,
        onListeningReady: (@Sendable () -> Void)? = nil
    ) async throws -> SpotifyAuthCallbackResult {
        let serverFD = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard serverFD >= 0 else {
            throw SpotifyError.callbackSocketFailed("socket() errno \(errno)")
        }

        var yes: Int32 = 1
        _ = Darwin.setsockopt(
            serverFD,
            SOL_SOCKET,
            SO_REUSEADDR,
            &yes,
            socklen_t(MemoryLayout<Int32>.size)
        )
        _ = Darwin.setsockopt(
            serverFD,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &yes,
            socklen_t(MemoryLayout<Int32>.size)
        )

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            _ = Darwin.close(serverFD)
            throw SpotifyError.callbackSocketFailed("bind(127.0.0.1:\(port)) errno \(err)")
        }

        guard Darwin.listen(serverFD, 8) == 0 else {
            let err = errno
            _ = Darwin.close(serverFD)
            throw SpotifyError.callbackSocketFailed("listen() errno \(err)")
        }

        onListeningReady?()

        let socketBox = SocketBox(fd: serverFD)

        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                defer { socketBox.closeIfNeeded() }
                let deadline = Date().addingTimeInterval(timeoutSeconds)

                while true {
                    if Task.isCancelled {
                        throw SpotifyError.authCancelled
                    }

                    let remaining = deadline.timeIntervalSinceNow
                    if remaining <= 0 {
                        throw SpotifyError.callbackTimedOut
                    }

                    let fd = socketBox.rawFD
                    if fd < 0 {
                        throw SpotifyError.authCancelled
                    }

                    var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                    let waitMS = Int32(min(max(remaining * 1000.0, 50.0), 500.0))
                    let pollRC = Darwin.poll(&pfd, 1, waitMS)

                    if pollRC < 0 {
                        if errno == EINTR { continue }
                        if Task.isCancelled || socketBox.rawFD < 0 {
                            throw SpotifyError.authCancelled
                        }
                        throw SpotifyError.callbackSocketFailed("poll() errno \(errno)")
                    }
                    if pollRC == 0 {
                        continue
                    }

                    var clientAddr = sockaddr_in()
                    var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                            Darwin.accept(fd, sockPtr, &clientLen)
                        }
                    }
                    if clientFD < 0 {
                        if Task.isCancelled || socketBox.rawFD < 0 {
                            throw SpotifyError.authCancelled
                        }
                        continue
                    }

                    var noSigPipe: Int32 = 1
                    _ = Darwin.setsockopt(
                        clientFD,
                        SOL_SOCKET,
                        SO_NOSIGPIPE,
                        &noSigPipe,
                        socklen_t(MemoryLayout<Int32>.size)
                    )

                    let outcome = handleClientConnection(clientFD: clientFD, expectedState: expectedState)
                    _ = Darwin.shutdown(clientFD, SHUT_RDWR)
                    _ = Darwin.close(clientFD)

                    switch outcome {
                    case .ignoreRequest:
                        continue
                    case .success(let result):
                        return result
                    case .failure(let error):
                        throw error
                    }
                }
            }.value
        } onCancel: {
            socketBox.closeIfNeeded()
        }
    }

    private enum ClientOutcome {
        case ignoreRequest
        case success(SpotifyAuthCallbackResult)
        case failure(SpotifyError)
    }

    private static func handleClientConnection(clientFD: Int32, expectedState: String) -> ClientOutcome {
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        _ = Darwin.setsockopt(
            clientFD,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &tv,
            socklen_t(MemoryLayout<timeval>.size)
        )

        var buffer = [UInt8](repeating: 0, count: 8192)
        let bytesRead = Darwin.recv(clientFD, &buffer, buffer.count, 0)
        guard bytesRead > 0 else {
            return .ignoreRequest
        }

        let requestText = String(decoding: buffer[0..<bytesRead], as: UTF8.self)
        guard let firstLine = requestText.split(whereSeparator: \.isNewline).first else {
            return .ignoreRequest
        }

        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            return .ignoreRequest
        }
        let targetPath = String(parts[1])

        guard let components = URLComponents(string: "http://127.0.0.1\(targetPath)") else {
            sendHTTPResponse(clientFD: clientFD, status: "400 Bad Request", html: htmlPage(
                title: "Invalid Callback",
                headline: "Invalid Callback URL",
                subtitle: "Please return to iPod Sync and try signing in again.",
                isSuccess: false
            ))
            return .ignoreRequest
        }

        // Ignore browser preflight/favicon requests while keeping listener open
        if components.path != "/callback" {
            sendHTTPResponse(clientFD: clientFD, status: "404 Not Found", html: "Not Found")
            return .ignoreRequest
        }

        let queryItems = components.queryItems ?? []
        let queryDict = Dictionary(
            queryItems.compactMap { item -> (String, String)? in
                guard let value = item.value else { return nil }
                return (item.name, value)
            },
            uniquingKeysWith: { first, _ in first }
        )

        if let errorParam = queryDict["error"] {
            sendHTTPResponse(clientFD: clientFD, status: "200 OK", html: htmlPage(
                title: "Spotify Sign-In Declined",
                headline: "Spotify authorization was not completed",
                subtitle: "Reason: \(escapeHTML(errorParam)). You can close this tab and try again in iPod Sync.",
                isSuccess: false
            ))
            if errorParam == "access_denied" {
                return .failure(.authorizationDenied("Access denied"))
            }
            return .failure(.authorizationDenied(errorParam))
        }

        guard let code = queryDict["code"], !code.isEmpty else {
            sendHTTPResponse(clientFD: clientFD, status: "400 Bad Request", html: htmlPage(
                title: "Missing Authorization Code",
                headline: "No authorization code received",
                subtitle: "You can close this tab and try signing in again from iPod Sync.",
                isSuccess: false
            ))
            return .ignoreRequest
        }

        let returnedState = queryDict["state"]
        guard returnedState == expectedState else {
            sendHTTPResponse(clientFD: clientFD, status: "400 Bad Request", html: htmlPage(
                title: "Security State Mismatch",
                headline: "Sign-in session expired or mismatched",
                subtitle: "Please close this tab and click Connect Spotify again in iPod Sync.",
                isSuccess: false
            ))
            return .failure(.stateMismatch)
        }

        sendHTTPResponse(clientFD: clientFD, status: "200 OK", html: htmlPage(
            title: "Connected to iPod Sync",
            headline: "Connected to iPod Sync — you can close this browser tab.",
            subtitle: "Your Spotify playlists and Liked Songs are loading in iPod Sync now.",
            isSuccess: true
        ))

        return .success(SpotifyAuthCallbackResult(code: code, state: returnedState))
    }

    private static func sendHTTPResponse(clientFD: Int32, status: String, html: String) {
        let bodyBytes = Array(html.utf8)
        let header = [
            "HTTP/1.1 \(status)",
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(bodyBytes.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        var payload = Array(header.utf8)
        payload.append(contentsOf: bodyBytes)

        payload.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var totalSent = 0
            while totalSent < payload.count {
                let sent = Darwin.send(clientFD, base.advanced(by: totalSent), payload.count - totalSent, 0)
                if sent <= 0 { break }
                totalSent += sent
            }
        }
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func htmlPage(title: String, headline: String, subtitle: String, isSuccess: Bool) -> String {
        let accent = isSuccess ? "#1ED760" : "#FF5A5F"
        let badgeSymbol = isSuccess ? "&#10003;" : "!"
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escapeHTML(title))</title>
        <style>
        :root { color-scheme: dark; }
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body {
            min-height: 100vh;
            display: flex;
            align-items: center;
            justify-content: center;
            background: radial-gradient(circle at 50% 0%, #16241c 0%, #0a0b0e 60%, #060709 100%);
            color: #F3F5F7;
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text", sans-serif;
            padding: 24px;
        }
        .card {
            max-width: 460px;
            width: 100%;
            background: rgba(20, 22, 28, 0.88);
            border: 1px solid rgba(255, 255, 255, 0.1);
            border-radius: 22px;
            padding: 36px 32px;
            text-align: center;
            box-shadow: 0 24px 64px rgba(0, 0, 0, 0.65);
            backdrop-filter: blur(20px);
        }
        .badge {
            width: 56px;
            height: 56px;
            margin: 0 auto 20px;
            border-radius: 50%;
            background: rgba(30, 215, 96, 0.14);
            border: 1.5px solid \(accent);
            color: \(accent);
            display: flex;
            align-items: center;
            justify-content: center;
            font-size: 26px;
            font-weight: 700;
            box-shadow: 0 0 24px rgba(30, 215, 96, 0.22);
        }
        h1 {
            font-size: 20px;
            line-height: 1.35;
            font-weight: 650;
            letter-spacing: -0.015em;
            margin-bottom: 10px;
        }
        p {
            font-size: 14px;
            line-height: 1.5;
            color: #9AA2AE;
        }
        </style>
        </head>
        <body>
        <div class="card">
            <div class="badge">\(badgeSymbol)</div>
            <h1>\(escapeHTML(headline))</h1>
            <p>\(escapeHTML(subtitle))</p>
        </div>
        </body>
        </html>
        """
    }
}
