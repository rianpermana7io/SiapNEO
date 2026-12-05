import SwiftUI
import WebKit
import PDFKit
import UIKit

// MARK: - Hex Color Helper

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// MARK: - Theme Preferences (Matches Android v2 ThemeState)

enum SiapThemeMode: String, CaseIterable, Identifiable {
    case light = "light"
    case dark = "dark"
    case system = "system"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .light: return "Terang"
        case .dark: return "Gelap"
        case .system: return "Sistem"
        }
    }
    var icon: String {
        switch self {
        case .light: return "sun.max.fill"
        case .dark: return "circle.lefthalf.filled"
        case .system: return "desktopcomputer"
        }
    }
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum SiapUiDensity: String, CaseIterable, Identifiable {
    case standard = "STANDARD"
    case compactPro = "COMPACT_PRO"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: return "Standar"
        case .compactPro: return "Kompak Pro"
        }
    }
}

// MARK: - V2 Component Tokens (Exact port of V2ComponentTokens.java)

struct V2ComponentTokens {
    static let screenHorizontalPadding: CGFloat = 12
    static let cardPaddingHorizontal: CGFloat = 11
    static let cardPaddingVertical: CGFloat = 9
    static let itemSpacing: CGFloat = 8
    static let sectionSpacing: CGFloat = 14
    static let cardRadius: CGFloat = 14
    static let sheetRadius: CGFloat = 20
    static let buttonRadius: CGFloat = 10
    static let inputRadius: CGFloat = 10
    static let chipRadius: CGFloat = 999
    static let slotRadius: CGFloat = 12
    static let cardBorderWidth: CGFloat = 1
    static let accentStripeWidth: CGFloat = 3.5
    static let topBarHeight: CGFloat = 46
    static let ultraSlimBottomNavHeight: CGFloat = 48
    static let navActiveRuleHeight: CGFloat = 2.5
    static let buttonVisualHeight: CGFloat = 40
    static let minTouchTarget: CGFloat = 48
    static let portraitSlotAspectRatio: CGFloat = 0.78
}

// MARK: - V2 Status Tone (Exact port of V2StatusTone.java)

enum V2StatusTone {
    case siap       // Red
    case proses     // Green
    case pending    // Amber
    case selesai    // Blue
    case neutral    // SurfaceContainer / Ink
    case accent     // AccentContainer / OnAccentContainer
}

// MARK: - Exact Port of Android SIAP NEO v2.0.0 V2Primitives + V2ColorTokens

struct SiapColors {
    let isDark: Bool

    // V2 Primary Surface & Canvas Tokens
    let canvas: Color
    let surface: Color
    let surfaceContainer: Color
    let headerSurface: Color
    let headerOnSurface: Color
    let headerBrandStart: Color
    let headerBrandEnd: Color
    let headerOnBrand: Color
    let headerOnBrandMuted: Color
    let headerOnBrandAccent: Color

    // V2 Ink & Borders (Updated with v2.1.1 V2ColorTokens card shadow/outerBorder/innerDivider)
    let ink: Color
    let inkMuted: Color
    let border: Color
    let cardOuterBorder: Color
    let cardInnerDivider: Color
    let cardShadowColor: Color
    let cardShadowInnerRim: Color
    let daftarIpCardOuterBorder: Color
    let outline: Color

    // V2 Actions & Accent Containers
    let primary: Color
    let onPrimary: Color
    let secondary: Color
    let onSecondary: Color
    let accentContainer: Color
    let onAccentContainer: Color

    // V2 Command Bar & Search Field Tokens
    let commandBarBg: Color
    let commandBarBorder: Color
    let searchFieldBg: Color
    let searchFieldBorder: Color
    let searchFieldText: Color
    let searchFieldPlaceholder: Color
    let searchActionBg: Color
    let searchActionDisabledFg: Color

    // V2 Solid Action Tokens
    let dangerSolid: Color
    let onDangerSolid: Color
    let successSolid: Color
    let onSuccessSolid: Color
    let whatsappSolid: Color

    // V2 Semantic Status Pairs
    let statusSiapBg: Color
    let statusSiapFg: Color
    let statusProsesBg: Color
    let statusProsesFg: Color
    let statusPendingBg: Color
    let statusPendingFg: Color
    let statusSelesaiBg: Color
    let statusSelesaiFg: Color
    let statusNeutralBg: Color
    let statusNeutralFg: Color

    // My Task Highlight (TPS Monitoring)
    let myTaskBg: Color
    let myTaskBorder: Color
    let myTaskText: Color

    // Warning / Atensi Box
    let warningBoxBg: Color
    let warningBoxBorder: Color
    let warningBoxText: Color

    // Gradients
    let headerGradient: LinearGradient
    let cardGradient: LinearGradient

    // Backward-compatible aliases so existing views adopt v2 palette cleanly
    var backdrop: Color { canvas }
    var surfaceElevated: Color { surfaceContainer }
    var cardBorder: Color { border }
    var divider: Color { border }
    var textPrimary: Color { ink }
    var textSecondary: Color { inkMuted }
    var textHint: Color { outline }
    var primaryAction: Color { primary }
    var onPrimaryAction: Color { onPrimary }
    var primaryContainer: Color { accentContainer }
    var onPrimaryContainer: Color { onAccentContainer }
    var success: Color { statusProsesFg }
    var danger: Color { statusSiapFg }
    var warning: Color { statusPendingFg }

    // Fixed V2 brand accents
    static let brandNavyDark = Color(hex: 0x0B1622)
    static let brandNavy = Color(hex: 0x153243)
    static let brandTeal = Color(hex: 0x184E54)
    static let brandTealSecondary = Color(hex: 0x0D6469)
    static let brandAmber = Color(hex: 0xF59E0B)
    static let brandGoldSoft = Color(hex: 0xFDE68A)
    static let brandSky = Color(hex: 0x38BDF8)
    static let hintOnNavy = Color(hex: 0xE2ECF3)
    static let myTaskGold = Color(hex: 0xCA8A04)

    static let light = SiapColors(
        isDark: false,
        canvas: Color(hex: 0xD0D7E0),
        surface: Color(hex: 0xFFFFFF),
        surfaceContainer: Color(hex: 0xECF1F6),
        headerSurface: Color(hex: 0xFFFFFF),
        headerOnSurface: Color(hex: 0x0F1B24),
        headerBrandStart: Color(hex: 0x153243),
        headerBrandEnd: Color(hex: 0x184E54),
        headerOnBrand: Color(hex: 0xFFFFFF),
        headerOnBrandMuted: Color(hex: 0xE2ECF3),
        headerOnBrandAccent: Color(hex: 0xFDE68A),
        ink: Color(hex: 0x0F1B24),
        inkMuted: Color(hex: 0x3B4B59),
        border: Color(hex: 0xCDD8E0),
        cardOuterBorder: Color(hex: 0x8292A2),
        cardInnerDivider: Color(hex: 0xE5EAF0),
        cardShadowColor: Color(hex: 0x0F172A),
        cardShadowInnerRim: Color(hex: 0xE2E8F0),
        daftarIpCardOuterBorder: Color(hex: 0x8292A2),
        outline: Color(hex: 0x566876),
        primary: Color(hex: 0x153243),
        onPrimary: Color(hex: 0xFFFFFF),
        secondary: Color(hex: 0x0D6469),
        onSecondary: Color(hex: 0xFFFFFF),
        accentContainer: Color(hex: 0xDDF0F0),
        onAccentContainer: Color(hex: 0x0A464A),
        commandBarBg: Color(hex: 0x153243),
        commandBarBorder: Color.clear,
        searchFieldBg: Color(hex: 0x284658),
        searchFieldBorder: Color(hex: 0x587C92),
        searchFieldText: Color(hex: 0xFFFFFF),
        searchFieldPlaceholder: Color(hex: 0xD6E4EE),
        searchActionBg: Color(hex: 0x284658),
        searchActionDisabledFg: Color(hex: 0xB5C7D4),
        dangerSolid: Color(hex: 0xB91C1C),
        onDangerSolid: Color(hex: 0xFFFFFF),
        successSolid: Color(hex: 0x047857),
        onSuccessSolid: Color(hex: 0xFFFFFF),
        whatsappSolid: Color(hex: 0x15803D),
        statusSiapBg: Color(hex: 0xFDECEC),
        statusSiapFg: Color(hex: 0x941616),
        statusProsesBg: Color(hex: 0xE6F6EE),
        statusProsesFg: Color(hex: 0x0E5A36),
        statusPendingBg: Color(hex: 0xFEF4DD),
        statusPendingFg: Color(hex: 0x783F04),
        statusSelesaiBg: Color(hex: 0xE6F3FB),
        statusSelesaiFg: Color(hex: 0x0C4A6E),
        statusNeutralBg: Color(hex: 0xE3EBF0),
        statusNeutralFg: Color(hex: 0x0F1B24),
        myTaskBg: Color(hex: 0xFEFCE8),
        myTaskBorder: Color(hex: 0xCA8A04),
        myTaskText: Color(hex: 0x783F04),
        warningBoxBg: Color(hex: 0xFEF4DD),
        warningBoxBorder: Color(hex: 0xA16207),
        warningBoxText: Color(hex: 0x783F04),
        headerGradient: LinearGradient(
            colors: [Color(hex: 0x153243), Color(hex: 0x184E54)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        ),
        cardGradient: LinearGradient(
            colors: [Color(hex: 0x153243), Color(hex: 0x184E54)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    )

    static let dark = SiapColors(
        isDark: true,
        canvas: Color(hex: 0x070E16),
        surface: Color(hex: 0x152433),
        surfaceContainer: Color(hex: 0x1D3043),
        headerSurface: Color(hex: 0x152433),
        headerOnSurface: Color(hex: 0xF1F5F9),
        headerBrandStart: Color(hex: 0x0B1622),
        headerBrandEnd: Color(hex: 0x132939),
        headerOnBrand: Color(hex: 0xF1F5F9),
        headerOnBrandMuted: Color(hex: 0xC7D6E5),
        headerOnBrandAccent: Color(hex: 0xFDE68A),
        ink: Color(hex: 0xF1F5F9),
        inkMuted: Color(hex: 0xADC0D3),
        border: Color(hex: 0x283D52),
        cardOuterBorder: Color(hex: 0x39536E),
        cardInnerDivider: Color(hex: 0x24384C),
        cardShadowColor: Color(hex: 0xCBD5E1),
        cardShadowInnerRim: Color(hex: 0xE2E8F0),
        daftarIpCardOuterBorder: Color(hex: 0x4B6B8C),
        outline: Color(hex: 0x8399B0),
        primary: Color(hex: 0x2DD4BF),
        onPrimary: Color(hex: 0x042422),
        secondary: Color(hex: 0xF59E0B),
        onSecondary: Color(hex: 0x1E1202),
        accentContainer: Color(hex: 0x16353A),
        onAccentContainer: Color(hex: 0x99F6E4),
        commandBarBg: Color(hex: 0x132536),
        commandBarBorder: Color(hex: 0x3A5570),
        searchFieldBg: Color(hex: 0x08111B),
        searchFieldBorder: Color(hex: 0x567490),
        searchFieldText: Color(hex: 0xFFFFFF),
        searchFieldPlaceholder: Color(hex: 0xB8CCE0),
        searchActionBg: Color(hex: 0x1C354C),
        searchActionDisabledFg: Color(hex: 0x9EB3C8),
        dangerSolid: Color(hex: 0xB91C1C),
        onDangerSolid: Color(hex: 0xFFFFFF),
        successSolid: Color(hex: 0x047857),
        onSuccessSolid: Color(hex: 0xFFFFFF),
        whatsappSolid: Color(hex: 0x15803D),
        statusSiapBg: Color(hex: 0x3D1114),
        statusSiapFg: Color(hex: 0xFCA5A5),
        statusProsesBg: Color(hex: 0x072E1E),
        statusProsesFg: Color(hex: 0x6EE7B7),
        statusPendingBg: Color(hex: 0x3B2205),
        statusPendingFg: Color(hex: 0xFDE68A),
        statusSelesaiBg: Color(hex: 0x0B2942),
        statusSelesaiFg: Color(hex: 0x7DD3FC),
        statusNeutralBg: Color(hex: 0x1B2C3C),
        statusNeutralFg: Color(hex: 0xF1F5F9),
        myTaskBg: Color(hex: 0x1F1B13),
        myTaskBorder: Color(hex: 0xF59E0B),
        myTaskText: Color(hex: 0xFDE68A),
        warningBoxBg: Color(hex: 0x3B2205),
        warningBoxBorder: Color(hex: 0xF59E0B),
        warningBoxText: Color(hex: 0xFDE68A),
        headerGradient: LinearGradient(
            colors: [Color(hex: 0x0B1622), Color(hex: 0x132939)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        ),
        cardGradient: LinearGradient(
            colors: [Color(hex: 0x0B1622), Color(hex: 0x132939)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    )

    static func forScheme(_ scheme: ColorScheme) -> SiapColors {
        scheme == .dark ? .dark : .light
    }

    func toneColors(_ tone: V2StatusTone) -> (bg: Color, fg: Color) {
        switch tone {
        case .siap: return (statusSiapBg, statusSiapFg)
        case .proses: return (statusProsesBg, statusProsesFg)
        case .pending: return (statusPendingBg, statusPendingFg)
        case .selesai: return (statusSelesaiBg, statusSelesaiFg)
        case .neutral: return (statusNeutralBg, statusNeutralFg)
        case .accent: return (accentContainer, onAccentContainer)
        }
    }

    /// Exact 1:1 port of Android v2 statusColors
    func statusBadgeStyle(for rawStatus: String) -> (bg: Color, fg: Color, accent: Color) {
        let s = rawStatus.uppercased()
        if s.contains("TOLAK") || s.contains("BATAL") || s.contains("REJECT") {
            return (statusSiapBg, statusSiapFg, isDark ? Color(hex: 0xF87171) : Color(hex: 0xDC2626))
        }
        if s.contains("SIAP") && !s.contains("BELUM") {
            return (statusSiapBg, statusSiapFg, isDark ? Color(hex: 0xF87171) : Color(hex: 0xDC2626))
        }
        if s.contains("SEDANG") || s.contains("PROSES") || s.contains("PROGRESS") {
            return (statusProsesBg, statusProsesFg, isDark ? Color(hex: 0x34D399) : Color(hex: 0x16A34A))
        }
        if (s.contains("BAP") && !s.contains("BELUM")) || s.contains("SELESAI") || s.contains("DONE") || s.contains("SPPB") {
            return (statusSelesaiBg, statusSelesaiFg, isDark ? Color(hex: 0x38BDF8) : Color(hex: 0x0284C7))
        }
        if s.contains("IP") || s.contains("BELUM") || s.contains("PPK") || s.contains("MENUNGGU") || s.contains("PENDING") || s.contains("TUNDA") || s.contains("HOLD") {
            return (statusPendingBg, statusPendingFg, isDark ? Color(hex: 0xF59E0B) : Color(hex: 0xD97706))
        }
        return (statusNeutralBg, statusNeutralFg, outline)
    }

    /// Jalur colors matching Android PendokBrowseScreenKt.getJalurColors
    func jalurBadgeStyle(for rawJalur: String) -> (bg: Color, fg: Color, border: Color) {
        let s = rawJalur.uppercased()
        if s.contains("MERAH") {
            return (statusSiapBg, statusSiapFg, statusSiapFg.opacity(0.38))
        }
        if s.contains("KUNING") {
            return (statusPendingBg, statusPendingFg, statusPendingFg.opacity(0.38))
        }
        if s.contains("HIJAU") {
            return (statusProsesBg, statusProsesFg, statusProsesFg.opacity(0.38))
        }
        return (surfaceContainer, ink, border)
    }
}

// MARK: - V2 Core Shared Components (Exact port of V2CoreComponentsKt)

struct V2StatusChip: View {
    let text: String
    let tone: V2StatusTone
    let colors: SiapColors
    var icon: String? = nil

    var body: some View {
        let pair = colors.toneColors(tone)
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
            }
            Text(text)
                .font(.system(size: 11, weight: .bold))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(pair.bg)
        .foregroundStyle(pair.fg)
        .clipShape(Capsule())
    }
}

struct V2TonalTopBar<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    let colors: SiapColors
    var onBack: (() -> Void)? = nil
    var backIcon: String = "chevron.left"
    @ViewBuilder var trailing: () -> Trailing

    init(
        title: String,
        subtitle: String? = nil,
        colors: SiapColors,
        onBack: (() -> Void)? = nil,
        backIcon: String = "chevron.left",
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.colors = colors
        self.onBack = onBack
        self.backIcon = backIcon
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 10) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: backIcon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(colors.headerOnSurface)
                        .frame(width: 36, height: 36)
                        .background(colors.surfaceContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(colors.headerOnSurface)
                    .lineLimit(1)
                if let sub = subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(colors.inkMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            trailing()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: V2ComponentTokens.topBarHeight)
        .background(colors.headerSurface.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) {
            Rectangle().fill(colors.border).frame(height: 1)
        }
    }
}

extension V2TonalTopBar where Trailing == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        colors: SiapColors,
        onBack: (() -> Void)? = nil,
        backIcon: String = "chevron.left"
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            colors: colors,
            onBack: onBack,
            backIcon: backIcon,
            trailing: { EmptyView() }
        )
    }
}

struct V2CopyableMetadataRow: View {
    let label: String
    let value: String
    let colors: SiapColors
    let onCopy: () -> Void

    var body: some View {
        Button(action: onCopy) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(colors.inkMuted)
                    Text(value.isEmpty ? "-" : value)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(colors.ink)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(colors.secondary)
                    .frame(width: 36, height: 36)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(colors.border, lineWidth: 1)
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(colors.surfaceContainer)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(colors.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Legacy Reusable SIAP NEO Shared Widgets (Updated with V2 Tokens)

struct SiapStatusChip: View {
    let text: String
    let colors: SiapColors

    var body: some View {
        let st = colors.statusBadgeStyle(for: text)
        Text(text.isEmpty ? "BELUM PERIKSA" : text.uppercased())
            .font(.system(size: 10.5, weight: .bold, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(st.bg)
            .foregroundStyle(st.fg)
            .overlay(
                Capsule().stroke(st.accent.opacity(colors.isDark ? 0.45 : 0.25), lineWidth: 1)
            )
            .clipShape(Capsule())
    }
}

struct SiapMetaTag: View {
    let icon: String?
    let text: String
    let bg: Color
    let fg: Color

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            }
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(bg)
        .foregroundStyle(fg)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

struct SiapFilledButton: View {
    let title: String
    let icon: String?
    let bg: Color
    let fg: Color
    let isLoading: Bool
    let action: () -> Void

    init(
        _ title: String,
        icon: String? = nil,
        bg: Color,
        fg: Color,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.bg = bg
        self.fg = fg
        self.isLoading = isLoading
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if isLoading {
                    ProgressView().tint(fg).scaleEffect(0.85)
                } else if let icon {
                    Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                }
                Text(title).font(.system(size: 13.5, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .padding(.horizontal, 12)
            .background(bg)
            .foregroundStyle(fg)
            .clipShape(RoundedRectangle(cornerRadius: V2ComponentTokens.buttonRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct SiapOutlinedButton: View {
    let title: String
    let icon: String?
    let color: Color
    let bg: Color
    let action: () -> Void

    init(
        _ title: String,
        icon: String? = nil,
        color: Color,
        bg: Color = .clear,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.color = color
        self.bg = bg
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 13.5, weight: .semibold))
                }
                Text(title).font(.system(size: 13, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 10)
            .background(bg)
            .foregroundStyle(color)
            .overlay(
                RoundedRectangle(cornerRadius: V2ComponentTokens.buttonRadius, style: .continuous)
                    .stroke(color.opacity(0.65), lineWidth: 1.2)
            )
            .clipShape(RoundedRectangle(cornerRadius: V2ComponentTokens.buttonRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Live WIB Clock View (Matches v2 HomeTopBar LiveClockText)

struct SiapLiveClockText: View {
    var foreground: Color = Color(hex: 0x3B4B59)
    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private static let formatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "id_ID")
        df.timeZone = TimeZone(identifier: "Asia/Jakarta")
        df.dateFormat = "EEE, dd MMM • HH:mm:ss 'WIB'"
        return df
    }()

    var body: some View {
        Text(Self.formatter.string(from: now))
            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            .foregroundStyle(foreground)
            .onReceive(timer) { date in
                now = date
            }
    }
}

// MARK: - V2 Interactive PDFKit Viewer with Fast Search, Orange Highlights, Green Active Frame & Zoom Control

final class SiapPdfController: ObservableObject {
    @Published var currentPage: Int = 1
    @Published var totalPages: Int = 0
    @Published var zoomPercent: Int = 100
    @Published var searchQuery: String = ""
    @Published var isSearching: Bool = false
    @Published var matchCount: Int = 0
    @Published var currentMatchIndex: Int = 0
    @Published var currentMatchPage: Int = 1
    @Published var isLikelyScanned: Bool = false

    fileprivate weak var pdfView: PDFView?
    fileprivate var baseFitScale: CGFloat = 1.0
    fileprivate var matches: [PDFSelection] = []
    fileprivate var activeAnnotations: [(page: PDFPage, annotation: PDFAnnotation)] = []
    private var searchWorkItem: DispatchWorkItem?

    func attach(_ view: PDFView) {
        self.pdfView = view
        if let doc = view.document {
            totalPages = doc.pageCount
            currentPage = currentPageNumber(in: view)
            baseFitScale = max(view.scaleFactorForSizeToFit, 0.1)
            zoomPercent = max(100, min(500, Int(round((view.scaleFactor / baseFitScale) * 100))))
        }
    }

    func updateCurrentPage() {
        guard let view = pdfView else { return }
        let p = currentPageNumber(in: view)
        if p != currentPage {
            currentPage = p
        }
        let fit = max(baseFitScale, 0.1)
        let pct = max(100, min(500, Int(round((view.scaleFactor / fit) * 100))))
        if abs(pct - zoomPercent) >= 2 {
            zoomPercent = pct
        }
    }

    private func currentPageNumber(in view: PDFView) -> Int {
        guard let doc = view.document, let cur = view.currentPage else { return 1 }
        return doc.index(for: cur) + 1
    }

    func setZoomPercent(_ percent: Int) {
        let clamped = max(100, min(500, percent))
        zoomPercent = clamped
        guard let view = pdfView else { return }
        let fit = max(view.scaleFactorForSizeToFit, 0.1)
        baseFitScale = fit
        view.scaleFactor = fit * (CGFloat(clamped) / 100.0)
    }

    func zoomIn() {
        setZoomPercent(zoomPercent + 50)
    }

    func zoomOut() {
        setZoomPercent(zoomPercent - 50)
    }

    func resetFit() {
        zoomPercent = 100
        guard let view = pdfView else { return }
        let fit = max(view.scaleFactorForSizeToFit, 0.1)
        baseFitScale = fit
        view.scaleFactor = fit
        view.autoScales = true
    }

    func jumpToPage(_ pageNumber: Int) {
        guard let view = pdfView, let doc = view.document, doc.pageCount > 0 else { return }
        let idx = max(0, min(doc.pageCount - 1, pageNumber - 1))
        if let page = doc.page(at: idx) {
            view.go(to: page)
            currentPage = idx + 1
        }
    }

    func scheduleSearch(_ query: String) {
        searchQuery = query
        searchWorkItem?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < 2 {
            clearHighlights()
            matchCount = 0
            currentMatchIndex = 0
            isSearching = false
            isLikelyScanned = false
            return
        }
        isSearching = true
        let work = DispatchWorkItem { [weak self] in
            self?.performSearch(trimmed)
        }
        searchWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func clearSearch() {
        searchQuery = ""
        searchWorkItem?.cancel()
        clearHighlights()
        matchCount = 0
        currentMatchIndex = 0
        isSearching = false
        isLikelyScanned = false
    }

    private func performSearch(_ query: String) {
        guard let view = pdfView, let doc = view.document else {
            isSearching = false
            return
        }
        // Check if PDF has text layer (avoid false scanned message on text PDFs)
        var totalChars = 0
        let samplePages = min(doc.pageCount, 5)
        for i in 0..<samplePages {
            totalChars += (doc.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0)
        }
        let likelyScanned = doc.pageCount > 0 && totalChars < 12

        let found = doc.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
        matches = found
        matchCount = found.count
        isLikelyScanned = found.isEmpty && likelyScanned
        isSearching = false

        if found.isEmpty {
            clearHighlights()
            currentMatchIndex = 0
            return
        }
        currentMatchIndex = 0
        applyHighlightsAndFocus(index: 0, in: view, doc: doc)
    }

    func nextMatch() {
        guard !matches.isEmpty, let view = pdfView, let doc = view.document else { return }
        let next = (currentMatchIndex + 1) % matches.count
        currentMatchIndex = next
        applyHighlightsAndFocus(index: next, in: view, doc: doc)
    }

    func prevMatch() {
        guard !matches.isEmpty, let view = pdfView, let doc = view.document else { return }
        let prev = (currentMatchIndex - 1 + matches.count) % matches.count
        currentMatchIndex = prev
        applyHighlightsAndFocus(index: prev, in: view, doc: doc)
    }

    private func clearHighlights() {
        for entry in activeAnnotations {
            entry.page.removeAnnotation(entry.annotation)
        }
        activeAnnotations.removeAll()
        pdfView?.highlightedSelections = nil
    }

    private func applyHighlightsAndFocus(index: Int, in view: PDFView, doc: PDFDocument) {
        clearHighlights()

        // Track pages that contain matches for Green #16A34A frame border
        var matchedPageIndices = Set<Int>()
        for (i, sel) in matches.enumerated() {
            let isActive = (i == index)
            for page in sel.pages {
                let pIdx = doc.index(for: page)
                matchedPageIndices.insert(pIdx)
                let rect = sel.bounds(for: page)
                let padded = rect.insetBy(dx: -2, dy: -2)
                let ann = PDFAnnotation(bounds: padded, forType: .square, withProperties: nil)
                if isActive {
                    // Active focused match: Amber-500 #F59E0B @ 80% + Amber-600 #D97706 border
                    ann.interiorColor = UIColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 0.55)
                    ann.color = UIColor(red: 0.851, green: 0.467, blue: 0.024, alpha: 0.95)
                    let border = PDFBorder()
                    border.lineWidth = 2.0
                    ann.border = border
                } else {
                    // Other matches: Amber-400 #FBBF24 @ 33% + Yellow-500 #EAB308 border
                    ann.interiorColor = UIColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 0.33)
                    ann.color = UIColor(red: 0.918, green: 0.702, blue: 0.031, alpha: 0.80)
                    let border = PDFBorder()
                    border.lineWidth = 1.0
                    ann.border = border
                }
                page.addAnnotation(ann)
                activeAnnotations.append((page, ann))
            }
        }

        // Green #16A34A page frame border on every page with matches (matching Android PdfPageItem)
        for pIdx in matchedPageIndices {
            guard let page = doc.page(at: pIdx) else { continue }
            let box = page.bounds(for: .cropBox).insetBy(dx: 3, dy: 3)
            let frameAnn = PDFAnnotation(bounds: box, forType: .square, withProperties: nil)
            frameAnn.interiorColor = .clear
            frameAnn.color = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 0.92)
            let border = PDFBorder()
            border.lineWidth = 3.0
            frameAnn.border = border
            page.addAnnotation(frameAnn)
            activeAnnotations.append((page, frameAnn))
        }

        let target = matches[index]
        if let firstPage = target.pages.first {
            let pNum = doc.index(for: firstPage) + 1
            currentMatchPage = pNum
            currentPage = pNum
            let bounds = target.bounds(for: firstPage)
            view.go(to: bounds.insetBy(dx: -36, dy: -60), on: firstPage)
        }
    }
}

struct SiapPdfKitView: UIViewRepresentable {
    let url: URL
    let rotationDegrees: Int
    var controller: SiapPdfController? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.minScaleFactor = 0.5
        pdfView.maxScaleFactor = 6.0
        pdfView.backgroundColor = UIColor(red: 0.04, green: 0.07, blue: 0.09, alpha: 1.0)
        if let doc = PDFDocument(url: url) {
            pdfView.document = doc
        }
        context.coordinator.observe(pdfView)
        DispatchQueue.main.async {
            controller?.attach(pdfView)
        }
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.controller = controller
        if pdfView.document?.documentURL != url {
            if let doc = PDFDocument(url: url) {
                pdfView.document = doc
                DispatchQueue.main.async {
                    controller?.attach(pdfView)
                }
            }
        }
        if let doc = pdfView.document {
            let normRot = ((rotationDegrees % 360) + 360) % 360
            var changed = false
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i), page.rotation != normRot {
                    page.rotation = normRot
                    changed = true
                }
            }
            if changed {
                pdfView.layoutDocumentView()
            }
        }
    }

    final class Coordinator: NSObject {
        weak var controller: SiapPdfController?
        private var pageObserver: NSObjectProtocol?
        private var scaleObserver: NSObjectProtocol?

        init(controller: SiapPdfController?) {
            self.controller = controller
        }

        func observe(_ pdfView: PDFView) {
            pageObserver = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] _ in
                self?.controller?.updateCurrentPage()
            }
            scaleObserver = NotificationCenter.default.addObserver(
                forName: .PDFViewScaleChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] _ in
                self?.controller?.updateCurrentPage()
            }
        }

        deinit {
            if let o = pageObserver { NotificationCenter.default.removeObserver(o) }
            if let o = scaleObserver { NotificationCenter.default.removeObserver(o) }
        }
    }
}

struct SiapShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Fallback WebView

struct SiapWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.isOpaque = false
        wv.backgroundColor = UIColor(red: 0.04, green: 0.07, blue: 0.09, alpha: 1.0)
        wv.load(URLRequest(url: url))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
