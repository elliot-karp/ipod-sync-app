import SwiftUI
import AppKit
import IPodCore
import SpotifyAudioKit

/// Flat centered Settings modal (`⌘,` / `Esc` / click outside to close) synced to Light / Dark / Auto theme.
struct SettingsOverlayModal: View {
    @EnvironmentObject var app: AppCoordinator
    @ObservedObject var updater: AppUpdateManager

    var body: some View {
        ZStack {
            AppTheme.modalScrim
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    app.closeSettings()
                }

            HStack(spacing: 0) {
                leftNavigationRail

                Rectangle()
                    .fill(AppTheme.border)
                    .frame(width: 1)

                rightPaneContent
            }
            .frame(width: 660, height: 430)
            .background(AppTheme.bgMain)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppTheme.border, lineWidth: 1)
            )
            .background(
                Button("") {
                    app.closeSettings()
                }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
            )
        }
        .onAppear {
            app.refreshYtDlpVersion()
        }
    }

    // MARK: - Left Rail

    private var leftNavigationRail: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 12)

            VStack(spacing: 2) {
                ForEach(SettingsTab.allCases) { tab in
                    SettingsRailTabRow(
                        tab: tab,
                        isSelected: app.selectedSettingsTab == tab,
                        hasUpdateDot: tab == .updates && hasPendingUpdate
                    ) {
                        app.selectedSettingsTab = tab
                    }
                }
            }
            .padding(.horizontal, 8)

            Spacer()

            Text("v\(updater.currentAppVersion)")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        .frame(width: 164)
        .frame(maxHeight: .infinity)
        .background(AppTheme.bgSidebar)
    }

    private var hasPendingUpdate: Bool {
        if case .updateAvailable = updater.status { return true }
        if case .updateAvailable = updater.ytDlpStatus { return true }
        return false
    }

    // MARK: - Right Pane

    private var rightPaneContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(app.selectedSettingsTab.rawValue)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                Button {
                    app.closeSettings()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(AppTheme.bgSidebar)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(AppTheme.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Rectangle()
                .fill(AppTheme.border)
                .frame(height: 1)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    switch app.selectedSettingsTab {
                    case .appearance:
                        appearanceTabBody
                    case .ipod:
                        ipodTabBody
                    case .spotify:
                        spotifyTabBody
                    case .updates:
                        updatesTabBody
                    case .storage:
                        storageTabBody
                    }
                }
                .padding(20)
                .themedOverlayScrollbars()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppTheme.bgMain)
    }

    // MARK: - Tab 0: Appearance

    @ViewBuilder
    private var appearanceTabBody: some View {
        groupedBox {
            settingRow(
                title: "Theme",
                subtitle: "Follows macOS appearance on Auto"
            ) {
                ThemeSegmentedControl(selection: $app.themePreference)
                    .frame(width: 196)
            }
        }

        // Visual palette preview cards
        HStack(spacing: 12) {
            themePreviewCard(
                title: "Sepia / Parchment",
                subtitle: "Light Mode",
                pref: .light,
                bg: Color(red: 0.976, green: 0.949, blue: 0.863),
                sidebar: Color(red: 0.937, green: 0.902, blue: 0.784),
                border: Color(red: 0.839, green: 0.788, blue: 0.639),
                ink: Color(red: 0.169, green: 0.145, blue: 0.114),
                accent: Color(red: 0.604, green: 0.290, blue: 0.110)
            )

            themePreviewCard(
                title: "All Black OLED",
                subtitle: "Dark Mode",
                pref: .dark,
                bg: Color.black,
                sidebar: Color(red: 0.039, green: 0.039, blue: 0.039),
                border: Color(red: 0.122, green: 0.122, blue: 0.133),
                ink: Color(red: 0.929, green: 0.929, blue: 0.929),
                accent: Color.white
            )
        }
    }

    private func themePreviewCard(
        title: String,
        subtitle: String,
        pref: ThemePreference,
        bg: Color,
        sidebar: Color,
        border: Color,
        ink: Color,
        accent: Color
    ) -> some View {
        let isSelected = app.themePreference == pref
        return Button {
            app.themePreference = pref
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                // Mini wireframe preview
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.65)).frame(width: 28, height: 4)
                        RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.28)).frame(width: 34, height: 3)
                        RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.28)).frame(width: 24, height: 3)
                        Spacer()
                    }
                    .padding(7)
                    .frame(width: 52, alignment: .leading)
                    .background(sidebar)

                    Rectangle().fill(border).frame(width: 1)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.8)).frame(width: 48, height: 5)
                            Spacer()
                            RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 22, height: 8)
                        }
                        Rectangle().fill(border).frame(height: 1)
                        RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.22)).frame(height: 4)
                        RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.16)).frame(width: 80, height: 4)
                        Spacer()
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(bg)
                }
                .frame(height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(border, lineWidth: 1)
                )

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(AppTheme.accent)
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppTheme.bgSidebar)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? AppTheme.accent : AppTheme.border, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 1: iPod

    @ViewBuilder
    private var ipodTabBody: some View {
        if let dev = app.activeDevice {
            let firmware = dev.sysInfo["visibleBuildID"]
                ?? dev.sysInfo["buildID"]
                ?? "3.1.1"

            groupedBox {
                settingRow(
                    title: dev.displayName,
                    subtitle: [dev.generation.displayName, dev.modelNumberString].compactMap { $0 }.joined(separator: " · ")
                ) {
                    FlatStatusTag(text: "Connected", showDot: true, accentText: true)
                }

                rowDivider

                settingRow(title: "iPod OS", subtitle: nil) {
                    Text(firmware)
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textPrimary)
                }

                if let serial = dev.serialNumber, !serial.isEmpty {
                    rowDivider
                    settingRow(title: "Serial", subtitle: nil) {
                        Text(serial)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(AppTheme.textSecondary)
                            .textSelection(.enabled)
                    }
                }

                rowDivider

                pathRow(title: "Volume", path: dev.mountPoint.path, buttonLabel: "Open") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dev.mountPoint.path)
                }

                rowDivider

                pathRow(title: "Music Folder", path: dev.musicDir.path, buttonLabel: "Open") {
                    let target = FileManager.default.fileExists(atPath: dev.musicDir.path) ? dev.musicDir.path : dev.controlDir.path
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: target)
                }

                rowDivider

                let songCount = app.snapshot.musicTracks.count
                let estString = AppTheme.formatBytes(app.estimatedArtworkBytesOnActiveIPod)
                let artSubtitle: String = {
                    if dev.supportsArtwork {
                        return songCount > 0
                            ? "Color screen detected · adds ~\(estString) across \(songCount) song\(songCount == 1 ? "" : "s")"
                            : "Color screen detected · adds ~\(estString) per 100 albums"
                    } else {
                        return "Monochrome screen (off by default · would add ~\(estString))"
                    }
                }()

                settingRow(
                    title: "Sync Album Art to iPod",
                    subtitle: artSubtitle
                ) {
                    HStack(spacing: 8) {
                        if app.isSyncingColorArtworkDB {
                            ProgressView().controlSize(.small)
                        }
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { app.shouldSyncAlbumArtworkToIPod },
                                set: { app.setSyncAlbumArtworkToIPod($0) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(app.activeSync != nil || app.isSyncingColorArtworkDB)
                    }
                }
            }
        } else {
            groupedBox {
                settingRow(title: "No iPod Connected", subtitle: "Plug in over 30-pin USB") {
                    EmptyView()
                }
            }
        }
    }

    // MARK: - Tab 2: Spotify

    @ViewBuilder
    private var spotifyTabBody: some View {
        let activeClientID = SpotifyPKCEAuth.resolveClientID()

        groupedBox {
            if let user = app.spotifyUser {
                settingRow(
                    title: user.displayName,
                    subtitle: user.product?.capitalized
                ) {
                    compactButton("Sign Out", destructive: true) {
                        app.disconnectSpotify()
                    }
                }

                rowDivider

                settingRow(title: "Email", subtitle: nil) {
                    Text(user.email ?? "Re-login to show")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(user.email != nil ? AppTheme.textPrimary : AppTheme.textSecondary)
                        .textSelection(.enabled)
                }

                rowDivider

                settingRow(title: "User ID", subtitle: nil) {
                    Text(user.id)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(AppTheme.textSecondary)
                        .textSelection(.enabled)
                }
            } else {
                settingRow(title: "Account", subtitle: "Not connected") {
                    compactButton(app.isAuthenticatingSpotify ? "Waiting…" : "Sign In", accent: true) {
                        app.connectSpotify()
                    }
                }
            }

            rowDivider

            settingRow(title: "Spotify App ID", subtitle: nil) {
                Text(activeClientID.isEmpty ? "None" : activeClientID)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(AppTheme.textSecondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Tab 3: Updates

    @ViewBuilder
    private var updatesTabBody: some View {
        groupedBox {
            settingRow(
                title: "iPod Sync",
                subtitle: appUpdateSubtitle
            ) {
                if case .updateAvailable(let rel) = updater.status {
                    compactButton("Update to v\(rel.versionString)", accent: true) {
                        app.installAvailableAppUpdate(rel)
                    }
                } else {
                    let busy: Bool = {
                        switch updater.status {
                        case .checking, .downloading, .installing: return true
                        default: return false
                        }
                    }()
                    compactButton(busy ? "Checking…" : "Check") {
                        app.checkForAppUpdatesNow()
                    }
                    .disabled(busy)
                }
            }

            rowDivider

            settingRow(
                title: "YouTube Engine",
                subtitle: ytDlpSubtitle
            ) {
                switch updater.ytDlpStatus {
                case .updateAvailable(let latest):
                    compactButton("Update to \(latest)", accent: true) {
                        app.updateDownloaderBinary()
                    }
                case .checking:
                    compactButton("Checking…") {}
                        .disabled(true)
                case .updating:
                    compactButton("Updating…") {}
                        .disabled(true)
                default:
                    compactButton("Check") {
                        app.checkOrUpdateYtDlp()
                    }
                }
            }
        }

        groupedBox {
            settingRow(title: "Auto-check app updates", subtitle: nil) {
                Toggle("", isOn: $updater.autoCheckAppUpdates)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(AppTheme.accent)
            }

            rowDivider

            settingRow(title: "Auto-update YouTube engine", subtitle: nil) {
                Toggle("", isOn: $updater.autoUpdateYtDlp)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(AppTheme.accent)
            }
        }
    }

    private var appUpdateSubtitle: String {
        switch updater.status {
        case .idle: return "v\(updater.currentAppVersion)"
        case .checking: return "Checking…"
        case .upToDate(let v): return "v\(v) · Up to date"
        case .updateAvailable(let rel): return "v\(updater.currentAppVersion) → v\(rel.versionString) available"
        case .downloading(let v): return "Downloading v\(v)…"
        case .installing(let v): return "Installing v\(v)…"
        case .error(let msg): return msg
        }
    }

    private var ytDlpSubtitle: String {
        switch updater.ytDlpStatus {
        case .idle:
            return updater.ytDlpVersion
        case .checking:
            return "\(updater.ytDlpVersion) · Checking…"
        case .upToDate(let v):
            return "\(v) · Up to date"
        case .updateAvailable(let latest):
            return "\(updater.ytDlpVersion) → \(latest) available"
        case .updating(let target):
            return target.isEmpty ? "Updating…" : "Updating to \(target)…"
        case .error(let msg):
            return "\(updater.ytDlpVersion) · \(msg)"
        }
    }

    // MARK: - Tab 4: Storage

    @ViewBuilder
    private var storageTabBody: some View {
        let appSupportRoot = BundledBinaries.defaultAppSupportBinDirectory.deletingLastPathComponent()
        let backupsDir = appSupportRoot.appendingPathComponent("Backups", isDirectory: true)
        let libraryDir = app.macLibraryDirectory

        groupedBox {
            settingRow(title: "Mac Library", subtitle: libraryDir.path) {
                HStack(spacing: 6) {
                    compactButton("Change…") {
                        app.chooseUnifiedMacLibraryDirectory()
                    }
                    compactButton("Open") {
                        try? FileManager.default.createDirectory(at: libraryDir, withIntermediateDirectories: true)
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: libraryDir.path)
                    }
                }
            }

            rowDivider

            pathRow(title: "iTunesDB Snapshots", path: backupsDir.path, buttonLabel: "Open") {
                try? FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: backupsDir.path)
            }
        }
    }

    // MARK: - Primitives

    private func groupedBox<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppTheme.bgSidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(AppTheme.border, lineWidth: 1)
        )
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(AppTheme.border)
            .frame(height: 1)
    }

    private func settingRow<Trailing: View>(
        title: String,
        subtitle: String?,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func pathRow(
        title: String,
        path: String,
        buttonLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        settingRow(title: title, subtitle: path) {
            compactButton(buttonLabel, action: action)
        }
    }

    private func compactButton(
        _ title: String,
        accent: Bool = false,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(
                    accent ? AppTheme.pillPrimaryFg : (destructive ? AppTheme.danger : AppTheme.textPrimary)
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background(
                    Capsule()
                        .fill(accent ? AppTheme.pillPrimaryFill : AppTheme.pillChipFill)
                )
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsRailTabRow: View {
    let tab: SettingsTab
    let isSelected: Bool
    let hasUpdateDot: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.textSecondary)
                    .frame(width: 16)

                Text(tab.rawValue)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? AppTheme.textPrimary : AppTheme.textSecondary)
                    .lineLimit(1)

                Spacer()

                if hasUpdateDot {
                    Circle()
                        .fill(AppTheme.accent)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 29)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? AppTheme.bgActive
                            : (isHovered ? AppTheme.bgHover : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
