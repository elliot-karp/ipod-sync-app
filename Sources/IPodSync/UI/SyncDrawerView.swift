import SwiftUI

/// Docked flush sync progress strip (no floating pill, no drop shadow, no gradients).
struct SyncDrawerView: View {
    @EnvironmentObject var app: AppCoordinator
    let state: ActiveSyncState

    var body: some View {
        HStack(spacing: 12) {
            CoverThumbnail(
                url: state.currentCoverURL,
                titleSeed: state.headline,
                size: 34,
                cornerRadius: 5
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(state.headline)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    FlatStatusTag(text: "Do Not Disconnect", blinkingWarning: true)
                }

                Text(state.subheadline)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text("\(min(state.completedCount + 1, state.totalCount)) / \(state.totalCount)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.accent)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(AppTheme.border)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(AppTheme.accent)
                            .frame(width: max(6, geo.size.width * state.overallFraction))
                            .animation(.easeOut(duration: 0.25), value: state.overallFraction)
                    }
                }
                .frame(width: 112, height: 4)
            }

            SecondaryActionButton(title: "Cancel", tint: AppTheme.textSecondary) {
                app.cancelActiveSync()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(AppTheme.bgSidebar)
    }
}

/// Docked flush backup progress strip.
struct BackupProgressDrawerView: View {
    @EnvironmentObject var app: AppCoordinator
    let state: ActiveBackupState

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(AppTheme.bgMain)
                    .frame(width: 34, height: 34)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(AppTheme.border, lineWidth: 1)
                    )

                Image(systemName: "externaldrive")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Backing Up to “\(state.destinationName)”")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    FlatStatusTag(text: "Copying to Mac", showDot: true)
                }

                Text(state.currentTrackTitle)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text("\(min(state.completedCount + 1, state.totalCount)) / \(state.totalCount)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.accent)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(AppTheme.border)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(AppTheme.accent)
                            .frame(width: max(6, geo.size.width * state.fraction))
                            .animation(.easeOut(duration: 0.2), value: state.fraction)
                    }
                }
                .frame(width: 112, height: 4)
            }

            SecondaryActionButton(title: "Cancel", tint: AppTheme.textSecondary) {
                app.cancelActiveBackup()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(AppTheme.bgSidebar)
    }
}

/// Crisp flat toast banner with 1px border (no heavy shadow).
struct ToastBannerView: View {
    let toast: ToastMessage
    var onDismiss: (() -> Void)? = nil

    private var iconName: String {
        switch toast.kind {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private var iconTint: Color {
        switch toast.kind {
        case .success, .info: return AppTheme.accent
        case .error: return AppTheme.danger
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(iconTint)

            Text(toast.text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(AppTheme.bgSidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(toast.kind == .error ? AppTheme.danger : AppTheme.border, lineWidth: 1)
        )
    }
}
