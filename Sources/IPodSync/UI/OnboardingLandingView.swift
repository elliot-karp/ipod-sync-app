import SwiftUI
import IPodCore
import SpotifyAudioKit

/// Minimal, full-bleed first-run welcome page.
struct OnboardingLandingView: View {
    @EnvironmentObject var app: AppCoordinator
    @State private var isSkipHovered = false
    @State private var isPrimaryHovered = false

    var body: some View {
        ZStack {
            AppTheme.bgMain
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Quiet theme toggle in top-right corner
                HStack {
                    Spacer()
                    ThemeSegmentedControl(selection: $app.themePreference)
                        .frame(width: 190)
                }
                .padding(.top, 14)
                .padding(.horizontal, 18)

                Spacer()

                // Centered minimal stack
                VStack(spacing: 0) {
                    clickWheelEmblem
                        .padding(.bottom, 24)

                    Text("iPod Sync")
                        .font(.system(size: 26, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(AppTheme.textPrimary)
                        .padding(.bottom, 8)

                    Text("Sync Spotify playlists and local music to your iPod.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 28)

                    // Primary Spotify Sign-In button
                    Button {
                        app.connectSpotify()
                    } label: {
                        HStack(spacing: 7) {
                            if app.isAuthenticatingSpotify {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(AppTheme.accentFg)
                            } else {
                                Image(systemName: "arrow.up.forward.app")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text(app.isAuthenticatingSpotify ? "Waiting for Spotify…" : "Sign In with Spotify")
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(AppTheme.accentFg)
                        .frame(width: 224, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(AppTheme.accent.opacity(isPrimaryHovered && !app.isAuthenticatingSpotify ? 0.88 : 1.0))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(app.isAuthenticatingSpotify)
                    .onHover { isPrimaryHovered = $0 }
                    .padding(.bottom, 14)

                    // Quiet skip link
                    Button {
                        app.skipOnboarding()
                    } label: {
                        HStack(spacing: 5) {
                            Text(skipLabel)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(isSkipHovered ? AppTheme.textPrimary : AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isSkipHovered = $0 }
                }
                .frame(maxWidth: 380)

                Spacer()

                // Quiet single-line hardware status whisper at the bottom
                deviceFooterWhisper
                    .padding(.bottom, 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Minimalist Click-Wheel Emblem

    private var clickWheelEmblem: some View {
        ZStack {
            // Outer click-wheel disc
            Circle()
                .fill(AppTheme.bgSidebar)
                .frame(width: 76, height: 76)
                .overlay(
                    Circle()
                        .strokeBorder(AppTheme.border, lineWidth: 1)
                )

            // Subtle cardinal ticks
            VStack {
                RoundedRectangle(cornerRadius: 0.75)
                    .fill(AppTheme.textSecondary.opacity(0.65))
                    .frame(width: 10, height: 1.8)
                Spacer()
                RoundedRectangle(cornerRadius: 0.75)
                    .fill(AppTheme.textSecondary.opacity(0.65))
                    .frame(width: 7, height: 1.8)
            }
            .padding(.vertical, 9)
            .frame(height: 76)

            HStack {
                Circle()
                    .fill(AppTheme.textSecondary.opacity(0.65))
                    .frame(width: 2.8, height: 2.8)
                Spacer()
                Circle()
                    .fill(AppTheme.textSecondary.opacity(0.65))
                    .frame(width: 2.8, height: 2.8)
            }
            .padding(.horizontal, 9.5)
            .frame(width: 76)

            // Center accent select button with sync mark
            Circle()
                .fill(AppTheme.accent)
                .frame(width: 32, height: 32)

            Image(systemName: "arrow.clockwise")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(AppTheme.accentFg)
        }
    }

    // MARK: - Helpers

    private var skipLabel: String {
        if let device = app.activeDevice {
            return "Continue to \(device.displayName)"
        }
        return "Skip for now"
    }

    private var deviceFooterWhisper: some View {
        HStack(spacing: 6) {
            if let device = app.activeDevice {
                Circle()
                    .fill(AppTheme.accent)
                    .frame(width: 6, height: 6)
                Text(connectedSummary(for: device))
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                Circle()
                    .strokeBorder(AppTheme.textSecondary.opacity(0.7), lineWidth: 1)
                    .frame(width: 6, height: 6)
                Text("No iPod connected · plug in over USB anytime")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
    }

    private func connectedSummary(for device: IPodDevice) -> String {
        let songs = app.snapshot.musicTracks.count
        let free = AppTheme.formatBytes(device.freeBytes)
        return "\(device.displayName) · \(songs) songs · \(free) free"
    }
}
