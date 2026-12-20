import SwiftUI
import AppKit
import SpotifyAudioKit

// MARK: - Slim Auto-Hiding Overlay Scrollbars (Zero Legacy White Gutter)

private final class ThemedOverlayScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // Never paint the bright white/gray legacy track background
    }

    override func drawKnob() {
        let insetRect = rect(for: .knob).insetBy(dx: 3.5, dy: 2)
        guard insetRect.width > 1, insetRect.height > 4 else { return }

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let knobColor: NSColor = isDark
            ? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24)
            : NSColor(srgbRed: 0.431, green: 0.388, blue: 0.322, alpha: 0.34)

        let path = NSBezierPath(
            roundedRect: insetRect,
            xRadius: insetRect.width / 2,
            yRadius: insetRect.width / 2
        )
        knobColor.setFill()
        path.fill()
    }
}

private struct OverlayScrollbarEnforcer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            applyToEnclosingScrollView(from: view)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            applyToEnclosingScrollView(from: nsView)
        }
    }

    private func applyToEnclosingScrollView(from view: NSView) {
        var cursor: NSView? = view
        while let current = cursor {
            if let sv = current as? NSScrollView {
                configure(sv)
                return
            }
            cursor = current.superview
        }
    }

    private func configure(_ sv: NSScrollView) {
        sv.drawsBackground = false
        if sv.scrollerStyle != .overlay {
            sv.scrollerStyle = .overlay
        }
        if !(sv.verticalScroller is ThemedOverlayScroller) {
            let scroller = ThemedOverlayScroller()
            scroller.scrollerStyle = .overlay
            sv.verticalScroller = scroller
        }
        sv.autohidesScrollers = true
    }
}

extension View {
    /// Forces slim, theme-matched overlay scrollbars that auto-hide when not scrolling
    /// (eliminating the opaque white macOS legacy scrollbar gutter when a mouse is attached).
    func themedOverlayScrollbars() -> some View {
        self.background(OverlayScrollbarEnforcer())
    }
}

// MARK: - Flat Vector 4th-Gen Click-Wheel iPod Illustration

struct IPod4GArtworkView: View {
    var isConnected: Bool = true
    var isSyncing: Bool = false
    var scale: CGFloat = 1.0

    @Environment(\.colorScheme) private var colorScheme
    @State private var pulse = false

    private var shellFill: Color {
        if !isConnected { return AppTheme.bgHover }
        return colorScheme == .dark ? Color(white: 0.14) : Color(red: 0.992, green: 0.976, blue: 0.925)
    }

    private var wheelFill: Color {
        if !isConnected { return AppTheme.bgActive }
        return colorScheme == .dark ? Color(white: 0.22) : Color(red: 0.878, green: 0.835, blue: 0.722)
    }

    private var screenFill: Color {
        if !isConnected { return AppTheme.bgSidebar }
        return colorScheme == .dark ? Color(white: 0.06) : Color(red: 0.914, green: 0.878, blue: 0.765)
    }

    var body: some View {
        let w: CGFloat = 42 * scale
        let h: CGFloat = 68 * scale
        let corner: CGFloat = 7 * scale

        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(shellFill)
                .frame(width: w, height: h)
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(AppTheme.border, lineWidth: 1)
                )

            VStack(spacing: 6 * scale) {
                // Monochrome LCD screen
                ZStack {
                    RoundedRectangle(cornerRadius: 2.5 * scale, style: .continuous)
                        .fill(screenFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2.5 * scale, style: .continuous)
                                .strokeBorder(AppTheme.border, lineWidth: 0.8 * scale)
                        )

                    if isConnected {
                        VStack(spacing: 1.5 * scale) {
                            HStack {
                                RoundedRectangle(cornerRadius: 0.8)
                                    .fill(AppTheme.textSecondary)
                                    .frame(width: 10 * scale, height: 1.5 * scale)
                                Spacer()
                                RoundedRectangle(cornerRadius: 0.6)
                                    .stroke(AppTheme.textSecondary, lineWidth: 0.7 * scale)
                                    .frame(width: 5 * scale, height: 2.5 * scale)
                            }
                            .padding(.horizontal, 2.5 * scale)

                            Rectangle()
                                .fill(AppTheme.border)
                                .frame(height: 0.6 * scale)

                            Spacer(minLength: 0)

                            if isSyncing {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 8 * scale, weight: .bold))
                                    .foregroundStyle(AppTheme.accent)
                                    .opacity(pulse ? 0.35 : 1.0)
                            } else {
                                Image(systemName: "music.note")
                                    .font(.system(size: 7.5 * scale, weight: .bold))
                                    .foregroundStyle(AppTheme.accent)
                            }

                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 2 * scale)
                    }
                }
                .frame(width: 31 * scale, height: 22 * scale)

                // Flat Click Wheel
                ZStack {
                    Circle()
                        .fill(wheelFill)
                        .frame(width: 24 * scale, height: 24 * scale)
                        .overlay(
                            Circle()
                                .strokeBorder(AppTheme.border, lineWidth: 0.8 * scale)
                        )

                    Circle()
                        .fill(shellFill)
                        .frame(width: 9 * scale, height: 9 * scale)
                        .overlay(
                            Circle()
                                .strokeBorder(AppTheme.border, lineWidth: 0.7 * scale)
                        )
                }
            }
        }
        .onAppear {
            if isSyncing {
                withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
        }
    }
}

// MARK: - Flat Monochrome / Sepia Status Tag

struct FlatStatusTag: View {
    let text: String
    var showDot: Bool = false
    var accentText: Bool = false
    var blinkingWarning: Bool = false

    @State private var blink = false

    var body: some View {
        HStack(spacing: 5) {
            if blinkingWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(AppTheme.accent)
                    .opacity(blink ? 0.35 : 1.0)
            } else if showDot {
                Circle()
                    .fill(AppTheme.accent)
                    .frame(width: 5, height: 5)
            }

            Text(text.uppercased())
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .tracking(0.5)
                .foregroundStyle(accentText ? AppTheme.accent : AppTheme.textSecondary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(AppTheme.bgMain)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(AppTheme.border, lineWidth: 1)
        )
        .onAppear {
            if blinkingWarning {
                withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                    blink = true
                }
            }
        }
    }
}

// MARK: - Custom 1.5pt Geometric Vector Icons & Minimalist Capsule Pill Buttons

enum CrispVectorIconKind {
    case syncArrows
    case playTriangle
    case plus
    case minus
    case archiveBox
    case refreshCW
    case trash
    case queueDrawer
    case chevronDown
    case externalLink
}

struct CrispVectorIcon: View {
    let kind: CrispVectorIconKind
    let color: Color
    var size: CGFloat = 12.5

    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width
            let h = sz.height
            let stroke = StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)

            switch kind {
            case .syncArrows:
                var p1 = Path()
                p1.addArc(center: CGPoint(x: w * 0.5, y: h * 0.5), radius: w * 0.34, startAngle: .degrees(205), endAngle: .degrees(340), clockwise: false)
                ctx.stroke(p1, with: .color(color), style: stroke)
                var a1 = Path()
                a1.move(to: CGPoint(x: w * 0.68, y: h * 0.18))
                a1.addLine(to: CGPoint(x: w * 0.84, y: h * 0.36))
                a1.addLine(to: CGPoint(x: w * 0.63, y: h * 0.40))
                ctx.stroke(a1, with: .color(color), style: stroke)

                var p2 = Path()
                p2.addArc(center: CGPoint(x: w * 0.5, y: h * 0.5), radius: w * 0.34, startAngle: .degrees(25), endAngle: .degrees(160), clockwise: false)
                ctx.stroke(p2, with: .color(color), style: stroke)
                var a2 = Path()
                a2.move(to: CGPoint(x: w * 0.32, y: h * 0.82))
                a2.addLine(to: CGPoint(x: w * 0.16, y: h * 0.64))
                a2.addLine(to: CGPoint(x: w * 0.37, y: h * 0.60))
                ctx.stroke(a2, with: .color(color), style: stroke)

            case .playTriangle:
                var tri = Path()
                tri.move(to: CGPoint(x: w * 0.27, y: h * 0.18))
                tri.addLine(to: CGPoint(x: w * 0.83, y: h * 0.50))
                tri.addLine(to: CGPoint(x: w * 0.27, y: h * 0.82))
                tri.closeSubpath()
                ctx.fill(tri, with: .color(color))

            case .plus:
                var p = Path()
                p.move(to: CGPoint(x: w * 0.5, y: h * 0.20))
                p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.80))
                p.move(to: CGPoint(x: w * 0.20, y: h * 0.5))
                p.addLine(to: CGPoint(x: w * 0.80, y: h * 0.5))
                ctx.stroke(p, with: .color(color), style: stroke)

            case .minus:
                var p = Path()
                p.move(to: CGPoint(x: w * 0.22, y: h * 0.5))
                p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.5))
                ctx.stroke(p, with: .color(color), style: stroke)

            case .archiveBox:
                let topRect = CGRect(x: w * 0.14, y: h * 0.16, width: w * 0.72, height: h * 0.20)
                ctx.stroke(Path(roundedRect: topRect, cornerRadius: 1.2), with: .color(color), style: StrokeStyle(lineWidth: 1.4))
                var box = Path()
                box.move(to: CGPoint(x: w * 0.20, y: h * 0.36))
                box.addLine(to: CGPoint(x: w * 0.20, y: h * 0.82))
                box.addLine(to: CGPoint(x: w * 0.80, y: h * 0.82))
                box.addLine(to: CGPoint(x: w * 0.80, y: h * 0.36))
                ctx.stroke(box, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                var line = Path()
                line.move(to: CGPoint(x: w * 0.40, y: h * 0.56))
                line.addLine(to: CGPoint(x: w * 0.60, y: h * 0.56))
                ctx.stroke(line, with: .color(color), style: stroke)

            case .refreshCW:
                var arc = Path()
                arc.addArc(center: CGPoint(x: w * 0.5, y: h * 0.52), radius: w * 0.33, startAngle: .degrees(-45), endAngle: .degrees(245), clockwise: false)
                ctx.stroke(arc, with: .color(color), style: stroke)
                var head = Path()
                head.move(to: CGPoint(x: w * 0.58, y: h * 0.16))
                head.addLine(to: CGPoint(x: w * 0.80, y: h * 0.27))
                head.addLine(to: CGPoint(x: w * 0.65, y: h * 0.45))
                ctx.stroke(head, with: .color(color), style: stroke)

            case .trash:
                var p = Path()
                p.move(to: CGPoint(x: w * 0.20, y: h * 0.26))
                p.addLine(to: CGPoint(x: w * 0.80, y: h * 0.26))
                p.move(to: CGPoint(x: w * 0.38, y: h * 0.26))
                p.addLine(to: CGPoint(x: w * 0.38, y: h * 0.16))
                p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.16))
                p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.26))
                p.move(to: CGPoint(x: w * 0.27, y: h * 0.26))
                p.addLine(to: CGPoint(x: w * 0.31, y: h * 0.84))
                p.addLine(to: CGPoint(x: w * 0.69, y: h * 0.84))
                p.addLine(to: CGPoint(x: w * 0.73, y: h * 0.26))
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))

            case .queueDrawer:
                let r = CGRect(x: w * 0.12, y: h * 0.18, width: w * 0.76, height: h * 0.64)
                ctx.stroke(Path(roundedRect: r, cornerRadius: 2.0), with: .color(color), style: StrokeStyle(lineWidth: 1.4))
                var div = Path()
                div.move(to: CGPoint(x: w * 0.62, y: h * 0.18))
                div.addLine(to: CGPoint(x: w * 0.62, y: h * 0.82))
                ctx.stroke(div, with: .color(color), style: StrokeStyle(lineWidth: 1.4))

            case .chevronDown:
                var c = Path()
                c.move(to: CGPoint(x: w * 0.24, y: h * 0.38))
                c.addLine(to: CGPoint(x: w * 0.50, y: h * 0.66))
                c.addLine(to: CGPoint(x: w * 0.76, y: h * 0.38))
                ctx.stroke(c, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))

            case .externalLink:
                var p = Path()
                p.move(to: CGPoint(x: w * 0.30, y: h * 0.70))
                p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.26))
                p.move(to: CGPoint(x: w * 0.42, y: h * 0.26))
                p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.26))
                p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.58))
                ctx.stroke(p, with: .color(color), style: stroke)
            }
        }
        .frame(width: size, height: size)
    }

    static func mapped(from sfSymbolName: String?) -> CrispVectorIconKind? {
        guard let name = sfSymbolName else { return nil }
        switch name {
        case "arrow.triangle.2.circlepath", "arrow.down.to.line", "text.append":
            return .syncArrows
        case "play.fill", "play":
            return .playTriangle
        case "plus":
            return .plus
        case "minus.circle", "minus":
            return .minus
        case "externaldrive.badge.timemachine", "archivebox":
            return .archiveBox
        case "arrow.clockwise":
            return .refreshCW
        case "trash":
            return .trash
        case "sidebar.trailing":
            return .queueDrawer
        case "chevron.down":
            return .chevronDown
        case "arrow.up.forward.app":
            return .externalLink
        default:
            return nil
        }
    }
}

struct PrimaryActionButton: View {
    let title: String
    var icon: String? = nil
    var vectorIcon: CrispVectorIconKind? = nil
    var isDisabled: Bool = false
    var isLoading: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let resolvedVector = vectorIcon ?? CrispVectorIcon.mapped(from: icon)
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(AppTheme.pillPrimaryFg)
                } else if let resolvedVector {
                    CrispVectorIcon(kind: resolvedVector, color: AppTheme.pillPrimaryFg, size: 12.5)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                }

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(AppTheme.pillPrimaryFg)
            .padding(.horizontal, 14)
            .frame(height: 29)
            .background(
                Capsule()
                    .fill(AppTheme.pillPrimaryFill.opacity(isHovered && !isDisabled ? 0.86 : 1.0))
            )
            .opacity(isDisabled ? 0.38 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isLoading)
        .onHover { isHovered = $0 }
    }
}

struct SecondaryActionButton: View {
    let title: String
    var icon: String? = nil
    var vectorIcon: CrispVectorIconKind? = nil
    var iconTint: Color? = nil
    var tint: Color = AppTheme.textPrimary
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let resolvedVector = vectorIcon ?? CrispVectorIcon.mapped(from: icon)
        let resolvedIconColor = iconTint ?? tint
        Button(action: action) {
            HStack(spacing: 5.5) {
                if let resolvedVector {
                    CrispVectorIcon(kind: resolvedVector, color: resolvedIconColor, size: 11.5)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(resolvedIconColor)
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 12.5)
            .frame(height: 29)
            .background(
                Capsule()
                    .fill(isHovered && !isDisabled ? AppTheme.pillChipHover : AppTheme.pillChipFill)
            )
            .opacity(isDisabled ? 0.42 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
    }
}

/// Circular icon-only utility button (used for compact `Refresh`, `Delete`, etc. matching the capsule toolbar aesthetic).
struct CircularIconActionButton: View {
    let icon: CrispVectorIconKind
    var tint: Color = AppTheme.textPrimary
    var size: CGFloat = 29
    var iconSize: CGFloat = 12.5
    var isDisabled: Bool = false
    var helpText: String? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            CrispVectorIcon(kind: icon, color: tint, size: iconSize)
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(isHovered && !isDisabled ? AppTheme.pillChipHover : AppTheme.pillChipFill)
                )
                .opacity(isDisabled ? 0.42 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(helpText ?? "")
    }
}

// MARK: - Queue Toggle Button (Header-Docked Capsule Pill)

struct QueueToggleButton: View {
    @EnvironmentObject var app: AppCoordinator
    @State private var isHovered = false

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                app.isSyncQueuePanelExpanded = true
            }
        } label: {
            HStack(spacing: 6) {
                if app.activeSync != nil {
                    Circle()
                        .fill(AppTheme.statusGreen)
                        .frame(width: 6, height: 6)
                } else {
                    CrispVectorIcon(kind: .queueDrawer, color: AppTheme.textPrimary, size: 12.5)
                }
                if let sync = app.activeSync {
                    Text("Queue \(min(sync.completedCount + 1, sync.totalCount))/\(sync.totalCount)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text(app.syncQueueTracks.isEmpty ? "Queue" : "Queue (\(app.syncQueueTracks.count))")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(AppTheme.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(
                Capsule()
                    .fill(isHovered ? AppTheme.pillChipHover : AppTheme.pillChipFill)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Show Sync Queue Sidebar")
    }
}

// MARK: - Flat Search Field

struct FlatSearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textPrimary)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .frame(minWidth: 120, idealWidth: 168, maxWidth: 200, minHeight: 29, maxHeight: 29)
        .background(
            Capsule()
                .fill(AppTheme.bgMain)
        )
        .overlay(
            Capsule()
                .strokeBorder(AppTheme.border, lineWidth: 1)
        )
    }
}

// MARK: - 3-Way Theme Toggle (Light / Dark / Auto)

struct ThemeSegmentedControl: View {
    @Binding var selection: ThemePreference

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ThemePreference.allCases) { pref in
                let isSelected = selection == pref
                Button {
                    selection = pref
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: pref.symbolName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(pref.label)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(isSelected ? AppTheme.textPrimary : AppTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isSelected ? AppTheme.bgActive : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(pref.fullLabel)
            }
        }
        .padding(2)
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

// MARK: - Flat Status Badges

/// Compact green download icon + green iPod / orange slashed-iPod icon pair used across Spotify songs, playlists, and queue rows.
struct DownloadedAndIPodStatusIcons: View {
    /// Whether the MP3 is downloaded & cached on this Mac (or already downloaded onto the iPod).
    let isDownloaded: Bool
    /// Whether the song/playlist is synced onto the currently connected iPod.
    let isSyncedToIPod: Bool
    /// Background color behind the row/cell so the diagonal slash knock-out stroke looks crisp like a native SF Symbol `.slash`.
    var slashKnockoutColor: Color = AppTheme.bgMain
    var iconSize: CGFloat = 12.5
    var downloadHelp: String? = nil
    var ipodHelp: String? = nil

    var body: some View {
        let cellBoxSize = iconSize + 2.5
        HStack(spacing: 4) {
            if isDownloaded {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(AppTheme.statusGreen)
                    .frame(width: cellBoxSize, height: cellBoxSize, alignment: .center)
                    .help(downloadHelp ?? "Downloaded on this Mac (192 kbps MP3)")
            }

            if isSyncedToIPod {
                Image(systemName: "ipod")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(AppTheme.statusGreen)
                    .frame(width: cellBoxSize, height: cellBoxSize, alignment: .center)
                    .help(ipodHelp ?? "Synced to connected iPod")
            } else if isDownloaded {
                SlashedOrangeIPodIcon(
                    size: iconSize,
                    knockoutColor: slashKnockoutColor
                )
                .frame(width: cellBoxSize, height: cellBoxSize, alignment: .center)
                .help(ipodHelp ?? "Downloaded on Mac, not synced to this iPod")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Orange iPod glyph with a crisp SF-Symbols-style diagonal slash through it (signifying downloaded on Mac, not synced to connected iPod).
struct SlashedOrangeIPodIcon: View {
    var size: CGFloat = 12.5
    var knockoutColor: Color = AppTheme.bgMain

    var body: some View {
        ZStack {
            Image(systemName: "ipod")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(AppTheme.statusOrange)

            Canvas { context, canvasSize in
                var slash = Path()
                let inset: CGFloat = 1.2
                slash.move(to: CGPoint(x: inset, y: inset))
                slash.addLine(to: CGPoint(x: canvasSize.width - inset, y: canvasSize.height - inset))

                context.stroke(
                    slash,
                    with: .color(knockoutColor),
                    style: StrokeStyle(lineWidth: 2.8, lineCap: .round)
                )
                context.stroke(
                    slash,
                    with: .color(AppTheme.statusOrange),
                    style: StrokeStyle(lineWidth: 1.45, lineCap: .round)
                )
            }
            .frame(width: size + 2, height: size + 2)
            .allowsHitTesting(false)
        }
        .frame(width: size + 2, height: size + 2)
    }
}

/// Unified live sync stage indicator shared identically between Spotify playlist rows and the right-hand Sync Queue.
struct TrackSyncStatusBadge: View {
    let stage: TrackDownloadStage?
    let isAlreadyOnIPod: Bool
    var isCachedOnMac: Bool = false
    var knockoutColor: Color = AppTheme.bgMain
    let onRetry: () -> Void

    var body: some View {
        if isAlreadyOnIPod {
            DownloadedAndIPodStatusIcons(
                isDownloaded: true,
                isSyncedToIPod: true,
                slashKnockoutColor: knockoutColor,
                downloadHelp: isCachedOnMac
                    ? "Downloaded & cached on this Mac (192 kbps MP3)"
                    : "Downloaded & stored on iPod (192 kbps MP3)",
                ipodHelp: "Synced to connected iPod"
            )
        } else if let stage {
            switch stage {
            case .queued:
                HStack(spacing: 4) {
                    Image(systemName: "text.line.last.and.arrowtriangle.forward")
                        .font(.system(size: 9.5, weight: .medium))
                    Text("Queued")
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(AppTheme.textSecondary)

            case .matching:
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Matching")
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(AppTheme.textSecondary)

            case .matched:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.magnifyingglass")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Matched")
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(AppTheme.textSecondary)

            case .downloading(let progress):
                let pct = min(99, max(0, Int((progress * 100).rounded())))
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("\(pct)%")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(AppTheme.accent)

            case .tagging:
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("100%")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(AppTheme.accent)

            case .completed:
                DownloadedAndIPodStatusIcons(
                    isDownloaded: true,
                    isSyncedToIPod: true,
                    slashKnockoutColor: knockoutColor,
                    downloadHelp: "Downloaded & cached on this Mac (192 kbps MP3)",
                    ipodHelp: "Synced to connected iPod"
                )

            case .failed(let msg):
                Button(action: onRetry) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Retry")
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(AppTheme.danger)
                    .padding(.horizontal, 7)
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
        } else if isCachedOnMac {
            DownloadedAndIPodStatusIcons(
                isDownloaded: true,
                isSyncedToIPod: false,
                slashKnockoutColor: knockoutColor,
                downloadHelp: "Downloaded & cached on this Mac (192 kbps MP3) — syncs instantly",
                ipodHelp: "Not synced to connected iPod yet"
            )
        } else {
            Color.clear
                .frame(height: 1)
        }
    }
}

struct PodcastBookmarkBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform")
                .font(.system(size: 9, weight: .semibold))
            Text("Podcast")
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(AppTheme.textSecondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(AppTheme.bgSidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(AppTheme.border, lineWidth: 1)
        )
    }
}

// MARK: - Flat Cover Art Thumbnail (Zero Gradients, Crisp 1px Border)

struct CoverThumbnail: View {
    let url: URL?
    var titleSeed: String = ""
    var isLikedSongs: Bool = false
    var isPodcast: Bool = false
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 5

    @State private var loadedImage: NSImage?
    @State private var loadedForURL: URL?

    var body: some View {
        Group {
            if isLikedSongs {
                ZStack {
                    AppTheme.bgActive
                    Image(systemName: "heart.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                }
            } else if let url, let cached = (loadedForURL == url ? loadedImage : nil) ?? ArtworkDiskCache.shared.cachedImage(for: url) {
                Image(nsImage: cached)
                    .resizable()
                    .scaledToFill()
            } else {
                fallbackTile
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(AppTheme.border, lineWidth: 1)
        )
        .task(id: url) {
            guard let url else {
                loadedImage = nil
                loadedForURL = nil
                return
            }
            if let hit = ArtworkDiskCache.shared.cachedImage(for: url) {
                loadedImage = hit
                loadedForURL = url
                return
            }
            if await ArtworkDiskCache.shared.ensureCachedFile(for: url) != nil,
               let img = ArtworkDiskCache.shared.cachedImage(for: url) {
                loadedImage = img
                loadedForURL = url
            }
        }
    }

    private var fallbackTile: some View {
        ZStack {
            AppTheme.bgHover
            Image(systemName: isPodcast ? "waveform" : "music.note")
                .font(.system(size: size * 0.36, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }
}
