import Foundation

public enum SpotifyEmbeddedConfig {
    /// Resolves the default public OAuth 2.0 PKCE Client ID without hardcoding secrets in source control:
    /// 1. `SpotifyDefaultClientID` stamped into `Info.plist` during local `.app` / `.dmg` packaging
    /// 2. Gitignored `.spotify-client-id` in the local repository root during `swift run` / `swift test`
    public static var defaultClientID: String {
        if let plistID = (Bundle.main.object(forInfoDictionaryKey: "SpotifyDefaultClientID") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !plistID.isEmpty {
            return plistID
        }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // SpotifyAudioKit
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // repo root
        let localIDFile = repoRoot.appendingPathComponent(".spotify-client-id", isDirectory: false)
        if let fileID = (try? String(contentsOf: localIDFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !fileID.isEmpty {
            return fileID
        }
        return ""
    }

    public static let redirectURI: String = "http://127.0.0.1:8888/callback"
    public static let callbackPort: UInt16 = 8888
}
