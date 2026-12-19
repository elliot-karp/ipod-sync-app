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
        currentlySyncingTracks.count
    }

    private func stagePriority(for track: SpotifyTrack) -> Int {
        if app.preExistingQueueIDs.contains(track.id) { return 5 }
        guard let stage = app.perTrackStages[track.id] else { return 5 }
        switch stage {
        case .tagging: return 0
        case .downloading: return 1
        case .matching: return 2
        case .queued: return 3
        case .failed: return 4
        case .completed: return 5
        }
    }

    /// Actively working right now (`.tagging`, `.downloading`, `.matching`)
    private var currentlySyncingTracks: [SpotifyTrack] {
        app.syncQueueTracks.filter { track in
            guard !app.preExistingQueueIDs.contains(track.id),
                  let stage = app.perTrackStages[track.id] else { return false }
            switch stage {
            case .matching, .downloading, .tagging: return true
            default: return false
            }
        }
        .sorted { a, b in
            let pa = stagePriority(for: a)
            let pb = stagePriority(for: b)
            return pa < pb
        }
    }

    /// Waiting in queue (`.queued`)
    private var upNextTracks: [SpotifyTrack] {
        app.syncQueueTracks.filter { track in
            guard !app.preExistingQueueIDs.contains(track.id),
                  case .queued = app.perTrackStages[track.id] else { return false }
            return true
        }
    }

    /// Failed tracks (kept visible above completed so retry is immediate)
    private var failedTracks: [SpotifyTrack] {
        app.syncQueueTracks.filter { track in
            guard !app.preExistingQueueIDs.contains(track.id),
                  case .failed = app.perTrackStages[track.id] else { return false }
            return true
        }
    }

    /// Finished tracks (`.completed` or pre-existing on iPod) pushed cleanly to the bottom section
    private var completedTracks: [SpotifyTrack] {
        app.syncQueueTracks.filter { track in
            if app.preExistingQueueIDs.contains(track.id) { return true }
            if case .completed = app.perTrackStages[track.id] { return true }
            return false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SYNC QUEUE")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.9)
                        .foregroundStyle(AppTheme.textPrimary)

                    if totalCount > 0 {
                        Text(
                            app.activeSync != nil
                                ? "\(finishedCount) of \(totalCount) done · \(activeCount) active"
                                : "Completed \(finishedCount) of \(totalCount)"
                        )
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                    } else {
                        Text("Idle")
                            .font(.system(size: 10.5))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                Spacer(minLength: 4)

                if !app.failedTrackIDsInQueue.isEmpty {
                    Button {
                        app.retryAllFailedTracks()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Retry \(app.failedTrackIDsInQueue.count)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(AppTheme.danger)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(AppTheme.bgMain)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(AppTheme.danger.opacity(0.6), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Retry all failed downloads in the queue")
                }

                if app.activeSync == nil && !app.syncQueueTracks.isEmpty {
                    Button("Clear") {
                        app.clearFinishedSyncQueue()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        app.isSyncQueuePanelExpanded = false
                    }
                } label: {
                    Image(systemName: "sidebar.trailing")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(AppTheme.bgMain)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(AppTheme.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("Collapse Sync Queue")
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 12)

            // Progress strip when active
            if let sync = app.activeSync {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(sync.headline)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Button("Cancel") {
                            app.cancelActiveSync()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(AppTheme.border)
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(AppTheme.accent)
                                .frame(width: max(4, geo.size.width * sync.overallFraction))
                                .animation(.easeOut(duration: 0.25), value: sync.overallFraction)
                        }
                    }
                    .frame(height: 4)

                    Text(sync.subheadline)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }

            Rectangle()
                .fill(AppTheme.border)
                .frame(height: 1)

            if app.syncQueueTracks.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.dotted")
                        .font(.system(size: 24))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text("No Active Syncs")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("Tracks queued from Spotify will stream their live progress here.")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
                Spacer()
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if !currentlySyncingTracks.isEmpty {
                            queueSectionHeader("ACTIVE NOW", count: currentlySyncingTracks.count, accent: true)
                            ForEach(currentlySyncingTracks) { track in
                                queueRow(for: track)
                            }
                        }

                        if !upNextTracks.isEmpty {
                            queueSectionHeader("UP NEXT", count: upNextTracks.count)
                                .padding(.top, currentlySyncingTracks.isEmpty ? 0 : 6)
                            ForEach(upNextTracks) { track in
                                queueRow(for: track)
                            }
                        }

                        if !failedTracks.isEmpty {
                            queueSectionHeader("FAILED", count: failedTracks.count, isDanger: true)
                                .padding(.top, (currentlySyncingTracks.isEmpty && upNextTracks.isEmpty) ? 0 : 6)
                            ForEach(failedTracks) { track in
                                queueRow(for: track)
                            }
                        }

                        if !completedTracks.isEmpty {
                            queueSectionHeader("COMPLETED", count: completedTracks.count)
                                .padding(.top, (currentlySyncingTracks.isEmpty && upNextTracks.isEmpty && failedTracks.isEmpty) ? 0 : 8)
                            ForEach(completedTracks) { track in
                                queueRow(for: track)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .animation(.easeInOut(duration: 0.18), value: finishedCount)
                    .themedOverlayScrollbars()
                }
            }
        }
        .frame(width: 274)
        .background(AppTheme.bgSidebar)
    }

    private func queueRow(for track: SpotifyTrack) -> some View {
        SyncQueueRow(
            track: track,
            wasPreExisting: app.preExistingQueueIDs.contains(track.id),
            stage: app.perTrackStages[track.id],
            onRetry: {
                app.retryFailedTrack(track.id)
            }
        )
    }

    private func queueSectionHeader(_ title: String, count: Int, accent: Bool = false, isDanger: Bool = false) -> some View {
        HStack(spacing: 5) {
            if accent {
                Circle()
                    .fill(AppTheme.accent)
                    .frame(width: 5, height: 5)
            }
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(isDanger ? AppTheme.danger : (accent ? AppTheme.accent : AppTheme.textSecondary))
            Text("\(count)")
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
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
                size: 28,
                cornerRadius: 4
            )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(track.title)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(wasPreExisting ? AppTheme.textSecondary : AppTheme.textPrimary)
                    .lineLimit(1)

                Text(track.artist)
                    .font(.system(size: 10.5))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)

                if let reason = failureReason {
                    Text(reason)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.danger)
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
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isActive ? AppTheme.bgActive : AppTheme.bgMain)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    failureReason != nil ? AppTheme.danger.opacity(0.6) : AppTheme.border,
                    lineWidth: 1
                )
        )
    }

    @ViewBuilder
    private var trailingStatus: some View {
        if wasPreExisting {
            Text("On iPod")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
        } else if let stage {
            switch stage {
            case .queued:
                Image(systemName: "clock")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
            case .matching:
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("Match")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
            case .downloading(let prog):
                HStack(spacing: 5) {
                    ZStack {
                        Circle()
                            .stroke(AppTheme.border, lineWidth: 2)
                        Circle()
                            .trim(from: 0, to: max(0.05, prog))
                            .stroke(AppTheme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 12, height: 12)

                    Text("\(Int(prog * 100))%")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.accent)
                }
            case .tagging:
                Text("MP3…")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.accent)
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            case .failed(let msg):
                Button(action: onRetry) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Retry")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(AppTheme.danger)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(AppTheme.bgSidebar)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(AppTheme.danger.opacity(0.6), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("Failed: \(msg) — Click to retry")
            }
        } else {
            Image(systemName: "clock")
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }
}
