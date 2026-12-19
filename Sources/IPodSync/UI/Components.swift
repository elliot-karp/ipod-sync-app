import SwiftUI

// MARK: - Vector 4th-Gen Click-Wheel iPod Illustration

struct IPod4GArtworkView: View {
    var isConnected: Bool = true
    var isSyncing: Bool = false
    var scale: CGFloat = 1.0

    @State private var pulse = false

    var body: some View {
        let w: CGFloat = 44 * scale
        let h: CGFloat = 72 * scale
        let corner: CGFloat = 8 * scale

        ZStack {
            // Subtle ambient glow when connected/syncing
            if isConnected {
                RoundedRectangle(cornerRadius: corner + 4, style: .continuous)
                    .fill(isSyncing ? AppTheme.emerald.opacity(0.28) : AppTheme.iceAccent.opacity(0.18))
                    .frame(width: w + 6, height: h + 6)
                    .blur(radius: 8 * scale)
            }

            // Glossy acrylic white 4th-Gen shell
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isConnected
                            ? [Color(white: 0.98), Color(white: 0.89)]
                            : [Color(white: 0.30), Color(white: 0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: w, height: h)
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(Color.white.opacity(isConnected ? 0.85 : 0.18), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.45), radius: 6 * scale, y: 3 * scale)

            VStack(spacing: 6 * scale) {
                // 4th Gen Monochrome Backlit LCD Screen
                ZStack {
                    RoundedRectangle(cornerRadius: 3.2 * scale, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: isConnected
                                    ? [AppTheme.lcdBacklightTop, AppTheme.lcdBacklightBottom]
                                    : [Color(white: 0.16), Color(white: 0.13)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 3.2 * scale, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.42), lineWidth: 0.8 * scale)
                        )

                    if isConnected {
                        VStack(spacing: 1.5 * scale) {
                            HStack {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(AppTheme.lcdInk.opacity(0.65))
                                    .frame(width: 11 * scale, height: 1.6 * scale)
                                Spacer()
                                RoundedRectangle(cornerRadius: 0.8)
                                    .stroke(AppTheme.lcdInk.opacity(0.75), lineWidth: 0.7 * scale)
                                    .frame(width: 5.5 * scale, height: 2.6 * scale)
                            }
                            .padding(.horizontal, 2.8 * scale)

                            Rectangle()
                                .fill(AppTheme.lcdInk.opacity(0.25))
                                .frame(height: 0.6 * scale)

                            Spacer(minLength: 0)

                            if isSyncing {
                                Image(systemName: "nosign")
                                    .font(.system(size: 8.5 * scale, weight: .bold))
                                    .foregroundStyle(AppTheme.lcdInk)
                                    .opacity(pulse ? 0.35 : 0.92)
                            } else {
                                Image(systemName: "music.note")
                                    .font(.system(size: 8 * scale, weight: .bold))
                                    .foregroundStyle(AppTheme.lcdInk.opacity(0.85))
                            }

                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 2.2 * scale)
                    }
                }
                .frame(width: 33 * scale, height: 24 * scale)

                // Iconic Grey Click Wheel + White Center Select Button
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: isConnected
                                    ? [Color(white: 0.79), Color(white: 0.72)]
                                    : [Color(white: 0.23), Color(white: 0.19)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 26 * scale, height: 26 * scale)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.black.opacity(0.16), lineWidth: 0.6 * scale)
                        )

                    // Tiny wheel glyphs (MENU / << / >> / >||)
                    VStack {
                        Capsule()
                            .fill(Color.white.opacity(isConnected ? 0.9 : 0.3))
                            .frame(width: 6 * scale, height: 1.2 * scale)
                        Spacer()
                        Capsule()
                            .fill(Color.white.opacity(isConnected ? 0.9 : 0.3))
                            .frame(width: 4 * scale, height: 1.2 * scale)
                    }
                    .padding(.vertical, 2.6 * scale)
                    .frame(height: 26 * scale)

                    Circle()
                        .fill(
                            LinearGradient(
                                colors: isConnected
                                    ? [Color(white: 0.97), Color(white: 0.90)]
                                    : [Color(white: 0.28), Color(white: 0.24)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 9.5 * scale, height: 9.5 * scale)
                        .overlay(
                            Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5 * scale)
                        )
                }
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

// MARK: - 2004 Backlit Monochrome LCD Pill

struct RetroLCDStatusPill: View {
    let text: String
    var blinkingWarning: Bool = false

    @State private var blink = false

    var body: some View {
        HStack(spacing: 6) {
            if blinkingWarning {
                Image(systemName: "nosign")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(AppTheme.lcdInk)
                    .opacity(blink ? 0.25 : 1.0)
            } else {
                Circle()
                    .fill(AppTheme.lcdInk)
                    .frame(width: 5, height: 5)
            }

            Text(text.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .tracking(0.6)
                .foregroundStyle(AppTheme.lcdInk)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [AppTheme.lcdBacklightTop, AppTheme.lcdBacklightBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.black.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: AppTheme.iceAccent.opacity(0.22), radius: 6)
        .onAppear {
            if blinkingWarning {
                withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                    blink = true
                }
            }
        }
    }
}

// MARK: - Boutique Action Buttons

struct PrimaryEmeraldButton: View {
    let title: String
    var icon: String? = nil
    var isDisabled: Bool = false
    var isLoading: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.black)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12.5, weight: .bold))
                }

                Text(title)
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(Color.black.opacity(0.92))
            .padding(.horizontal, 16)
            .padding(.vertical, 8.5)
            .background(
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: isHovered && !isDisabled
                                ? [AppTheme.emeraldSoft, AppTheme.emerald]
                                : [AppTheme.emerald, AppTheme.emerald.opacity(0.88)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8)
            )
            .shadow(
                color: isDisabled ? .clear : AppTheme.emerald.opacity(isHovered ? 0.42 : 0.24),
                radius: isHovered ? 12 : 7,
                y: 2
            )
            .scaleEffect(isHovered && !isDisabled ? 1.015 : 1.0)
            .opacity(isDisabled ? 0.42 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isHovered)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isLoading)
        .onHover { isHovered = $0 }
    }
}

struct GlassActionButton: View {
    let title: String
    var icon: String? = nil
    var tint: Color = AppTheme.textPrimary
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 12.5)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(Color.white.opacity(isHovered && !isDisabled ? 0.11 : 0.065))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(isHovered ? 0.18 : 0.10), lineWidth: 0.8)
            )
            .opacity(isDisabled ? 0.4 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isHovered)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Status Pills

struct OnIPodBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10, weight: .bold))
            Text("On iPod")
                .font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(AppTheme.emeraldSoft)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule().fill(AppTheme.emerald.opacity(0.14))
        )
        .overlay(
            Capsule().strokeBorder(AppTheme.emerald.opacity(0.32), lineWidth: 0.7)
        )
    }
}

struct PodcastBookmarkBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform")
                .font(.system(size: 9.5, weight: .bold))
            Text("Podcast")
                .font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(AppTheme.iceAccent)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule().fill(AppTheme.iceAccent.opacity(0.14))
        )
        .overlay(
            Capsule().strokeBorder(AppTheme.iceAccent.opacity(0.30), lineWidth: 0.7)
        )
    }
}

// MARK: - Cover Art Thumbnail With Fallback Gradient

struct CoverThumbnail: View {
    let url: URL?
    var titleSeed: String = ""
    var isLikedSongs: Bool = false
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 7

    var body: some View {
        Group {
            if isLikedSongs {
                ZStack {
                    LinearGradient(
                        colors: [
                            Color(red: 0.28, green: 0.16, blue: 0.92),
                            Color(red: 0.54, green: 0.78, blue: 0.72)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "heart.fill")
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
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
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
        )
    }

    private var fallbackTile: some View {
        let hue = Double(abs(titleSeed.hashValue % 360)) / 360.0
        return ZStack {
            LinearGradient(
                colors: [
                    Color(hue: hue, saturation: 0.55, brightness: 0.42),
                    Color(hue: fmod(hue + 0.12, 1.0), saturation: 0.65, brightness: 0.22)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
        }
    }
}
