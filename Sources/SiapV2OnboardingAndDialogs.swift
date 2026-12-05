import SwiftUI
import UIKit
import AVFoundation
import CoreLocation
import Photos
import UserNotifications

// MARK: - 1. SplashGateView (Exact Port of Android v2.0.0 SplashGateScreenKt)

struct SplashGateView: View {
    let colors: SiapColors
    @State private var opacity: Double = 0

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [colors.headerBrandStart, colors.headerBrandEnd],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 16) {
                Spacer()

                Image("SiapLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 128, height: 128)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(colors.headerOnBrandAccent.opacity(0.8), lineWidth: 1.5)
                    )
                    .shadow(color: Color.black.opacity(0.35), radius: 18, y: 8)

                VStack(spacing: 6) {
                    Text("SIAP NEO")
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .foregroundStyle(colors.headerOnBrand)
                        .tracking(1.2)

                    Text("Sistem Informasi\nPemeriksa Fisik Barang")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(colors.headerOnBrandMuted)
                        .multilineTextAlignment(.center)
                }

                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(colors.headerOnBrandAccent)
                    .frame(width: 210)
                    .padding(.top, 12)

                Spacer()

                let verStr = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.1.1"
                Text("KPU Bea dan Cukai Tipe A Tanjung Priok  •  v\(verStr)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(colors.headerOnBrandMuted.opacity(0.9))
                    .padding(.bottom, 26)
            }
            .padding(.horizontal, 28)
            .opacity(opacity)
            .onAppear {
                withAnimation(.easeOut(duration: 0.65)) {
                    opacity = 1
                }
            }
        }
    }
}

// MARK: - 2. MigrationStoryView (Exact 8-Slide Port of Android v2.0.0 MigrationStoryDialogKt)

struct MigrationStorySlideData: Identifiable {
    let id: Int
    let title: String
    let badge: String
    let visualIcon: String
    let pillA: String
    let pillB: String?
    let bullets: [(icon: String, text: String)]
    let callout: String?
}

struct MigrationStoryView: View {
    let colors: SiapColors
    let onDismiss: () -> Void

    @State private var currentPage: Int = 0
    @State private var dualToggle: Bool = false
    @State private var pdfDemoStep: Int = 0

    private let pdfTimer = Timer.publish(every: 1.8, on: .main, in: .common).autoconnect()

    private let slides: [MigrationStorySlideData] = [
        MigrationStorySlideData(
            id: 0,
            title: "Berdampingan dengan v1.19.x",
            badge: "BARU",
            visualIcon: "sparkles.rectangle.stack.fill",
            pillA: "✓ Aman berdampingan · v1.19.x bebas dihapus",
            pillB: nil,
            bullets: [
                ("iphone", "Terpasang terpisah dari SIAP NEO v1.19.x & SIAPFB."),
                ("trash", "Versi lama bebas dihapus kapan saja."),
                ("lock.shield", "Login ulang pakai akun SIAP — data server aman.")
            ],
            callout: nil
        ),
        MigrationStorySlideData(
            id: 1,
            title: "Beranda Baru & Pintasan Cepat",
            badge: "BERANDA",
            visualIcon: "square.grid.2x2.fill",
            pillA: "Grid · Terang",
            pillB: "Mode Luas & Tekan Lama · Gelap",
            bullets: [
                ("rectangle.grid.2x2", "Layout kartu baru + pilihan mode tampilan daftar ringkas."),
                ("hand.tap", "Tekan lama kartu untuk Batalkan Dokumen & Redist."),
                ("bolt.fill", "Tombol Redist & Hold langsung di bagian atas.")
            ],
            callout: nil
        ),
        MigrationStorySlideData(
            id: 2,
            title: "Rincian PIB di Header",
            badge: "RINCIAN",
            visualIcon: "rectangle.topthird.inset.filled",
            pillA: "Rincian di Header",
            pillB: nil,
            bullets: [
                ("pin.fill", "Rincian PIB pindah ke tombol di header atas."),
                ("shippingbox.fill", "Daftar kontainer di layar utama jauh lebih lega.")
            ],
            callout: nil
        ),
        MigrationStorySlideData(
            id: 3,
            title: "Slot Foto 2×3 & Galeri Terpisah",
            badge: "KAMERA & GALERI",
            visualIcon: "camera.viewfinder",
            pillA: "Slot Foto 2×3",
            pillB: "Galeri Terpisah",
            bullets: [
                ("camera.fill", "Slot Foto 2×3 khusus foto wajib kontainer + keterangan."),
                ("photo.on.rectangle.angled", "Halaman Galeri terpisah dengan grid penuh 3–5 kolom."),
                ("checkmark.seal.fill", "Progres foto terlihat jelas sebelum unggah.")
            ],
            callout: nil
        ),
        MigrationStorySlideData(
            id: 4,
            title: "Daftar IP Baru & Aksi Cepat",
            badge: "DAFTAR IP",
            visualIcon: "list.bullet.rectangle.fill",
            pillA: "Daftar IP & ⋮",
            pillB: "Geser Kartu",
            bullets: [
                ("sparkles", "Tampilan kartu baru lebih bersih dan padat (Luas / Sempit)."),
                ("hand.draw", "Geser kartu ke kanan atau ketuk titik tiga (⋮) untuk aksi cepat."),
                ("wrench.and.screwdriver.fill", "Langsung ke Kendala/Temuan & Aju Barcon.")
            ],
            callout: nil
        ),
        MigrationStorySlideData(
            id: 5,
            title: "Browse Dokumen & Rincian",
            badge: "BROWSE",
            visualIcon: "doc.text.magnifyingglass",
            pillA: "Daftar Browse",
            pillB: "Rincian Browse",
            bullets: [
                ("magnifyingglass", "Hasil pencarian lebih bersih dengan badge jalur & status."),
                ("doc.plaintext", "Ketuk baris untuk buka Rincian, riwayat & berkas."),
                ("doc.on.doc", "Pintasan salin nomor PIB & nomor tiket.")
            ],
            callout: nil
        ),
        MigrationStorySlideData(
            id: 6,
            title: "Cari Cepat di Dalam PDF",
            badge: "PDF SEARCH",
            visualIcon: "text.magnifyingglass",
            pillA: "PACKING_LIST_045120.pdf",
            pillB: nil,
            bullets: [
                ("bolt.horizontal.fill", "Pencarian teks di dalam PDF jauh lebih cepat."),
                ("highlighter", "Temuan disorot highlight oranye + bingkai hijau."),
                ("chevron.up.chevron.down", "Lompat cepat antar temuan dengan tombol ▲▼.")
            ],
            callout: nil
        ),
        MigrationStorySlideData(
            id: 7,
            title: "Catatan Penting",
            badge: "SIAP V2.0",
            visualIcon: "checkmark.shield.fill",
            pillA: "SIAP NEO v2.0.0",
            pillB: nil,
            bullets: [
                ("paperplane.fill", "Mulai pakai SIAP NEO v2.0.0 untuk operasional harian."),
                ("checkmark.circle.fill", "Ketuk Mulai Sekarang untuk masuk Beranda.")
            ],
            callout: "Siap-siap, aplikasi SIAP login lebih ketat atau dihapus 😬"
        )
    ]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [colors.headerBrandStart, colors.headerBrandEnd],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Story Progress Bars
                HStack(spacing: 4) {
                    ForEach(0..<slides.count, id: \.self) { idx in
                        Capsule()
                            .fill(idx <= currentPage ? colors.headerOnBrandAccent : Color.white.opacity(0.24))
                            .frame(height: 3.5)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)

                // Header
                HStack(spacing: 10) {
                    Image("SiapLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("SIAP NEO v2.0")
                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                        Text("Pengenalan Pertama Kali")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(colors.headerOnBrandMuted)
                    }
                    Spacer()
                    Text("\(currentPage + 1) / \(slides.count)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(colors.headerOnBrandAccent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())

                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tutup Story")
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

                // Pager
                TabView(selection: $currentPage) {
                    ForEach(slides) { slide in
                        slideCard(slide)
                            .tag(slide.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .onChange(of: currentPage) { _ in
                    dualToggle = false
                }

                // Bottom Controls
                HStack(spacing: 10) {
                    if currentPage > 0 {
                        Button {
                            withAnimation { currentPage -= 1 }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 46, height: 46)
                                .background(Color.white.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Halaman sebelumnya")
                    }

                    Button {
                        if currentPage < slides.count - 1 {
                            withAnimation { currentPage += 1 }
                        } else {
                            onDismiss()
                        }
                    } label: {
                        Text(currentPage == slides.count - 1 ? "Mulai Sekarang  ✓" : "Lanjut  ›")
                            .font(.system(size: 15, weight: .heavy))
                            .foregroundStyle(Color(hex: 0x0B1622))
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(colors.headerOnBrandAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
        }
        .onReceive(pdfTimer) { _ in
            if currentPage == 6 {
                withAnimation(.easeInOut(duration: 0.25)) {
                    pdfDemoStep = (pdfDemoStep + 1) % 3
                }
            }
        }
    }

    @ViewBuilder
    private func slideCard(_ slide: MigrationStorySlideData) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Visual Mockup Stage
                VStack(spacing: 10) {
                    if slide.id == 6 {
                        pdfSearchDemoVisual
                    } else if slide.id == 0 {
                        HStack(spacing: 18) {
                            VStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.white.opacity(0.16))
                                    .frame(width: 58, height: 58)
                                    .overlay(Image(systemName: "shippingbox").font(.system(size: 24)).foregroundStyle(.white.opacity(0.75)))
                                Text("SIAP NEO")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.75))
                                Text("v1.19.x")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                            Image(systemName: "arrow.right")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(colors.headerOnBrandAccent)
                            VStack(spacing: 5) {
                                Image("SiapLogo")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                            .stroke(colors.headerOnBrandAccent, lineWidth: 1.5)
                                    )
                                Text("SIAP NEO v2")
                                    .font(.system(size: 11.5, weight: .heavy))
                                    .foregroundStyle(.white)
                                Text("BARU")
                                    .font(.system(size: 9.5, weight: .heavy))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(colors.headerOnBrandAccent)
                                    .foregroundStyle(Color(hex: 0x0B1622))
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.vertical, 12)
                    } else {
                        Image(systemName: slide.visualIcon)
                            .font(.system(size: 46))
                            .foregroundStyle(colors.headerOnBrandAccent)
                            .padding(.top, 10)
                    }

                    if let pillB = slide.pillB {
                        HStack(spacing: 6) {
                            pillToggleButton(slide.pillA, active: !dualToggle) { dualToggle = false }
                            pillToggleButton(pillB, active: dualToggle) { dualToggle = true }
                        }
                    } else {
                        Text(slide.pillA)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(colors.headerOnBrandAccent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(16)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )

                // Title
                HStack(spacing: 8) {
                    Text(slide.badge)
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(colors.headerOnBrandAccent)
                        .foregroundStyle(Color(hex: 0x0B1622))
                        .clipShape(Capsule())
                    Spacer()
                }

                Text(slide.title)
                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)

                if let callout = slide.callout {
                    Text(callout)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(colors.headerOnBrandAccent)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(hex: 0xF59E0B).opacity(0.16))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(colors.headerOnBrandAccent.opacity(0.45), lineWidth: 1)
                        )
                }

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(slide.bullets.enumerated()), id: \.offset) { _, b in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: b.icon)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(colors.headerOnBrandAccent)
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            Text(b.text)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(14)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func pillToggleButton(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(active ? Color(hex: 0x0B1622) : .white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? colors.headerOnBrandAccent : Color.white.opacity(0.14))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var pdfSearchDemoVisual: some View {
        let labels = ["Temuan 1 dari 3 (Hal 1)", "Temuan 2 dari 3 (Hal 1)", "Temuan 3 dari 3 (Hal 2)"]
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("PACKING_LIST_045120.pdf")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                Spacer()
                Text(labels[pdfDemoStep])
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color(hex: 0x6EE7B7))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("COMMERCIAL INVOICE & PACKING LIST")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(Color(hex: 0x0F1B24))
                Text("CONSIGNEE : PT NUSANTARA LOGISTIK")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color(hex: 0x3B4B59))
                HStack(spacing: 3) {
                    Text("PORT DESC : TANJUNG")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color(hex: 0x3B4B59))
                    Text("PRIOK")
                        .font(.system(size: 9.5, weight: .heavy))
                        .padding(.horizontal, 3)
                        .background(pdfDemoStep == 0 ? Color(hex: 0xF59E0B) : Color(hex: 0xFBBF24).opacity(0.45))
                        .foregroundStyle(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
                HStack(spacing: 3) {
                    Text("1. Kontainer TEMU 4821902 ·")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color(hex: 0x3B4B59))
                    Text("40' HC")
                        .font(.system(size: 9.5, weight: .heavy))
                        .padding(.horizontal, 3)
                        .background(pdfDemoStep == 1 ? Color(hex: 0xF59E0B) : Color(hex: 0xFBBF24).opacity(0.45))
                        .foregroundStyle(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
                HStack(spacing: 3) {
                    Text("TPS Tujuan : JICT ·")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color(hex: 0x3B4B59))
                    Text("Gudang Utama")
                        .font(.system(size: 9.5, weight: .heavy))
                        .padding(.horizontal, 3)
                        .background(pdfDemoStep == 2 ? Color(hex: 0xF59E0B) : Color(hex: 0xFBBF24).opacity(0.45))
                        .foregroundStyle(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(hex: 0x16A34A), lineWidth: 2.5)
            )
        }
    }
}

// MARK: - 3. V2CoachMarkOverlay (Spotlight Tooltip Guide — Exact Port of V2CoachMarkKt)

struct V2CoachMarkOverlay: View {
    @ObservedObject var store: CoachMarkStore
    let colors: SiapColors

    var body: some View {
        if let tour = store.activeTour {
            let steps = CoachMarkTours.steps(for: tour)
            if store.activeStepIndex < steps.count {
                let step = steps[store.activeStepIndex]
                let isLast = store.activeStepIndex == steps.count - 1
                ZStack {
                    colors.headerBrandStart.opacity(0.78)
                        .ignoresSafeArea()
                        .onTapGesture { store.nextStep() }

                    VStack(spacing: 0) {
                        Spacer()

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(step.title)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(colors.ink)
                                Spacer()
                                Text("\(store.activeStepIndex + 1)/\(steps.count)")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(colors.accentContainer)
                                    .foregroundStyle(colors.onAccentContainer)
                                    .clipShape(Capsule())
                            }

                            Text(step.description)
                                .font(.system(size: 13))
                                .foregroundStyle(colors.inkMuted)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 10) {
                                Button {
                                    store.finishCurrentTour()
                                } label: {
                                    Text("Lewati")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(colors.ink)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(colors.surfaceContainer)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    store.nextStep()
                                } label: {
                                    Text(isLast ? "Selesai" : "Lanjut")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(colors.onPrimary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(colors.primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, 4)
                        }
                        .padding(16)
                        .background(colors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: V2ComponentTokens.cardRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: V2ComponentTokens.cardRadius, style: .continuous)
                                .stroke(colors.secondary, lineWidth: 1.5)
                        )
                        .shadow(color: Color.black.opacity(0.35), radius: 16, y: 6)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 74)
                    }
                }
                .transition(.opacity)
            }
        }
    }
}

// MARK: - 4. AboutSiapNeoV2Sheet (Exact Port of Android AboutSiapNeoV2DialogKt)

struct AboutSiapNeoV2Sheet: View {
    @Environment(\.dismiss) private var dismiss
    let colors: SiapColors

    private let groups: [(title: String, detail: String)] = [
        ("PEMERIKSAAN", "Beranda PIB • Daftar IP • Instruksi Lorong • Foto Offline • TTD PJ"),
        ("DOKUMEN & BAP", "Buat & Cetak BAP • PDF PIB / INV-PL / B/L • Browse PIB"),
        ("PELAPORAN", "Aju Barcon • Kendala & Temuan • Redist • Hold"),
        ("PETA PELABUHAN & CUACA", "26 TPS & 5 Posko • Rute & Google Maps • Traffic • Radar Hujan +2 Jam • BMKG Maritim • 2.925 CCTV • AQI 3 Sumber"),
        ("PANTAUAN & TIPOGRAFI", "TPS Graha / NPCT / TPSL • 7 Font Offline • Printer Kantor • Template WA • Notifikasi")
    ]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [colors.headerBrandStart, colors.headerBrandEnd],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tutup Halaman Tentang")
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                ScrollView {
                    VStack(spacing: 14) {
                        Image("SiapLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 112, height: 112)
                            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 28, style: .continuous)
                                    .stroke(colors.headerOnBrandAccent, lineWidth: 1.5)
                            )
                            .shadow(color: Color.black.opacity(0.35), radius: 14, y: 6)

                        Text("SIAP NEO")
                            .font(.system(size: 24, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)

                        let verStr = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.1.1"
                        Text("Versi \(verStr)  •  iOS Native")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(colors.headerOnBrandAccent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Capsule())

                        Text("“Tajam menatap, teguh menjaga gerbang negeri.”")
                            .font(.system(size: 13.5, weight: .medium).italic())
                            .foregroundStyle(colors.headerOnBrandMuted)
                            .multilineTextAlignment(.center)
                            .padding(14)
                            .frame(maxWidth: .infinity)
                            .background(Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("FITUR APLIKASI")
                                    .font(.system(size: 11, weight: .heavy))
                                    .tracking(0.6)
                                    .foregroundStyle(colors.headerOnBrandAccent)
                                Spacer()
                                Text("5 Modul")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.14))
                                    .clipShape(Capsule())
                            }

                            ForEach(groups, id: \.title) { g in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(g.title)
                                        .font(.system(size: 11.5, weight: .heavy))
                                        .foregroundStyle(.white)
                                    Text(g.detail)
                                        .font(.system(size: 12))
                                        .foregroundStyle(colors.headerOnBrandMuted)
                                }
                                if g.title != groups.last?.title {
                                    Divider().background(Color.white.opacity(0.15))
                                }
                            }
                        }
                        .padding(16)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.white.opacity(0.16), lineWidth: 1)
                        )
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                }

                Button { dismiss() } label: {
                    Text("Tutup")
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(Color(hex: 0x0B1622))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
        }
    }
}

// MARK: - 5. WhatsNewV2Sheet (Exact 5-Scene Port of Android v2.1.1 WhatsNewDialogKt)

struct WhatsNewSceneCard: Identifiable {
    let id: String
    let badge: String
    let title: String
    let icon: String
    let accentHex: UInt32
    let highlights: [String]
    let bullets: [String]
    let actionLabel: String?
    let actionKind: String?
}

struct WhatsNewV2Sheet: View {
    @Environment(\.dismiss) private var dismiss
    let colors: SiapColors
    var onOpenPortMap: (() -> Void)? = nil
    var onOpenFontSettings: (() -> Void)? = nil

    private let scenes: [WhatsNewSceneCard] = [
        WhatsNewSceneCard(
            id: "MENU_PETA",
            badge: "MENU BARU",
            title: "Menu Baru Peta Pelabuhan",
            icon: "map.fill",
            accentHex: 0x0D6469,
            highlights: ["Header Beranda", "Tombol di Rincian", "Vektor / Satelit / Topo"],
            bullets: [
                "Tombol Peta baru tersedia langsung di header atas Beranda.",
                "Ketuk kode TPS di kartu PIB atau Rincian untuk fokus lokasi (termasuk pengalihan otomatis JICT/KOJA → Graha Segara).",
                "Mendukung 3 mode peta dasar: Peta Vektor Priok, Satelit Hybrid & Topografi."
            ],
            actionLabel: "Buka Peta Pelabuhan",
            actionKind: "map"
        ),
        WhatsNewSceneCard(
            id: "PETA_TPS_INFO",
            badge: "PETA PRIOK",
            title: "26 TPS, 5 Posko & Buka Google Maps",
            icon: "mappin.and.ellipse",
            accentHex: 0x153243,
            highlights: ["Pin TPS & Posko", "Kartu Info TPS", "Mobil / Motor"],
            bullets: [
                "Pin kapsul 26 TPS & pin lingkaran 5 Posko anti-tumpuk lengkap picker pin bertumpuk.",
                "Cari TPS cepat berdasarkan kode, gudang, klaster (UTAMA/TPSL/TPP) atau alias.",
                "Pilih asal Posko/GPS & moda Mobil/Motor, hitung rute live lalu buka ke Google Maps atau Apple Maps."
            ],
            actionLabel: nil,
            actionKind: nil
        ),
        WhatsNewSceneCard(
            id: "PETA_TRAFFIC_CUACA",
            badge: "CUACA & MACET",
            title: "Traffic Live, Radar Hujan & Cuaca Maritim",
            icon: "cloud.sun.rain.fill",
            accentHex: 0x0284C7,
            highlights: ["Traffic Live", "Radar +2 Jam", "BMKG & Rob"],
            bullets: [
                "Garis kemacetan live jalur pelabuhan, tol & jalan arteri.",
                "Timeline radar hujan +2 jam dengan animasi Play/Pause, arah angin, radar suhu & tutupan awan.",
                "Prakiraan Priok / Lokasi Saya lengkap cuaca maritim gelombang & peringatan dini BMKG."
            ],
            actionLabel: nil,
            actionKind: nil
        ),
        WhatsNewSceneCard(
            id: "PETA_CCTV_AQI",
            badge: "CCTV & AQI",
            title: "2.925 CCTV Publik & Kualitas Udara",
            icon: "video.fill",
            accentHex: 0x15803D,
            highlights: ["Drawer CCTV", "Favorit & Cek Aktif", "AQI 3 Sumber"],
            bullets: [
                "2.925 CCTV (Arteri HLS, Jalan Tol, Pintu Air SDA, Portal Web) dengan filter multi-checkbox, wilayah, favorit & cek aktif.",
                "Ketuk item kamera untuk buka siaran live langsung — hemat kuota & baterai.",
                "Pantau AQI/ISPU 3 sumber (AQICN, Open-Meteo, WALHI DKI / Permen LHK 14/2020) di 18 titik Jabodetabek."
            ],
            actionLabel: nil,
            actionKind: nil
        ),
        WhatsNewSceneCard(
            id: "PENGATURAN_FONT",
            badge: "TAMPILAN",
            title: "Pengaturan 7 Font Offline, Ketebalan & Ukuran",
            icon: "textformat.size",
            accentHex: 0xB45309,
            highlights: ["7 Font Offline", "Tebal -120..+120", "Ukuran 85–130%"],
            bullets: [
                "Buka lewat Pengaturan → Tampilan → Pengaturan Font.",
                "7 font offline (IBM Plex Sans, Newsreader, Plus Jakarta Sans, Roboto, Nunito, Roboto Condensed, Public Sans).",
                "Pratinjau kartu PIB riil tetap tampil di atas (freeze) saat menyetel ketebalan & ukuran."
            ],
            actionLabel: "Buka Pengaturan Font",
            actionKind: "font"
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "✨ Pembaruan Versi Ini",
                subtitle: "v2.1.1 • Peta Pelabuhan & Tipografi v2.1",
                colors: colors,
                onBack: { dismiss() },
                backIcon: "xmark"
            )

            ScrollView {
                VStack(spacing: 13) {
                    ForEach(scenes) { card in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 8) {
                                Image(systemName: card.icon)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .background(Color(hex: card.accentHex))
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(card.badge)
                                        .font(.system(size: 9.5, weight: .heavy))
                                        .tracking(0.6)
                                        .foregroundStyle(Color(hex: card.accentHex))
                                    Text(card.title)
                                        .font(.system(size: 14.5, weight: .heavy))
                                        .foregroundStyle(colors.ink)
                                }
                                Spacer(minLength: 0)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(card.highlights, id: \.self) { chip in
                                        Text(chip)
                                            .font(.system(size: 10.5, weight: .bold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3.5)
                                            .background(colors.accentContainer)
                                            .foregroundStyle(colors.onAccentContainer)
                                            .clipShape(Capsule())
                                    }
                                }
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(card.bullets, id: \.self) { b in
                                    HStack(alignment: .top, spacing: 7) {
                                        Circle()
                                            .fill(Color(hex: card.accentHex))
                                            .frame(width: 5, height: 5)
                                            .padding(.top, 6)
                                        Text(b)
                                            .font(.system(size: 12))
                                            .foregroundStyle(colors.inkMuted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }

                            if let actLabel = card.actionLabel, let kind = card.actionKind {
                                if kind == "map", let cb = onOpenPortMap {
                                    Button(action: cb) {
                                        HStack(spacing: 5) {
                                            Image(systemName: "map.fill").font(.system(size: 11.5, weight: .bold))
                                            Text(actLabel).font(.system(size: 12, weight: .bold))
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(colors.secondary)
                                        .foregroundStyle(colors.onSecondary)
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                } else if kind == "font", let cb = onOpenFontSettings {
                                    Button(action: cb) {
                                        HStack(spacing: 5) {
                                            Image(systemName: "textformat.size").font(.system(size: 11.5, weight: .bold))
                                            Text(actLabel).font(.system(size: 12, weight: .bold))
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(colors.primary)
                                        .foregroundStyle(colors.onPrimary)
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(colors.cardOuterBorder, lineWidth: 1))
                        .shadow(color: colors.cardShadowColor.opacity(colors.isDark ? 0.2 : 0.08), radius: 5, y: 2)
                    }
                }
                .padding(14)
            }

            SiapFilledButton("Mengerti", bg: colors.primary, fg: colors.onPrimary) { dismiss() }
                .padding(14)
                .background(colors.surface)
                .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
        }
        .background(colors.canvas.ignoresSafeArea())
    }
}

// MARK: - 6. WaTemplateEditorSheet (Full v2 Rewrite: Custom {Nama}, 7 Format Buttons, 8 Tokens, Live Bubble Preview)

struct WaTemplateEditorSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = WaTemplatesStore.shared
    let colors: SiapColors

    @State private var role: WaTemplateRole = .pic
    @State private var picDraft: String = ""
    @State private var pfpdDraft: String = ""
    @State private var senderNameDraft: String = ""

    private var activeTextBinding: Binding<String> {
        Binding(
            get: { role == .pic ? picDraft : pfpdDraft },
            set: { if role == .pic { picDraft = $0 } else { pfpdDraft = $0 } }
        )
    }

    private var renderedPreview: String {
        store.render(
            role: role,
            customTemplate: role == .pic ? picDraft : pfpdDraft,
            pib: "123456",
            tglPib: "2026-11-28",
            importir: "PT Contoh Jaya",
            tps: "Graha",
            waktuIp: "08.30",
            namaPj: "Budi",
            senderNameOverride: senderNameDraft
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Template Pesan WhatsApp",
                subtitle: "Format otomatis & pratinjau langsung",
                colors: colors,
                onBack: { dismiss() },
                backIcon: "xmark"
            )

            Picker("Peran", selection: $role) {
                ForEach(WaTemplateRole.allCases) { r in
                    Text(r.tabLabel).tag(r)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Custom {Nama} Card
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("{Nama} untuk ditampilkan di pesan WhatsApp")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(colors.ink)
                            Spacer()
                            Button("Pakai Nama Akun") {
                                senderNameDraft = app.session?.namaPemeriksa ?? store.sessionSenderName
                            }
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(colors.secondary)
                        }
                        TextField("Masukkan nama yang tampil pada {Nama}", text: $senderNameDraft)
                            .font(.system(size: 13.5))
                            .padding(10)
                            .background(colors.surfaceContainer)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(12)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))

                    // Editor + 7-Button Rich Formatting Bar
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(role == .pic ? "Isi Pesan ke Pengguna Jasa" : "Isi Pesan ke PFPD")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(colors.ink)
                            Spacer()
                            Button {
                                if role == .pic {
                                    picDraft = WaTemplateRole.pic.defaultTemplate
                                } else {
                                    pfpdDraft = WaTemplateRole.pfpd.defaultTemplate
                                }
                            } label: {
                                Text("Bawaan")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(colors.accentContainer)
                                    .foregroundStyle(colors.onAccentContainer)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        // 7-Button WhatsApp Format Toolbar
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                formatBtn("bold", label: "B") { appendWrap("*", "*") }
                                formatBtn("italic", label: "I") { appendWrap("_", "_") }
                                formatBtn("strikethrough", label: "S") { appendWrap("~", "~") }
                                formatBtn("chevron.left.forwardslash.chevron.right", label: "Code") { appendWrap("```", "```") }
                                formatBtn("list.bullet", label: "Poin") { appendLinePrefix("- ") }
                                formatBtn("list.number", label: "1.") { appendLinePrefix("1. ") }
                                formatBtn("text.quote", label: "Kutip") { appendLinePrefix("> ") }
                            }
                        }

                        TextEditor(text: activeTextBinding)
                            .font(.system(size: 13.5))
                            .frame(minHeight: 110)
                            .padding(8)
                            .scrollContentBackground(.hidden)
                            .background(colors.surfaceContainer)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        // 8 Token Chips
                        Text("Sisipkan Token")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(colors.inkMuted)
                        TpsFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(WaTemplatesStore.placeholders, id: \.self) { token in
                                Button {
                                    let cur = activeTextBinding.wrappedValue
                                    let sep = (cur.isEmpty || cur.hasSuffix(" ") || cur.hasSuffix("\n")) ? "" : " "
                                    activeTextBinding.wrappedValue = cur + sep + token
                                } label: {
                                    Text(token)
                                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(colors.accentContainer)
                                        .foregroundStyle(colors.onAccentContainer)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(12)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))

                    // Live WhatsApp Bubble Preview
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Pratinjau Tampilan di WhatsApp")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(colors.ink)

                        let preview = renderedPreview
                        let blocks = WaTemplatesStore.parsePreviewBlocks(preview)

                        HStack {
                            Spacer(minLength: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                if preview.isEmpty {
                                    Text("(Pesan kosong)")
                                        .font(.system(size: 13).italic())
                                        .foregroundStyle(colors.inkMuted)
                                } else {
                                    ForEach(blocks) { blk in
                                        previewBlockView(blk)
                                    }
                                }
                                HStack(spacing: 4) {
                                    Spacer()
                                    Text("08.30")
                                        .font(.system(size: 10))
                                        .foregroundStyle(colors.inkMuted)
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(colors.isDark ? colors.primary : colors.secondary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(colors.statusProsesBg)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(colors.statusProsesFg.opacity(0.25), lineWidth: 1)
                            )
                        }
                    }
                    .padding(12)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }

            HStack(spacing: 10) {
                SiapOutlinedButton("Batal", color: colors.ink, bg: colors.surfaceContainer) {
                    dismiss()
                }
                SiapFilledButton("Simpan", icon: "checkmark.circle.fill", bg: colors.primary, fg: colors.onPrimary) {
                    store.setSenderName(senderNameDraft)
                    store.setTemplate(picDraft, for: .pic)
                    store.setTemplate(pfpdDraft, for: .pfpd)
                    app.showToast("Template pesan WhatsApp disimpan")
                    dismiss()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(colors.surface)
            .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
        }
        .background(colors.canvas.ignoresSafeArea())
        .onAppear {
            picDraft = store.template(for: .pic)
            pfpdDraft = store.template(for: .pfpd)
            senderNameDraft = store.senderName(fallback: app.session?.namaPemeriksa ?? "")
        }
    }

    private func formatBtn(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11.5, weight: .bold))
                Text(label).font(.system(size: 11, weight: .bold))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(colors.surfaceContainer)
            .foregroundStyle(colors.ink)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(colors.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func appendWrap(_ open: String, _ close: String) {
        let cur = activeTextBinding.wrappedValue
        let sep = (cur.isEmpty || cur.hasSuffix(" ") || cur.hasSuffix("\n")) ? "" : " "
        activeTextBinding.wrappedValue = cur + sep + "\(open)teks\(close)"
    }

    private func appendLinePrefix(_ prefix: String) {
        let cur = activeTextBinding.wrappedValue
        let sep = (cur.isEmpty || cur.hasSuffix("\n")) ? "" : "\n"
        activeTextBinding.wrappedValue = cur + sep + "\(prefix)item"
    }

    @ViewBuilder
    private func previewBlockView(_ blk: WaPreviewBlock) -> some View {
        switch blk {
        case .paragraph(_, let text):
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(colors.ink)
        case .monospace(_, let text):
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(colors.ink)
                .padding(6)
                .background(colors.surfaceContainer)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        case .quote(_, let text):
            HStack(spacing: 6) {
                Rectangle().fill(colors.secondary).frame(width: 3)
                Text(text).font(.system(size: 12.5)).foregroundStyle(colors.inkMuted)
            }
        case .bullet(_, let text):
            HStack(alignment: .top, spacing: 6) {
                Text("•").font(.system(size: 13, weight: .bold)).foregroundStyle(colors.ink)
                Text(text).font(.system(size: 13)).foregroundStyle(colors.ink)
            }
        case .numbered(_, let num, let text):
            HStack(alignment: .top, spacing: 6) {
                Text(num).font(.system(size: 13, weight: .bold)).foregroundStyle(colors.ink)
                Text(text).font(.system(size: 13)).foregroundStyle(colors.ink)
            }
        }
    }
}

// MARK: - 7. SetupPhonePermissionsSheet (Consolidated v2 Notifikasi & Izin Perangkat <ready>/5)

struct SetupPhonePermissionsSheet: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var notifManager: SiapNotificationManager
    @Environment(\.dismiss) private var dismiss
    let colors: SiapColors

    @State private var camGranted = false
    @State private var locGranted = false
    @State private var notifGranted = false
    @State private var photosGranted = false
    @State private var bgRefreshGranted = false

    private var readyCount: Int {
        [camGranted, locGranted, notifGranted, photosGranted, bgRefreshGranted].filter { $0 }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Notifikasi & Izin Perangkat",
                subtitle: "Kesiapan iPhone untuk operasional lapangan",
                colors: colors,
                onBack: { dismiss() },
                backIcon: "xmark"
            ) {
                V2StatusChip(
                    text: "\(readyCount)/5",
                    tone: readyCount == 5 ? .proses : .pending,
                    colors: colors
                )
            }

            ScrollView {
                VStack(spacing: 12) {
                    // Merged Notification Master Toggle
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { notifManager.isNotificationEnabled },
                            set: { newVal in
                                Task {
                                    await notifManager.setNotificationEnabled(newVal)
                                    await refreshStatuses()
                                }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Notifikasi Dokumen Baru")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(colors.ink)
                                Text("Pemberitahuan otomatis saat ada IP / PIB baru masuk")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(colors.inkMuted)
                            }
                        }
                        .tint(colors.secondary)
                    }
                    .padding(14)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))

                    // 5 Compact Permission Rows
                    VStack(spacing: 0) {
                        permRow("Kamera", subtitle: "Foto pemeriksaan & scan kontainer", icon: "camera.fill", ok: camGranted, cta: "Izinkan") {
                            AVCaptureDevice.requestAccess(for: .video) { _ in
                                Task { @MainActor in await refreshStatuses() }
                            }
                        }
                        Divider().background(colors.border)
                        permRow("Lokasi", subtitle: "Geotag GPS foto pemeriksaan", icon: "location.fill", ok: locGranted, cta: "Izinkan") {
                            app.locationManager.request()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                                Task { await refreshStatuses() }
                            }
                        }
                        Divider().background(colors.border)
                        permRow("Izin Notifikasi", subtitle: "Pemberitahuan IP baru", icon: "bell.badge.fill", ok: notifGranted, cta: "Aktifkan") {
                            Task {
                                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                                await refreshStatuses()
                            }
                        }
                        Divider().background(colors.border)
                        permRow("Galeri Foto", subtitle: "Simpan & pilih foto pemeriksaan", icon: "photo.fill", ok: photosGranted, cta: "Izinkan") {
                            PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
                                Task { @MainActor in await refreshStatuses() }
                            }
                        }
                        Divider().background(colors.border)
                        permRow("Refresh Latar iOS", subtitle: "Cek dokumen baru di latar belakang", icon: "arrow.triangle.2.circlepath", ok: bgRefreshGranted, cta: "Atur") {
                            openSystemSettings()
                        }
                    }
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))
                }
                .padding(14)
            }

            HStack(spacing: 10) {
                SiapOutlinedButton("Setelan", icon: "gearshape", color: colors.ink, bg: colors.surfaceContainer) {
                    openSystemSettings()
                }
                SiapFilledButton("Selesai", bg: colors.primary, fg: colors.onPrimary) {
                    dismiss()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(colors.surface)
            .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
        }
        .background(colors.canvas.ignoresSafeArea())
        .task { await refreshStatuses() }
    }

    private func permRow(_ title: String, subtitle: String, icon: String, ok: Bool, cta: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(ok ? colors.statusProsesFg : colors.secondary)
                .frame(width: 32, height: 32)
                .background(ok ? colors.statusProsesBg : colors.accentContainer)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(colors.ink)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(colors.inkMuted)
            }
            Spacer()
            if ok {
                V2StatusChip(text: "Sudah", tone: .proses, colors: colors, icon: "checkmark")
            } else {
                Button(action: action) {
                    Text(cta)
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(colors.primary)
                        .foregroundStyle(colors.onPrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    @MainActor
    private func refreshStatuses() async {
        camGranted = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        let locStatus = CLLocationManager().authorizationStatus
        locGranted = (locStatus == .authorizedWhenInUse || locStatus == .authorizedAlways)
        let nSettings = await UNUserNotificationCenter.current().notificationSettings()
        notifGranted = (nSettings.authorizationStatus == .authorized || nSettings.authorizationStatus == .provisional)
        let pStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        photosGranted = (pStatus == .authorized || pStatus == .limited)
        bgRefreshGranted = UIApplication.shared.backgroundRefreshStatus == .available
    }
}

// MARK: - 8. StorageAndBackupSheet (Matches Android StorageDialogKt)

struct StorageAndBackupSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var offlineStore = OfflinePhotoStore.shared
    let colors: SiapColors

    @State private var docCacheBytes: Int64 = 0
    @State private var isCalculating = true

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Penyimpanan & Cache",
                subtitle: isCalculating ? "Menghitung..." : "Kelola foto offline & cache dokumen",
                colors: colors,
                onBack: { dismiss() },
                backIcon: "xmark"
            )

            ScrollView {
                VStack(spacing: 12) {
                    storageRow(
                        title: "Foto offline belum diunggah",
                        value: "\(offlineStore.items.count) foto · \(formatBytes(offlineStore.totalStorageBytes()))",
                        note: "Tidak dihapus dari sini. Unggah dari Galeri Terpisah pada rincian PIB.",
                        actionLabel: nil,
                        action: nil
                    )

                    storageRow(
                        title: "Cache dokumen & pratinjau",
                        value: formatBytes(docCacheBytes),
                        note: "PDF PIB, INV/PL, B/L, BAP sementara di penyimpanan lokal.",
                        actionLabel: "Kosongkan"
                    ) {
                        clearTempDocs()
                        app.showToast("Cache dokumen dikosongkan")
                        recalculate()
                    }

                    storageRow(
                        title: "Draft kamera & isian",
                        value: CaptureDraftStore.shared.load() != nil ? "Ada draft tersimpan" : "Kosong",
                        note: "Draft foto pemeriksaan yang belum diunggah (otomatis kedaluwarsa 7 hari).",
                        actionLabel: "Hapus Draft"
                    ) {
                        CaptureDraftStore.shared.clear()
                        app.showToast("Draft kamera dibersihkan")
                        recalculate()
                    }
                }
                .padding(14)
            }

            SiapFilledButton("Tutup", bg: colors.primary, fg: colors.onPrimary) { dismiss() }
                .padding(14)
                .background(colors.surface)
                .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
        }
        .background(colors.canvas.ignoresSafeArea())
        .onAppear { recalculate() }
    }

    private func storageRow(
        title: String,
        value: String,
        note: String,
        actionLabel: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(colors.ink)
                    Text(value)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(colors.secondary)
                }
                Spacer()
                if let label = actionLabel, let act = action {
                    Button(action: act) {
                        Text(label)
                            .font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(colors.accentContainer)
                            .foregroundStyle(colors.onAccentContainer)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(note)
                .font(.system(size: 11.5))
                .foregroundStyle(colors.inkMuted)
        }
        .padding(14)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))
    }

    private func recalculate() {
        isCalculating = true
        let tmp = FileManager.default.temporaryDirectory
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: tmp, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in enumerator {
                if let sz = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    total += Int64(sz)
                }
            }
        }
        docCacheBytes = total
        isCalculating = false
    }

    private func clearTempDocs() {
        let tmp = FileManager.default.temporaryDirectory
        if let contents = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
            for url in contents {
                try? FileManager.default.removeItem(at: url)
            }
        }
        URLCache.shared.removeAllCachedResponses()
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.0f KB", kb) }
        return String(format: "%.2f MB", kb / 1024.0)
    }
}
