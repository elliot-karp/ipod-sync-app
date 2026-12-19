import SwiftUI
import IPodCore
import SpotifyAudioKit

/// First-run / signed-out landing screen letting users sign into Spotify or skip straight into the app.
struct OnboardingLandingView: View {
    @EnvironmentObject var app: AppCoordinator
    @State private var showAdvancedClientID = false

    var body: some View {
        VStack(spacing: 0) {
            // Flat top bar with theme switcher
            HStack(spacing: 10) {
                Spacer()

                ThemeSegmentedControl(selection: $app.themePreference)
                    .frame(width: 196)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .background(AppTheme.bgSidebar)

            Rectangle()
                .fill(AppTheme.border)
                .frame(height: 1)

            // Centered landing card
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    Spacer(minLength: 28)

                    VStack(alignment: .leading, spacing: 0) {
                        // 1. Hero header
                        HStack(alignment: .center, spacing: 18) {
                            IPod4GArtworkView(
                                isConnected: app.activeDevice != nil,
                                isSyncing: false,
                                scale: 1.15
                            )

                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    Text("Welcome to iPod Sync")
                                        .font(.system(size: 21, weight: .bold))
                                        .foregroundStyle(AppTheme.textPrimary)

                                    FlatStatusTag(text: "v\(app.updater.currentAppVersion)")
                                }

                                Text("Sign in with Spotify to mirror playlists and Liked Songs straight onto your classic iPod, or skip to manage local audio and backups.")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineSpacing(2.5)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(22)

                        Rectangle()
                            .fill(AppTheme.border)
                            .frame(height: 1)

                        // 2. Live iPod status bar + Primary / Skip Actions
                        VStack(alignment: .leading, spacing: 14) {
                            deviceStatusBanner

                            HStack(spacing: 10) {
                                PrimaryActionButton(
                                    title: app.isAuthenticatingSpotify ? "Waiting for Browser Sign-In…" : "Sign In with Spotify",
                                    icon: "arrow.up.forward.app",
                                    isLoading: app.isAuthenticatingSpotify
                                ) {
                                    app.connectSpotify()
                                }

                                SecondaryActionButton(
                                    title: app.activeDevice != nil ? "Skip & View iPod" : "Skip for Now",
                                    icon: app.activeDevice != nil ? "arrow.right" : "forward"
                                ) {
                                    app.skipOnboarding()
                                }

                                Spacer()
                            }

                            Text(skipHelperCaption)
                                .font(.system(size: 11.5))
                                .foregroundStyle(AppTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(22)

                        Rectangle()
                            .fill(AppTheme.border)
                            .frame(height: 1)

                        // 3. Three-column flat feature strip
                        HStack(spacing: 10) {
                            featureCard(
                                icon: "arrow.triangle.2.circlepath",
                                title: "Spotify Mirroring",
                                detail: "Sync full playlists or cherry-pick tracks. Skips songs already on your iPod."
                            )
                            featureCard(
                                icon: "waveform",
                                title: "Local & Podcasts",
                                detail: "Drop MP3, M4A, WAV, or FLAC files with 4th-gen podcast bookmarking."
                            )
                            featureCard(
                                icon: "externaldrive",
                                title: "Play & Back Up",
                                detail: "Preview tracks straight from your iPod and export clean backups to Mac."
                            )
                        }
                        .padding(18)
                    }
                    .frame(maxWidth: 620)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppTheme.bgSidebar)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(AppTheme.border, lineWidth: 1)
                    )

                    // Optional collapsible Developer Client ID override
                    VStack(spacing: 8) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.14)) {
                                showAdvancedClientID.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: showAdvancedClientID ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                Text("Developer Spotify Client ID")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(AppTheme.textSecondary)
                        }
                        .buttonStyle(.plain)

                        if showAdvancedClientID {
                            HStack(spacing: 8) {
                                TextField("Optional custom Client ID (leave blank for built-in)", text: $app.customClientIDInput)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(AppTheme.bgSidebar)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(AppTheme.border, lineWidth: 1)
                                    )
                                    .frame(width: 340)

                                SecondaryActionButton(title: "Save") {
                                    app.saveCustomClientID()
                                }
                            }
                            Text("Redirect URI: http://127.0.0.1:8888/callback")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }

                    Spacer(minLength: 28)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.bgMain)
    }

    // MARK: - Hardware Status Banner

    @ViewBuilder
    private var deviceStatusBanner: some View {
        HStack(spacing: 10) {
            if let device = app.activeDevice {
                Circle()
                    .fill(AppTheme.accent)
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(device.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("·")
                            .foregroundStyle(AppTheme.textSecondary)
                        Text(device.generation.displayName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    Text(connectedCountsSummary(for: device))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                FlatStatusTag(text: "Connected", showDot: true, accentText: true)
            } else {
                Circle()
                    .strokeBorder(AppTheme.textSecondary, lineWidth: 1.2)
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 2) {
                    Text("No iPod connected")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("Plug in over 30-pin USB anytime — or sign into Spotify now.")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                FlatStatusTag(text: "Standby")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(AppTheme.bgMain)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(AppTheme.border, lineWidth: 1)
        )
    }

    private func connectedCountsSummary(for device: IPodDevice) -> String {
        let songs = app.snapshot.musicTracks.count
        let pods = app.snapshot.podcastTracks.count
        let free = AppTheme.formatBytes(device.freeBytes)
        if pods > 0 {
            return "\(songs) songs · \(pods) podcasts · \(free) free"
        }
        return "\(songs) songs · \(free) free"
    }

    private var skipHelperCaption: String {
        if let device = app.activeDevice {
            return "Skipping opens \(device.displayName) directly — you can still connect Spotify anytime from the sidebar."
        }
        return "Skipping opens the workspace without Spotify — connect Spotify or plug in an iPod whenever you're ready."
    }

    private func featureCard(icon: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.accent)

            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)

            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.textSecondary)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(AppTheme.bgMain)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(AppTheme.border, lineWidth: 1)
        )
    }
}
