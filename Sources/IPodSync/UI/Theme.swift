import SwiftUI
import AppKit

/// User-selectable 3-way theme preference synced to system appearance when `.system`.
public enum ThemePreference: String, CaseIterable, Identifiable {
    case light = "light"
    case dark = "dark"
    case system = "system"

    public static let defaultsKey = "ipodsync.themePreference"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "Auto"
        }
    }

    public var fullLabel: String {
        switch self {
        case .light: return "Light (Sepia)"
        case .dark: return "Dark (OLED)"
        case .system: return "System Auto"
        }
    }

    public var symbolName: String {
        switch self {
        case .light: return "sun.max"
        case .dark: return "moon"
        case .system: return "circle.lefthalf.filled"
        }
    }

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        case .system: return nil
        }
    }
}

public enum AppTheme {
    // MARK: - Dynamic Color Helper

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return nsColor(hex: isDark ? dark : light)
        })
    }

    private static func nsColor(hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    // MARK: - Core Semantic Tokens
    // Light Mode — "Sepia / Parchment" (Zed-inspired)
    // Dark Mode  — "All Black" (OLED / Monochrome)

    /// Main content canvas (#F9F2DC light / #000000 dark)
    public static let bgMain = dynamic(light: 0xF9F2DC, dark: 0x000000)

    /// Sidebar, header pane, and docked bottom player bar (#EFE6C8 light / #0A0A0A dark)
    public static let bgSidebar = dynamic(light: 0xEFE6C8, dark: 0x0A0A0A)

    /// Subtle warm / monochrome hover surface (#E5D9B5 light / #141414 dark)
    public static let bgHover = dynamic(light: 0xE5D9B5, dark: 0x141414)

    /// Selected nav item / active control surface (#DDD0A8 light / #1C1C1E dark)
    public static let bgActive = dynamic(light: 0xDDD0A8, dark: 0x1C1C1E)

    /// Crisp 1px pane dividers and control strokes (#D6C9A3 light / #1F1F22 dark)
    public static let border = dynamic(light: 0xD6C9A3, dark: 0x1F1F22)

    /// Primary ink (#2B251D deep espresso light / #EDEDED crisp off-white dark)
    public static let textPrimary = dynamic(light: 0x2B251D, dark: 0xEDEDED)

    /// Muted metadata, counts, sizes (#6E6352 warm brown light / #7A7A7E muted gray dark)
    public static let textSecondary = dynamic(light: 0x6E6352, dark: 0x7A7A7E)

    /// Accent color (#9A4A1C rust/amber light / #FFFFFF monochrome dark)
    public static let accent = dynamic(light: 0x9A4A1C, dark: 0xFFFFFF)

    /// Foreground on accent fill (#FDF9EC light / #000000 dark)
    public static let accentFg = dynamic(light: 0xFDF9EC, dark: 0x000000)

    /// Primary pill fill (#2B251D deep espresso ink light / #EDEDED crisp off-white dark)
    public static let pillPrimaryFill = dynamic(light: 0x2B251D, dark: 0xEDEDED)

    /// Foreground on primary pill fill (#FAF4E1 warm cream light / #000000 OLED black dark)
    public static let pillPrimaryFg = dynamic(light: 0xFAF4E1, dark: 0x000000)

    /// Soft borderless secondary pill chip fill (#E5D9B5 light / #161618 dark)
    public static let pillChipFill = dynamic(light: 0xE5D9B5, dark: 0x161618)

    /// Hovered secondary pill chip fill (#DCD0A8 light / #202024 dark)
    public static let pillChipHover = dynamic(light: 0xDCD0A8, dark: 0x202024)

    /// Restrained destructive / error ink (non-neon)
    public static let danger = dynamic(light: 0xA83226, dark: 0xD9534F)

    /// Crisp downloaded / synced-to-iPod green ink (readable on both Sepia Parchment & OLED Black)
    public static let statusGreen = dynamic(light: 0x1F7A3F, dark: 0x32D74B)

    /// Warm amber-orange ink for downloaded-on-Mac-only (not synced to connected iPod)
    public static let statusOrange = dynamic(light: 0xC85A17, dark: 0xFF9F0A)

    /// Modal backdrop scrim
    public static let modalScrim = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.72)
            : NSColor(srgbRed: 0.17, green: 0.145, blue: 0.114, alpha: 0.36)
    })

    // MARK: - Formatting Helpers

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

extension View {
    @ViewBuilder
    func trackingCompat(_ tracking: CGFloat) -> some View {
        if #available(macOS 13.0, *) {
            self.tracking(tracking)
        } else {
            self
        }
    }
}
