import SwiftUI

struct SyncDrawerView: View {
    @EnvironmentObject var app: AppCoordinator
    let state: ActiveSyncState

    var body: some View {
        HStack(spacing: 14) {
            CoverThumbnail(
                url: state.currentCoverURL,
                titleSeed: state.headline,
                size: 42,
                cornerRadius: 8
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Text(state.headline)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    RetroLCDStatusPill(text: "DO NOT DISCONNECT", blinkingWarning: true)
                }

                Text(state.subheadline)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 5) {
                Text("\(min(state.completedCount + 1, state.totalCount)) / \(state.totalCount)")
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(AppTheme.emeraldSoft)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [AppTheme.emerald, AppTheme.emeraldSoft],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(8, geo.size.width * state.overallFraction))
                            .animation(.easeOut(duration: 0.25), value: state.overallFraction)
                    }
                }
                .frame(width: 170, height: 6)
            }

            GlassActionButton(title: "Cancel", tint: AppTheme.textSecondary) {
                app.cancelActiveSync()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppTheme.drawerBg.opacity(0.96))
                .shadow(color: .black.opacity(0.6), radius: 22, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AppTheme.emerald.opacity(0.32), lineWidth: 1)
        )
    }
}

struct BackupProgressDrawerView: View {
    @EnvironmentObject var app: AppCoordinator
    let state: ActiveBackupState

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppTheme.iceAccent.opacity(0.16))
                    .frame(width: 40, height: 40)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(AppTheme.iceAccent.opacity(0.36), lineWidth: 0.9)
                    )

                Image(systemName: "externaldrive.fill.badge.checkmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(AppTheme.iceAccent)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text("Backing Up to “\(state.destinationName)”")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    RetroLCDStatusPill(text: "COPYING TO MAC")
                }

                Text(state.currentTrackTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 5) {
                Text("\(min(state.completedCount + 1, state.totalCount)) / \(state.totalCount)")
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(AppTheme.iceAccent)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [AppTheme.iceAccent, Color.white.opacity(0.85)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(8, geo.size.width * state.fraction))
                            .animation(.easeOut(duration: 0.2), value: state.fraction)
                    }
                }
                .frame(width: 170, height: 6)
            }

            GlassActionButton(title: "Cancel", tint: AppTheme.textSecondary) {
                app.cancelActiveBackup()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppTheme.drawerBg.opacity(0.96))
                .shadow(color: .black.opacity(0.6), radius: 22, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AppTheme.iceAccent.opacity(0.34), lineWidth: 1)
        )
    }
}

struct ToastBannerView: View {
    let toast: ToastMessage

    private var iconName: String {
        switch toast.kind {
        case .success: return "checkmark.circle.fill"
        case .info: return "sparkles"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private var accent: Color {
        switch toast.kind {
        case .success: return AppTheme.emeraldSoft
        case .info: return AppTheme.iceAccent
        case .error: return AppTheme.coralDanger
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: iconName)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(accent)

            Text(toast.text)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .background(
            Capsule()
                .fill(AppTheme.cardElevated.opacity(0.97))
                .shadow(color: .black.opacity(0.45), radius: 14, y: 5)
        )
        .overlay(
            Capsule()
                .strokeBorder(accent.opacity(0.42), lineWidth: 0.9)
        )
    }
}
