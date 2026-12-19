import SwiftUI
import SpotifyAudioKit

struct SyncQueueSidebarView: View {
    @EnvironmentObject var app: AppCoordinator

    private var totalCount: Int {
        app.syncQueueTracks.count
    }

    private var finishedCount: Int {
        app.syncQueueTracks.filter { track in
            if app.preExistingQueueIDs.contains(track.id) { return true }
            if let stage = app.perTrackStages[track.id] {
                if case .completed = stage { return true }
                if case .failed = stage { return true }
            }
            return false
        }.count
    }

    private var activeCount: Int {
        app.syncQueueTracks.filter { track in
            guard let stage = app.perTrackStages[track.id] else { return false }
            switch stage {
            case .matching, .downloading, .tagging: return true
            default: return false
            }
        }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "list.bullet.Below.rectangle")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(AppTheme.emeraldSoft)

                VStack(alignment: .leading, spacing: 1) {
                    Text("SYNC QUEUE")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(AppTheme.textPrimary)

                    if totalCount > 0 {
                        Text(
                            app.activeSync != nil
                                ? "\(finishedCount) of \(totalCount) done • \(activeCount) active"
                                : "Completed \(finishedCount) of \(totalCount)"
                        )
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    } else {
                        Text("Idle")
                            .font(.system(size: 10.5))
                            .foregroundStyle(AppTheme.textMuted)
                    }
                }

                Spacer()

                if !app.failedTrackIDsInQueue.isEmpty {
                    Button {
                        app.retryAllFailedTracks()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("Retry \(app.failedTrackIDsInQueue.count)")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundStyle(AppTheme.coralDanger)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(AppTheme.coralDanger.opacity(0.14)))
                        .overlay(Capsule().strokeBorder(AppTheme.coralDanger.opacity(0.35), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .help("Retry all failed downloads in the queue")
                }

                if app.activeSync == nil && !app.syncQueueTracks.isEmpty {
                    Button("Clear") {
                        app.clearFinishedSyncQueue()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted)
                }

                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        app.isSyncQueuePanelExpanded = false
                    }
                } label: {
                    Image(systemName: "sidebar.trailing")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("Collapse Sync Queue")
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 12)

            // Progress strip when active
            if let sync = app.activeSync {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(sync.headline)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                        Button("Cancel") {
                            app.cancelActiveSync()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.coralDanger)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.09))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [AppTheme.emerald, AppTheme.emeraldSoft],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(6, geo.size.width * sync.overallFraction))
                                .animation(.easeOut(duration: 0.25), value: sync.overallFraction)
                        }
                    }
                    .frame(height: 5)

                    Text(sync.subheadline)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }

            Divider().overlay(AppTheme.hairline)

            if app.syncQueueTracks.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.dotted")
                        .font(.system(size: 26))
                        .foregroundStyle(AppTheme.textMuted)
                    Text("No Active Syncs")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text("Tracks queued from Spotify will stream their live progress here.")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
                Spacer()
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 3) {
                        ForEach(app.syncQueueTracks) { track in
                            SyncQueueRow(
                                track: track,
                                wasPreExisting: app.preExistingQueueIDs.contains(track.id),
                                stage: app.perTrackStages[track.id],
                                onRetry: {
                                    app.retryFailedTrack(track.id)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                }
            }
        }
        .frame(width: 278)
        .background(AppTheme.sidebarBg)
    }
}

private struct SyncQueueRow: View {
    let track: SpotifyTrack
    let wasPreExisting: Bool
    let stage: TrackDownloadStage?
    let onRetry: () -> Void

    private var isActive: Bool {
        guard let stage else { return false }
        switch stage {
        case .matching, .downloading, .tagging: return true
        default: return false
        }
    }

    private var failureReason: String? {
        guard case .failed(let msg) = stage else { return nil }
        let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Download failed" : trimmed
    }

    var body: some View {
        HStack(spacing: 9) {
            CoverThumbnail(
                url: track.albumArtURL,
                titleSeed: track.album,
                size: 30,
                cornerRadius: 5
            )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(track.title)
                    .font(.system(size: 12, weight: isActive ? .bold : .medium))
                    .foregroundStyle(isActive ? .white : AppTheme.textPrimary.opacity(wasPreExisting ? 0.65 : 0.9))
                    .lineLimit(1)

                Text(track.artist)
                    .font(.system(size: 10.5))
                    .foregroundStyle(AppTheme.textMuted)
                    .lineLimit(1)

                if let reason = failureReason {
                    Text(reason)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.coralDanger.opacity(0.95))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 1)
                }
            }

            Spacer(minLength: 4)

            trailingStatus
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    failureReason != nil
                        ? AppTheme.coralDanger.opacity(0.08)
                        : (isActive ? AppTheme.emerald.opacity(0.13) : Color.white.opacity(0.02))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    failureReason != nil
                        ? AppTheme.coralDanger.opacity(0.28)
                        : (isActive ? AppTheme.emerald.opacity(0.32) : .clear),
                    lineWidth: 0.8
                )
        )
    }

    @ViewBuilder
    private var trailingStatus: some View {
        if wasPreExisting {
            Text("On iPod")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted)
        } else if let stage {
            switch stage {
            case .queued:
                Image(systemName: "clock")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textMuted)
            case .matching:
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("Match")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.iceAccent)
                }
            case .downloading(let prog):
                HStack(spacing: 5) {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.15), lineWidth: 2)
                        Circle()
                            .trim(from: 0, to: max(0.05, prog))
                            .stroke(AppTheme.emeraldSoft, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 13, height: 13)

                    Text("\(Int(prog * 100))%")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(AppTheme.emeraldSoft)
                }
            case .tagging:
                Text("MP3…")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(AppTheme.emeraldSoft)
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(AppTheme.emeraldSoft)
            case .failed(let msg):
                Button(action: onRetry) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Retry")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(AppTheme.coralDanger)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(AppTheme.coralDanger.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(AppTheme.coralDanger.opacity(0.38), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("Failed: \(msg) — Click to retry")
            }
        } else {
            Image(systemName: "clock")
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.textMuted)
        }
    }
}
