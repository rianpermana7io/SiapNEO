import SwiftUI
import UIKit
import CoreText

// MARK: - 1. SiapFontType (1:1 Port of Android v2.1.1 core/designsystem/SiapFontType.java)

enum SiapFontType: String, CaseIterable, Identifiable, Codable {
    case ibmPlexSans = "IBM_PLEX_SANS"
    case newsreader = "NEWSREADER"
    case plusJakartaSans = "PLUS_JAKARTA_SANS"
    case roboto = "ROBOTO"
    case nunito = "NUNITO"
    case robotoCondensed = "ROBOTO_CONDENSED"
    case publicSans = "PUBLIC_SANS"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ibmPlexSans: return "IBM Plex Sans"
        case .newsreader: return "Newsreader"
        case .plusJakartaSans: return "Plus Jakarta Sans"
        case .roboto: return "Roboto"
        case .nunito: return "Nunito"
        case .robotoCondensed: return "Roboto Condensed"
        case .publicSans: return "Public Sans"
        }
    }

    var subtitle: String {
        switch self {
        case .ibmPlexSans: return "Bawaan · Tegas & Rapi"
        case .newsreader: return "Roman · Serif"
        case .plusJakartaSans: return "Geometris · Bersih"
        case .roboto: return "Standar Android · Netral"
        case .nunito: return "Membulat · Halus"
        case .robotoCondensed: return "Ramping · Padat"
        case .publicSans: return "Resmi · Instansi Pemerintah"
        }
    }

    var ttfFileName: String {
        switch self {
        case .ibmPlexSans: return "IBMPlexSans"
        case .newsreader: return "Newsreader"
        case .plusJakartaSans: return "PlusJakartaSans"
        case .roboto: return "Roboto"
        case .nunito: return "Nunito"
        case .robotoCondensed: return "RobotoCondensed"
        case .publicSans: return "PublicSans"
        }
    }

    var postScriptName: String {
        switch self {
        case .ibmPlexSans: return "IBMPlexSans-Regular"
        case .newsreader: return "Newsreader16pt-Regular"
        case .plusJakartaSans: return "PlusJakartaSans-Regular"
        case .roboto: return "Roboto-Regular"
        case .nunito: return "Nunito-ExtraLight"
        case .robotoCondensed: return "RobotoCondensed-Regular"
        case .publicSans: return "PublicSans-Thin"
        }
    }

    var minWeight: Int {
        switch self {
        case .ibmPlexSans, .roboto, .robotoCondensed, .publicSans: return 100
        case .newsreader, .plusJakartaSans, .nunito: return 200
        }
    }

    var maxWeight: Int {
        switch self {
        case .ibmPlexSans: return 700
        case .newsreader, .plusJakartaSans: return 800
        case .roboto, .robotoCondensed, .publicSans: return 900
        case .nunito: return 1000
        }
    }

    var defaultOpticalSizeSp: CGFloat? {
        switch self {
        case .newsreader: return 14.0
        default: return nil
        }
    }

    static var defaultType: SiapFontType { .ibmPlexSans }
}

// MARK: - 2. SiapFontSettings (1:1 Port of Android v2.1.1 FontSettings.java)

struct SiapFontSettings: Equatable, Codable {
    static let minWeightOffset = -120
    static let maxWeightOffset = 120
    static let weightOffsetStep = 30

    static let minSizeScale: Double = 0.85
    static let maxSizeScale: Double = 1.30
    static let sizeScaleStep: Double = 0.05

    static let defaultSettings = SiapFontSettings(
        fontType: .defaultType,
        weightOffset: 0,
        sizeScale: 1.0
    )

    var fontType: SiapFontType
    var weightOffset: Int
    var sizeScale: Double

    init(fontType: SiapFontType = .defaultType, weightOffset: Int = 0, sizeScale: Double = 1.0) {
        self.fontType = fontType
        self.weightOffset = Self.snapWeightOffset(weightOffset)
        self.sizeScale = Self.snapSizeScale(sizeScale)
    }

    static func snapWeightOffset(_ raw: Int) -> Int {
        let clamped = max(minWeightOffset, min(maxWeightOffset, raw))
        let snapped = Int((Double(clamped) / Double(weightOffsetStep)).rounded()) * weightOffsetStep
        return max(minWeightOffset, min(maxWeightOffset, snapped))
    }

    static func snapSizeScale(_ raw: Double) -> Double {
        guard raw.isFinite else { return 1.0 }
        let clamped = max(minSizeScale, min(maxSizeScale, raw))
        let steps = Int((clamped / sizeScaleStep).rounded())
        let snapped = Double(steps * 5) / 100.0
        return max(minSizeScale, min(maxSizeScale, snapped))
    }

    static func weightOffsetLabel(_ raw: Int) -> String {
        let v = snapWeightOffset(raw)
        if v <= -90 { return "Sangat Tipis (\(v))" }
        if v <= -60 { return "Tipis (\(v))" }
        if v < 0 { return "Agak Tipis (\(v))" }
        if v == 0 { return "Standar (0)" }
        if v <= 30 { return "Agak Tebal (+\(v))" }
        if v <= 60 { return "Tebal (+\(v))" }
        return "Sangat Tebal (+\(v))"
    }

    static func sizeScaleLabel(_ raw: Double) -> String {
        let pct = Int((snapSizeScale(raw) * 100.0).rounded())
        if pct <= 85 { return "Sangat Kecil (\(pct)%)" }
        if pct <= 95 { return "Kecil (\(pct)%)" }
        if pct == 100 { return "Standar (100%)" }
        if pct <= 110 { return "Sedang Besar (\(pct)%)" }
        if pct <= 120 { return "Besar (\(pct)%)" }
        return "Sangat Besar (\(pct)%)"
    }

    var isDefault: Bool {
        self == Self.defaultSettings
    }

    var summaryLabel: String {
        let pct = Int((sizeScale * 100).rounded())
        let wStr = weightOffset == 0 ? "0" : (weightOffset > 0 ? "+\(weightOffset)" : "\(weightOffset)")
        return "\(fontType.displayName) · Tebal \(wStr) · \(pct)%"
    }

    var mappedDynamicTypeSize: DynamicTypeSize {
        let pct = Int((sizeScale * 100).rounded())
        switch pct {
        case ...85: return .xSmall
        case 86...94: return .small
        case 95...104: return .medium
        case 105...112: return .large
        case 113...120: return .xLarge
        case 121...127: return .xxLarge
        default: return .xxxLarge
        }
    }

    /// Build a genuine variable UIFont with CoreText 'wght' (and optional 'opsz') variation axes.
    func uiFont(baseSize: CGFloat, baseWeight: Int = 400) -> UIFont {
        SiapFontRegistry.registerAllBundledFontsIfNeeded()
        let scaledSize = max(9.0, baseSize * CGFloat(sizeScale))
        let targetWeight = max(fontType.minWeight, min(fontType.maxWeight, baseWeight + weightOffset))

        var variations: [NSNumber: Any] = [
            NSNumber(value: 0x77676874): NSNumber(value: Double(targetWeight)) // 'wght'
        ]
        if let opsz = fontType.defaultOpticalSizeSp {
            variations[NSNumber(value: 0x6F70737A)] = NSNumber(value: Double(max(opsz, scaledSize))) // 'opsz'
        }

        let baseDescriptor = UIFontDescriptor(name: fontType.postScriptName, size: scaledSize)
        let variedDescriptor = baseDescriptor.addingAttributes([
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): variations
        ])
        let candidate = UIFont(descriptor: variedDescriptor, size: scaledSize)
        if candidate.fontName != ".SFUI-Regular" || UIFont(name: fontType.postScriptName, size: scaledSize) != nil {
            return candidate
        }
        return UIFont.systemFont(ofSize: scaledSize, weight: Self.uiKitWeight(for: targetWeight))
    }

    func swiftUIFont(baseSize: CGFloat, baseWeight: Int = 400) -> Font {
        Font(uiFont(baseSize: baseSize, baseWeight: baseWeight))
    }

    private static func uiKitWeight(for w: Int) -> UIFont.Weight {
        switch w {
        case ...250: return .light
        case 251...449: return .regular
        case 450...549: return .medium
        case 550...649: return .semibold
        case 650...749: return .bold
        default: return .heavy
        }
    }
}

// MARK: - 3. Bundled Font Registration & Persistent Store

enum SiapFontRegistry {
    private static var registered = false

    static func registerAllBundledFontsIfNeeded() {
        guard !registered else { return }
        registered = true
        for fontType in SiapFontType.allCases {
            let url = Bundle.main.url(forResource: fontType.ttfFileName, withExtension: "ttf")
                ?? Bundle.main.url(forResource: fontType.ttfFileName, withExtension: "ttf", subdirectory: "Fonts")
            if let url {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }
}

final class SiapFontStore: ObservableObject {
    static let shared = SiapFontStore()

    @Published var settings: SiapFontSettings {
        didSet { persist() }
    }

    private let typeKey = "siapneo_v21_font_type"
    private let weightKey = "siapneo_v21_font_weight_offset"
    private let scaleKey = "siapneo_v21_font_size_scale"

    private init() {
        SiapFontRegistry.registerAllBundledFontsIfNeeded()
        let ud = UserDefaults.standard
        let typeRaw = ud.string(forKey: typeKey) ?? SiapFontType.defaultType.rawValue
        let fontType = SiapFontType(rawValue: typeRaw) ?? .defaultType
        let weight = ud.object(forKey: weightKey) != nil ? ud.integer(forKey: weightKey) : 0
        let scale = ud.object(forKey: scaleKey) != nil ? ud.double(forKey: scaleKey) : 1.0
        self.settings = SiapFontSettings(fontType: fontType, weightOffset: weight, sizeScale: scale)
    }

    private func persist() {
        let ud = UserDefaults.standard
        ud.set(settings.fontType.rawValue, forKey: typeKey)
        ud.set(settings.weightOffset, forKey: weightKey)
        ud.set(settings.sizeScale, forKey: scaleKey)
    }

    func save(_ newSettings: SiapFontSettings) {
        settings = SiapFontSettings(
            fontType: newSettings.fontType,
            weightOffset: newSettings.weightOffset,
            sizeScale: newSettings.sizeScale
        )
    }

    func reset() {
        settings = .defaultSettings
    }
}

extension View {
    func applySiapFontSettings(_ settings: SiapFontSettings) -> some View {
        self
            .environment(\.font, settings.swiftUIFont(baseSize: 13.5, baseWeight: 400))
            .dynamicTypeSize(settings.mappedDynamicTypeSize)
    }
}

// MARK: - 4. RealCardPreviewResolver (1:1 Port of Android v2.1.1 RealCardPreviewResolver.java)

struct RealCardPreviewSnapshot {
    let isSample: Bool
    let statusLabel: String
    let containerType: String
    let noPib: String
    let tglPib: String
    let kodeTps: String
    let importir: String
    let namaPfpd: String
    let namaPj: String
    let waktuIp: String
}

enum RealCardPreviewResolver {
    static func resolve(pibs: [PibDocument], assignedIps: [AssignedIpItem]) -> RealCardPreviewSnapshot {
        if let first = pibs.first {
            let status = first.status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "PROSES"
                : first.status.uppercased()
            let contType = first.cleanedContainerType.isEmpty ? (first.isLclDefault ? "LCL" : "FCL") : first.cleanedContainerType
            return RealCardPreviewSnapshot(
                isSample: false,
                statusLabel: status,
                containerType: contType,
                noPib: first.noPib,
                tglPib: first.tglPibFormatted,
                kodeTps: first.tpsCardText == "-" ? "GSRA" : first.tpsCardText,
                importir: first.importir.isEmpty || first.importir == "-" ? "PT IMPORTIR INDONESIA" : first.importir.uppercased(),
                namaPfpd: first.pfpdCardText,
                namaPj: first.cleanedNamaPj,
                waktuIp: SiapV2BerandaFilter.cleanServerField(first.ipCeisa, default: "08:30")
            )
        }
        if let ip = assignedIps.first {
            return RealCardPreviewSnapshot(
                isSample: false,
                statusLabel: ip.status.isEmpty ? "AKTIF" : ip.status.uppercased(),
                containerType: ip.jenisKontainer.isEmpty ? "FCL" : ip.jenisKontainer.uppercased(),
                noPib: ip.noPib,
                tglPib: PibDateFormat.displayPibDate(ip.tglPib),
                kodeTps: ip.tps.isEmpty || ip.tps == "-" ? "GSRA" : ip.tps,
                importir: ip.importir.isEmpty ? "PT IMPORTIR INDONESIA" : ip.importir.uppercased(),
                namaPfpd: ip.namaPfpd.isEmpty ? "Belum ada PFPD" : ip.namaPfpd,
                namaPj: ip.namaPj.isEmpty ? "-" : ip.namaPj,
                waktuIp: ip.waktuIp.isEmpty ? "08:30" : ip.waktuIp
            )
        }
        return RealCardPreviewSnapshot(
            isSample: true,
            statusLabel: "PROSES",
            containerType: "FCL",
            noPib: "045120",
            tglPib: "05-12-2026",
            kodeTps: "GSRA",
            importir: "PT SINAR LOGISTIK NUSANTARA",
            namaPfpd: "ANDI PRATAMA",
            namaPj: "BUDI SANTOSO",
            waktuIp: "08:30"
        )
    }
}

// MARK: - 5. FontSettingsScreenView (Exact Port of Android v2.1.1 FontSettingsScreenKt)

struct FontSettingsScreenView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var fontStore = SiapFontStore.shared
    let colors: SiapColors

    @State private var draft: SiapFontSettings = SiapFontStore.shared.settings

    private var previewSnap: RealCardPreviewSnapshot {
        RealCardPreviewResolver.resolve(pibs: app.pibs, assignedIps: app.assignedIps)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Bar
            V2TonalTopBar(
                title: "Pengaturan Font",
                subtitle: "7 font offline · ketebalan · ukuran",
                colors: colors,
                onBack: { dismiss() },
                backIcon: "xmark"
            ) {
                if !draft.isDefault {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            draft = .defaultSettings
                        }
                    } label: {
                        Text("Reset")
                            .font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(colors.accentContainer)
                            .foregroundStyle(colors.onAccentContainer)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // FROZEN Real PIB Card Preview pinned above scrollable controls
            frozenPreviewSection
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(colors.surface)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(colors.cardOuterBorder.opacity(0.6)).frame(height: 1)
                }

            // Scrollable Controls
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    weightOffsetSection
                    sizeScaleSection
                    fontFamilySection
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }

            // Bottom Save/Cancel Dock
            HStack(spacing: 10) {
                SiapOutlinedButton("Batal", color: colors.ink, bg: colors.surfaceContainer) {
                    dismiss()
                }
                SiapFilledButton("Simpan", icon: "checkmark", bg: colors.primary, fg: colors.onPrimary) {
                    fontStore.save(draft)
                    app.showToast("Pengaturan font disimpan")
                    dismiss()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(colors.surface)
            .overlay(alignment: .top) {
                Rectangle().fill(colors.border).frame(height: 1)
            }
        }
        .background(colors.canvas.ignoresSafeArea())
        .onAppear {
            draft = fontStore.settings
        }
    }

    // MARK: Frozen Real PIB Card Preview

    private var frozenPreviewSection: some View {
        let snap = previewSnap
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "eye.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(colors.secondary)
                Text(snap.isSample ? "Pratinjau kartu data PIB (Contoh Data)" : "Pratinjau kartu data PIB riil")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(colors.inkMuted)
                Spacer()
                Text(draft.fontType.displayName)
                    .font(.system(size: 10.5, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(colors.accentContainer)
                    .foregroundStyle(colors.onAccentContainer)
                    .clipShape(Capsule())
            }

            // Realistic PIB Card rendered LIVE with draft font, weight offset, and size scale!
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text("\(snap.statusLabel) · \(snap.containerType)")
                        .font(draft.swiftUIFont(baseSize: 10.5, baseWeight: 700))
                        .foregroundStyle(colors.statusProsesFg)
                        .lineLimit(1)
                    Spacer()
                    Text("IP \(snap.waktuIp)")
                        .font(draft.swiftUIFont(baseSize: 10, baseWeight: 600))
                        .foregroundStyle(colors.statusProsesFg.opacity(0.85))
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(colors.statusProsesBg)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(snap.noPib)
                            .font(draft.swiftUIFont(baseSize: 17, baseWeight: 700))
                            .foregroundStyle(colors.ink)
                        Text(snap.tglPib)
                            .font(draft.swiftUIFont(baseSize: 11, baseWeight: 500))
                            .foregroundStyle(colors.inkMuted)
                        Spacer()
                        HStack(spacing: 3) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(snap.kodeTps)
                                .font(draft.swiftUIFont(baseSize: 11, baseWeight: 700))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(colors.accentContainer)
                        .foregroundStyle(colors.onAccentContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }

                    Text(snap.importir)
                        .font(draft.swiftUIFont(baseSize: 12.5, baseWeight: 600))
                        .foregroundStyle(colors.ink)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        Text("PFPD: \(snap.namaPfpd)")
                            .font(draft.swiftUIFont(baseSize: 11, baseWeight: 400))
                            .foregroundStyle(colors.inkMuted)
                            .lineLimit(1)
                        Spacer()
                        Text("PJ: \(snap.namaPj)")
                            .font(draft.swiftUIFont(baseSize: 11, baseWeight: 400))
                            .foregroundStyle(colors.inkMuted)
                            .lineLimit(1)
                    }
                }
                .padding(10)
            }
            .background(colors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(colors.cardOuterBorder, lineWidth: 1.1)
            )
            .shadow(color: colors.cardShadowColor.opacity(colors.isDark ? 0.25 : 0.1), radius: 5, y: 2)
        }
    }

    // MARK: Weight Offset (-120..+120, step 30)

    private var weightOffsetSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ketebalan Font")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(colors.ink)
                    Text("Rentang -120 s.d. +120 (langkah 30)")
                        .font(.system(size: 11))
                        .foregroundStyle(colors.inkMuted)
                }
                Spacer()
                Text(SiapFontSettings.weightOffsetLabel(draft.weightOffset))
                    .font(.system(size: 11.5, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(colors.accentContainer)
                    .foregroundStyle(colors.onAccentContainer)
                    .clipShape(Capsule())
            }

            HStack(spacing: 10) {
                FontStepButton(icon: "minus", disabled: draft.weightOffset <= SiapFontSettings.minWeightOffset, colors: colors) {
                    draft.weightOffset = SiapFontSettings.snapWeightOffset(draft.weightOffset - SiapFontSettings.weightOffsetStep)
                }
                Slider(
                    value: Binding(
                        get: { Double(draft.weightOffset) },
                        set: { draft.weightOffset = SiapFontSettings.snapWeightOffset(Int($0.rounded())) }
                    ),
                    in: Double(SiapFontSettings.minWeightOffset)...Double(SiapFontSettings.maxWeightOffset),
                    step: Double(SiapFontSettings.weightOffsetStep)
                )
                .tint(colors.secondary)
                FontStepButton(icon: "plus", disabled: draft.weightOffset >= SiapFontSettings.maxWeightOffset, colors: colors) {
                    draft.weightOffset = SiapFontSettings.snapWeightOffset(draft.weightOffset + SiapFontSettings.weightOffsetStep)
                }
            }
        }
        .padding(13)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.75), lineWidth: 1))
    }

    // MARK: Size Scale (85%..130%, step 5%)

    private var sizeScaleSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ukuran Font")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(colors.ink)
                    Text("Rentang 85% s.d. 130% (langkah 5%)")
                        .font(.system(size: 11))
                        .foregroundStyle(colors.inkMuted)
                }
                Spacer()
                Text(SiapFontSettings.sizeScaleLabel(draft.sizeScale))
                    .font(.system(size: 11.5, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(colors.accentContainer)
                    .foregroundStyle(colors.onAccentContainer)
                    .clipShape(Capsule())
            }

            HStack(spacing: 10) {
                FontStepButton(icon: "minus", disabled: draft.sizeScale <= SiapFontSettings.minSizeScale + 0.001, colors: colors) {
                    draft.sizeScale = SiapFontSettings.snapSizeScale(draft.sizeScale - SiapFontSettings.sizeScaleStep)
                }
                Slider(
                    value: Binding(
                        get: { draft.sizeScale },
                        set: { draft.sizeScale = SiapFontSettings.snapSizeScale($0) }
                    ),
                    in: SiapFontSettings.minSizeScale...SiapFontSettings.maxSizeScale,
                    step: SiapFontSettings.sizeScaleStep
                )
                .tint(colors.secondary)
                FontStepButton(icon: "plus", disabled: draft.sizeScale >= SiapFontSettings.maxSizeScale - 0.001, colors: colors) {
                    draft.sizeScale = SiapFontSettings.snapSizeScale(draft.sizeScale + SiapFontSettings.sizeScaleStep)
                }
            }
        }
        .padding(13)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.75), lineWidth: 1))
    }

    // MARK: 7 Offline Font Families

    private var fontFamilySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PILIH JENIS FONT OFFLINE (7 FONT)")
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.6)
                .foregroundStyle(colors.inkMuted)
                .padding(.horizontal, 2)

            VStack(spacing: 8) {
                ForEach(SiapFontType.allCases) { fontType in
                    let selected = draft.fontType == fontType
                    let itemPreviewSettings = SiapFontSettings(
                        fontType: fontType,
                        weightOffset: draft.weightOffset,
                        sizeScale: 1.0
                    )
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            draft.fontType = fontType
                        }
                    } label: {
                        HStack(spacing: 11) {
                            ZStack {
                                Circle()
                                    .stroke(selected ? colors.secondary : colors.outline, lineWidth: 2)
                                    .frame(width: 20, height: 20)
                                if selected {
                                    Circle()
                                        .fill(colors.secondary)
                                        .frame(width: 11, height: 11)
                                }
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(fontType.displayName)
                                        .font(itemPreviewSettings.swiftUIFont(baseSize: 15, baseWeight: 700))
                                        .foregroundStyle(colors.ink)
                                    if fontType == .defaultType {
                                        Text("BAWAAN")
                                            .font(.system(size: 9, weight: .heavy))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(colors.accentContainer)
                                            .foregroundStyle(colors.onAccentContainer)
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(fontType.subtitle)
                                    .font(itemPreviewSettings.swiftUIFont(baseSize: 11.5, baseWeight: 400))
                                    .foregroundStyle(colors.inkMuted)
                                Text("AaBbCc 0123456789 · PIB Tanjung Priok")
                                    .font(itemPreviewSettings.swiftUIFont(baseSize: 11.5, baseWeight: 500))
                                    .foregroundStyle(colors.secondary)
                                    .padding(.top, 1)
                            }
                            Spacer(minLength: 4)
                        }
                        .padding(12)
                        .background(selected ? colors.accentContainer.opacity(colors.isDark ? 0.35 : 0.55) : colors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(selected ? colors.secondary : colors.cardOuterBorder.opacity(0.75), lineWidth: selected ? 1.6 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct FontStepButton: View {
    let icon: String
    let disabled: Bool
    let colors: SiapColors
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(disabled ? colors.inkMuted.opacity(0.4) : colors.ink)
                .frame(width: 34, height: 34)
                .background(colors.surfaceContainer)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(colors.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
