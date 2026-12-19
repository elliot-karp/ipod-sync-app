import SwiftUI
import AppKit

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

// MARK: - Flat Action Buttons (Zero Wrapping, Zero Shadows, Zero Gradients)

struct PrimaryActionButton: View {
    let title: String
    var icon: String? = nil
    var isDisabled: Bool = false
    var isLoading: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(AppTheme.accentFg)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                }

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(AppTheme.accentFg)
            .padding(.horizontal, 12)
            .frame(height: 29)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(AppTheme.accent.opacity(isHovered && !isDisabled ? 0.88 : 1.0))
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
    var iconTint: Color? = nil
    var tint: Color = AppTheme.textPrimary
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(iconTint ?? tint)
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .frame(height: 29)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered && !isDisabled ? AppTheme.bgHover : AppTheme.bgMain)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(AppTheme.border, lineWidth: 1)
            )
            .opacity(isDisabled ? 0.42 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Queue Toggle Button (Header-Docked)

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
                        .fill(AppTheme.accent)
                        .frame(width: 6, height: 6)
                } else {
                    Image(systemName: "sidebar.trailing")
                        .font(.system(size: 11, weight: .semibold))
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
            .foregroundStyle(app.activeSync != nil ? AppTheme.accent : AppTheme.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 27)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? AppTheme.bgHover : AppTheme.bgMain)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(app.activeSync != nil ? AppTheme.accent.opacity(0.6) : AppTheme.border, lineWidth: 1)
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
        .padding(.horizontal, 9)
        .frame(minWidth: 120, idealWidth: 168, maxWidth: 200, minHeight: 29, maxHeight: 29)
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

struct OnIPodBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(AppTheme.accent)
            Text("On iPod")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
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
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 5

    var body: some View {
        Group {
            if isLikedSongs {
                ZStack {
                    AppTheme.bgActive
                    Image(systemName: "heart.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                }
            } else if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFill()
                    default:
                        fallbackTile
                    }
                }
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
    }

    private var fallbackTile: some View {
        ZStack {
            AppTheme.bgHover
            Image(systemName: "music.note")
                .font(.system(size: size * 0.36, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }
}
