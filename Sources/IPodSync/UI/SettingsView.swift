import SwiftUI
import AppKit
import IPodCore
import SpotifyAudioKit

/// Clean Herdr-style centered Settings modal (`⌘,` / `Esc` / click outside to close).
struct SettingsOverlayModal: View {
    @EnvironmentObject var app: AppCoordinator
    @ObservedObject var updater: AppUpdateManager

    private let modalBg = Color(red: 0.118, green: 0.122, blue: 0.141)     // #1E1F24
    private let leftRailBg = Color(red: 0.098, green: 0.102, blue: 0.118)  // #191A1E
    private let groupCardBg = Color(red: 0.141, green: 0.145, blue: 0.169) // #24252B
    private let borderHairline = Color.white.opacity(0.08)

    var body: some View {
        ZStack {
            Color.black.opacity(0.54)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    app.closeSettings()
                }

            HStack(spacing: 0) {
                leftNavigationRail

                Rectangle()
                    .fill(borderHairline)
                    .frame(width: 1)

                rightPaneContent
            }
            .frame(width: 660, height: 430)
            .background(modalBg)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.65), radius: 36, y: 16)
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
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 14)

            VStack(spacing: 3) {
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
            .padding(.horizontal, 10)

            Spacer()

            Text("v\(updater.currentAppVersion)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(AppTheme.textMuted)
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
        }
        .frame(width: 164)
        .frame(maxHeight: .infinity)
        .background(leftRailBg)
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
                    .foregroundStyle(.white)

                Spacer()

                Button {
                    app.closeSettings()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 14)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    switch app.selectedSettingsTab {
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
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                    statusTag(dev.isSimulated ? "Simulated" : "Connected", tint: AppTheme.emeraldSoft)
                }

                rowDivider

                settingRow(title: "iPod OS", subtitle: nil) {
                    Text(firmware)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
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
            }
        } else {
            groupedBox {
                settingRow(title: "No iPod Connected", subtitle: nil) {
                    compactButton("Simulate 4th Gen") {
                        app.attachSimulated4thGen()
                    }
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
                        .foregroundStyle(user.email != nil ? AppTheme.textPrimary : AppTheme.textMuted)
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
                    .foregroundStyle(AppTheme.textMuted)
                    .textSelection(.enabled)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Tab 3: Updates

    @ViewBuilder
    private var updatesTabBody: some View {
        groupedBox {
            // App Update Row (Check -> Install)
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

            // YouTube Engine Row (Check first -> only show Update if newer exists!)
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
                    .tint(AppTheme.emerald)
            }

            rowDivider

            settingRow(title: "Auto-update YouTube engine", subtitle: nil) {
                Toggle("", isOn: $updater.autoUpdateYtDlp)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(AppTheme.emerald)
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
        let cacheDir = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("iPod Sync/SpotifyM4ACache", isDirectory: true)

        groupedBox {
            pathRow(title: "iTunesDB Backups", path: backupsDir.path, buttonLabel: "Open") {
                try? FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: backupsDir.path)
            }

            rowDivider

            pathRow(title: "Audio Cache", path: cacheDir.path, buttonLabel: "Open") {
                try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cacheDir.path)
            }
        }
    }

    // MARK: - Primitives

    private func groupedBox<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(groupCardBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(borderHairline, lineWidth: 1)
        )
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(borderHairline)
            .frame(height: 1)
            .padding(.horizontal, 14)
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
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10.5)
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

    private func statusTag(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(tint.opacity(0.14))
            )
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
                .foregroundStyle(
                    accent ? .black : (destructive ? AppTheme.coralDanger : AppTheme.textPrimary)
                )
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            accent
                                ? AppTheme.emeraldSoft
                                : (destructive ? AppTheme.coralDanger.opacity(0.13) : Color.white.opacity(0.07))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            accent ? .clear : (destructive ? AppTheme.coralDanger.opacity(0.32) : borderHairline),
                            lineWidth: 1
                        )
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
            HStack(spacing: 9) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? AppTheme.iceAccent : AppTheme.textMuted)
                    .frame(width: 16)

                Text(tab.rawValue)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : AppTheme.textSecondary)

                Spacer()

                if hasUpdateDot {
                    Circle()
                        .fill(AppTheme.emerald)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.09)
                            : (isHovered ? Color.white.opacity(0.04) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
