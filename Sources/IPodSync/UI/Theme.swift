import SwiftUI
import AppKit

public enum AppTheme {
    // MARK: - Core Surfaces (Obsidian Glass Studio)
    public static let canvas = Color(red: 0.043, green: 0.047, blue: 0.059)          // #0B0C0F
    public static let sidebarBg = Color(red: 0.059, green: 0.063, blue: 0.078)       // #0F1014
    public static let cardBg = Color(red: 0.082, green: 0.090, blue: 0.114)          // #15171D
    public static let cardElevated = Color(red: 0.106, green: 0.116, blue: 0.145)    // #1B1D25
    public static let drawerBg = Color(red: 0.075, green: 0.082, blue: 0.104)        // #13151B

    // MARK: - Accents
    public static let emerald = Color(red: 0.114, green: 0.725, blue: 0.329)         // #1DB954 Spotify Emerald
    public static let emeraldSoft = Color(red: 0.180, green: 0.820, blue: 0.420)
    public static let lcdBacklightTop = Color(red: 0.79, green: 0.87, blue: 0.93)    // 2004 4th-Gen EL Backlight
    public static let lcdBacklightBottom = Color(red: 0.67, green: 0.77, blue: 0.85)
    public static let lcdInk = Color(red: 0.10, green: 0.15, blue: 0.20)
    public static let iceAccent = Color(red: 0.48, green: 0.73, blue: 0.96)
    public static let amberWarn = Color(red: 0.96, green: 0.68, blue: 0.22)
    public static let coralDanger = Color(red: 0.95, green: 0.34, blue: 0.36)

    // MARK: - Borders & Hairlines
    public static let hairline = Color.white.opacity(0.07)
    public static let specularBorder = Color.white.opacity(0.11)
    public static let textPrimary = Color.white.opacity(0.95)
    public static let textSecondary = Color.white.opacity(0.58)
    public static let textMuted = Color.white.opacity(0.36)

    // MARK: - Helpers
    public static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    public static func formatDuration(ms: Int) -> String {
        let totalSeconds = max(0, ms / 1000)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
