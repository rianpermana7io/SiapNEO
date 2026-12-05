import SwiftUI
import UIKit

// MARK: - 1. Collapsible Header Rincian Panels (Exact Port of Android v2 PibRincianDropdownPanel & ContainerRincianDropdownPanel)

struct PibRincianDropdownPanel: View {
    let pib: PibDocument
    let containerCount: Int
    let colors: SiapColors
    let onCopyTicket: () -> Void
    var onOpenTpsMap: ((String) -> Void)? = nil

    private var cleanTicket: String {
        SiapV2BerandaFilter.cleanServerField(pib.kodeTiket, default: "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                V2CopyableMetadataRow(
                    label: "Nomor Tiket",
                    value: cleanTicket.isEmpty ? "-" : cleanTicket,
                    colors: colors,
                    onCopy: onCopyTicket
                )

                VStack(alignment: .leading, spacing: 5) {
                    metaRow("No. / Tanggal PIB", "\(pib.noPib) / \(pib.tglPibFormatted)", bold: true)
                    metaRow("Jenis", pib.cleanedContainerType.isEmpty ? (pib.isLclDefault ? "LCL" : "FCL") : pib.cleanedContainerType)
                    metaRow("Importir", pib.importir, bold: true)
                    HStack(alignment: .center, spacing: 6) {
                        Text("Lokasi TPS")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(colors.inkMuted)
                            .frame(width: 124, alignment: .leading)
                        Text(":")
                            .font(.system(size: 12))
                            .foregroundStyle(colors.inkMuted)
                        Text(pib.tpsCardText)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(colors.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let onOpenTpsMap, pib.tpsCardText != "-" {
                            Button {
                                onOpenTpsMap(pib.tpsCardText)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "map.fill")
                                        .font(.system(size: 10, weight: .bold))
                                    Text("Peta")
                                        .font(.system(size: 10.5, weight: .heavy))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(colors.accentContainer)
                                .foregroundStyle(colors.onAccentContainer)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    metaRow("Waktu IP", SiapV2BerandaFilter.cleanServerField(pib.ipCeisa), bold: true, accent: true)
                    metaRow("Nama PFPD", pib.pfpdCardText)
                    metaRow("Atensi PFPD", pib.hasAtensi ? pib.atensi : "-")
                    metaRow("PJ", pib.cleanedNamaPj)
                    if !pib.isLclDefault {
                        metaRow("Jumlah Kontainer", containerCount > 0 ? "\(containerCount) Kontainer" : SiapV2BerandaFilter.cleanServerField(pib.jumlahItem))
                    }
                    metaRow("Barang Contoh", SiapV2BerandaFilter.cleanServerField(pib.barcon))
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(maxHeight: 340)
        .background(colors.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(colors.border).frame(height: 1)
        }
        .shadow(color: Color.black.opacity(0.14), radius: 8, y: 4)
    }

    private func metaRow(_ label: String, _ value: String, bold: Bool = false, accent: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(colors.inkMuted)
                .frame(width: 124, alignment: .leading)
            Text(":")
                .font(.system(size: 12))
                .foregroundStyle(colors.inkMuted)
            Text(value.isEmpty ? "-" : value)
                .font(.system(size: bold ? 12.5 : 12, weight: bold ? .bold : .medium))
                .foregroundStyle(accent ? colors.secondary : colors.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }
}

struct ContainerRincianDropdownPanel: View {
    let container: ContainerItem
    let colors: SiapColors

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            metaRow("Kontainer & Uk.", "\(container.noContainer) (\(container.ukuranContainer.isEmpty ? "-" : "\(container.ukuranContainer)ft"))", bold: true)
            metaRow("Instruksi Lorong", SiapV2BerandaFilter.cleanServerField(container.instruksiLorong), bold: true)
            metaRow("Pelaksanaan", SiapV2BerandaFilter.cleanServerField(container.pelaksanaanLorong))
            let alasan = SiapV2BerandaFilter.cleanServerField(container.alasanLorong, default: "")
            let teknik = SiapV2BerandaFilter.cleanServerField(container.teknikPeriksa, default: "")
            let combined = [alasan, teknik].filter { !$0.isEmpty }.joined(separator: " • ")
            metaRow("Alasan / Teknik", combined.isEmpty ? "-" : combined)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(colors.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(colors.border).frame(height: 1)
        }
        .shadow(color: Color.black.opacity(0.14), radius: 8, y: 4)
    }

    private func metaRow(_ label: String, _ value: String, bold: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(colors.inkMuted)
                .frame(width: 118, alignment: .leading)
            Text(":")
                .font(.system(size: 12))
                .foregroundStyle(colors.inkMuted)
            Text(value)
                .font(.system(size: bold ? 12.5 : 12, weight: bold ? .bold : .medium))
                .foregroundStyle(colors.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 2. Dedicated Galeri Terpisah (Exact Port of Android v2 Sg1GalleryPanelHost — 3K/4K/5K Grid, Filter Semua/Online/Offline, Multi-Select Simpan/Unggah/Hapus)

enum GalleryFilterMode: String, CaseIterable, Identifiable {
    case all = "Semua"
    case online = "Online"
    case offline = "Offline"
    var id: String { rawValue }
}

enum UnifiedGalleryPhoto: Identifiable, Hashable {
    case online(OnlineImageItem)
    case offline(OfflinePhotoRecord)

    var id: String {
        switch self {
        case .online(let o): return "on_\(o.id)_\(o.urlImage)"
        case .offline(let f): return "off_\(f.id)"
        }
    }

    var isOffline: Bool {
        if case .offline = self { return true }
        return false
    }

    var isLocked: Bool {
        if case .offline(let f) = self { return f.isLocked }
        return false
    }

    var captionLabel: String {
        switch self {
        case .online(let o):
            let step = o.ketPraPemeriksaan.isEmpty ? "Foto" : o.ketPraPemeriksaan
            return o.seriBarang.isEmpty ? step : "\(step) #\(o.seriBarang)"
        case .offline(let f):
            return f.urutanPl.isEmpty ? f.stepLabel : "\(f.stepLabel) #\(f.urutanPl)"
        }
    }
}

struct ContainerGaleriTerpisahView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var offlineStore = OfflinePhotoStore.shared
    @ObservedObject private var uiPrefs = SiapV2UiPrefs.shared
    @ObservedObject private var rotationStore = PhotoRotationStore.shared

    let pib: PibDocument
    let nokon: String
    let isLcl: Bool
    let containerItem: ContainerItem?
    let allContainers: [ContainerItem]
    let colors: SiapColors
    let onOpenUpload: () -> Void

    @State private var onlineImages: [OnlineImageItem] = []
    @State private var isLoadingOnline = false
    @State private var filterMode: GalleryFilterMode = .all
    @State private var isSelecting = false
    @State private var selectedIds: Set<String> = []
    @State private var isUploadingBatch = false
    @State private var isSavingToPhotos = false
    @State private var viewerPhotoIndex: Int? = nil
    @State private var editingOfflinePhoto: OfflinePhotoRecord? = nil
    @State private var showConfirmBatchDelete = false

    private var offlinePhotos: [OfflinePhotoRecord] {
        offlineStore.photos(forKodeTiket: pib.kodeTiket, nokon: nokon, isLcl: isLcl)
    }

    private var allUnified: [UnifiedGalleryPhoto] {
        offlinePhotos.map { .offline($0) } + onlineImages.map { .online($0) }
    }

    private var filteredUnified: [UnifiedGalleryPhoto] {
        switch filterMode {
        case .all: return allUnified
        case .online: return onlineImages.map { .online($0) }
        case .offline: return offlinePhotos.map { .offline($0) }
        }
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: max(3, min(5, uiPrefs.galleryColumns)))
    }

    private var selectedPhotos: [UnifiedGalleryPhoto] {
        filteredUnified.filter { selectedIds.contains($0.id) }
    }

    private var selectedOfflineRecords: [OfflinePhotoRecord] {
        selectedPhotos.compactMap { if case .offline(let r) = $0 { return r } else { return nil } }
    }

    private var selectedOnlineItems: [OnlineImageItem] {
        selectedPhotos.compactMap { if case .online(let o) = $0 { return o } else { return nil } }
    }

    var body: some View {
        VStack(spacing: 0) {
            if isLoadingOnline && allUnified.isEmpty {
                Spacer()
                ProgressView("Memuat galeri foto...")
                    .tint(colors.secondary)
                Spacer()
            } else if filteredUnified.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: filterMode == .offline ? "icloud.slash" : "photo.on.rectangle.angled")
                        .font(.system(size: 40))
                        .foregroundStyle(colors.inkMuted.opacity(0.6))
                    Text(emptyMessage)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(colors.inkMuted)
                        .multilineTextAlignment(.center)
                    if !pib.isReadOnlyActionsHidden {
                        Button(action: onOpenUpload) {
                            Label("Tambah Foto Pemeriksaan", systemImage: "camera.fill")
                                .font(.system(size: 13.5, weight: .bold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(colors.primary)
                                .foregroundStyle(colors.onPrimary)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 28)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: gridColumns, spacing: 2) {
                        ForEach(Array(filteredUnified.enumerated()), id: \.element.id) { idx, item in
                            galleryTile(item: item, index: idx)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .refreshable {
                    await loadOnlineImages()
                }
                .simultaneousGesture(
                    MagnificationGesture()
                        .onEnded { scale in
                            if scale < 0.85 {
                                uiPrefs.galleryColumns = min(5, uiPrefs.galleryColumns + 1)
                            } else if scale > 1.18 {
                                uiPrefs.galleryColumns = max(3, uiPrefs.galleryColumns - 1)
                            }
                        }
                )
            }

            floatingBottomDock
        }
        .background(colors.canvas)
        .task(id: "\(pib.kodeTiket)_\(nokon)") {
            await loadOnlineImages()
        }
        .fullScreenCover(isPresented: Binding(
            get: { viewerPhotoIndex != nil },
            set: { if !$0 { viewerPhotoIndex = nil } }
        )) {
            if let startIdx = viewerPhotoIndex {
                V2PhotoLightboxView(
                    photos: filteredUnified,
                    initialIndex: startIdx,
                    canEditOrDelete: !pib.isReadOnlyActionsHidden,
                    colors: colors,
                    onUploadOffline: { rec in
                        Task { await uploadSingleOffline(rec) }
                    },
                    onEditOffline: { rec in
                        viewerPhotoIndex = nil
                        editingOfflinePhoto = rec
                    },
                    onDeletePhoto: { photo in
                        Task { await deleteSinglePhoto(photo) }
                    }
                )
            }
        }
        .sheet(item: $editingOfflinePhoto) { rec in
            OfflinePhotoEditSheet(record: rec, colors: colors) { updated in
                offlineStore.update(updated)
                app.showToast("Metadata foto offline diperbarui")
            }
        }
        .alert("Hapus \(selectedIds.count) Foto?", isPresented: $showConfirmBatchDelete) {
            Button("Batal", role: .cancel) {}
            Button("Hapus", role: .destructive) {
                Task { await deleteSelectedPhotos() }
            }
        } message: {
            Text("Foto yang dipilih akan dihapus secara permanen.")
        }
    }

    private var emptyMessage: String {
        switch filterMode {
        case .all: return "Belum ada foto pemeriksaan untuk \(isLcl ? "PIB LCL ini" : nokon)."
        case .online: return "Belum ada foto online di server."
        case .offline: return "Tidak ada foto offline tersimpan lokal."
        }
    }

    @ViewBuilder
    private func galleryTile(item: UnifiedGalleryPhoto, index: Int) -> some View {
        let isSelected = selectedIds.contains(item.id)
        let rot = rotationStore.degrees(for: item.id)

        GeometryReader { geo in
            ZStack {
                switch item {
                case .offline(let rec):
                    if let uiImg = UIImage(contentsOfFile: rec.filePath) {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFill()
                            .rotationEffect(.degrees(Double(rot)))
                            .frame(width: geo.size.width, height: geo.size.width)
                            .clipped()
                    } else {
                        colors.surfaceContainer
                    }
                case .online(let online):
                    if let url = online.resolvedURL {
                        AsyncImage(url: url) { phase in
                            if let img = phase.image {
                                img.resizable()
                                    .scaledToFill()
                                    .rotationEffect(.degrees(Double(rot)))
                                    .frame(width: geo.size.width, height: geo.size.width)
                                    .clipped()
                            } else if phase.error != nil {
                                colors.surfaceContainer
                                    .overlay(Image(systemName: "photo").foregroundStyle(colors.inkMuted))
                            } else {
                                colors.surfaceContainer.overlay(ProgressView().scaleEffect(0.7))
                            }
                        }
                    } else {
                        colors.surfaceContainer
                    }
                }

                // Bottom scrim label when columns <= 3
                if uiPrefs.galleryColumns <= 3 {
                    VStack {
                        Spacer()
                        Text(item.captionLabel)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                LinearGradient(
                                    colors: [Color.clear, Color.black.opacity(0.75)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                }

                // Top-left selection check
                if isSelecting {
                    VStack {
                        HStack {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(isSelected ? colors.secondary : .white)
                                .background(Circle().fill(Color.black.opacity(0.45)))
                                .padding(5)
                            Spacer()
                        }
                        Spacer()
                    }
                }

                // Top-right offline arrow badge
                if item.isOffline {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(Color(hex: 0xF59E0B))
                                .background(Circle().fill(Color.black.opacity(0.6)))
                                .padding(5)
                        }
                        Spacer()
                    }
                }

                // Bottom-right lock badge if locked
                if item.isLocked {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Image(systemName: "lock.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Color(hex: 0xD97706))
                                .clipShape(Circle())
                                .padding(5)
                        }
                    }
                }

                if isSelected {
                    Rectangle()
                        .stroke(colors.secondary, lineWidth: 3)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelecting {
                if isSelected { selectedIds.remove(item.id) } else { selectedIds.insert(item.id) }
            } else {
                viewerPhotoIndex = index
            }
        }
        .onLongPressGesture {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            isSelecting = true
            selectedIds.insert(item.id)
        }
    }

    private var floatingBottomDock: some View {
        VStack(spacing: 8) {
            // Amber Offline Upload Banner
            if !offlinePhotos.isEmpty && !isSelecting {
                HStack(spacing: 8) {
                    Image(systemName: "icloud.slash.fill")
                        .foregroundStyle(colors.statusPendingFg)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(offlinePhotos.count) foto offline belum diunggah")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(colors.statusPendingFg)
                        Text("Tersimpan aman di perangkat • ketuk untuk unggah")
                            .font(.system(size: 10.5))
                            .foregroundStyle(colors.statusPendingFg.opacity(0.85))
                    }
                    Spacer()
                    Button {
                        Task { await uploadAllOffline(offlinePhotos) }
                    } label: {
                        HStack(spacing: 4) {
                            if isUploadingBatch { ProgressView().tint(colors.onPrimary).scaleEffect(0.7) }
                            Text(isUploadingBatch ? "Unggah..." : "Unggah Semua")
                                .font(.system(size: 11.5, weight: .bold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(colors.primary)
                        .foregroundStyle(colors.onPrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isUploadingBatch)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(colors.statusPendingBg)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if isSelecting {
                // Multi-select Row 1
                HStack(spacing: 8) {
                    Button {
                        if selectedIds.count == filteredUnified.count {
                            selectedIds.removeAll()
                        } else {
                            selectedIds = Set(filteredUnified.map(\.id))
                        }
                    } label: {
                        Text(selectedIds.count == filteredUnified.count ? "Batal Semua" : "Pilih Semua (\(selectedIds.count)/\(filteredUnified.count))")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(colors.secondary)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button {
                        isSelecting = false
                        selectedIds.removeAll()
                    } label: {
                        Text("Selesai")
                            .font(.system(size: 12.5, weight: .bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(colors.surfaceContainer)
                            .foregroundStyle(colors.ink)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                // Multi-select Row 2: Edit, Unggah, Simpan, Hapus
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        if selectedIds.count == 1, let rec = selectedOfflineRecords.first {
                            multiActionBtn("Edit", icon: "pencil", bg: colors.surfaceContainer, fg: colors.ink) {
                                editingOfflinePhoto = rec
                            }
                        }
                        if !selectedOfflineRecords.isEmpty {
                            multiActionBtn(
                                isUploadingBatch ? "Mengunggah..." : "Unggah (\(selectedOfflineRecords.count))",
                                icon: "icloud.and.arrow.up",
                                bg: colors.primary,
                                fg: colors.onPrimary
                            ) {
                                Task { await uploadAllOffline(selectedOfflineRecords) }
                            }
                            .disabled(isUploadingBatch)
                        }
                        if !selectedIds.isEmpty {
                            multiActionBtn(
                                isSavingToPhotos ? "Menyimpan..." : "Simpan (\(selectedIds.count))",
                                icon: "square.and.arrow.down",
                                bg: colors.accentContainer,
                                fg: colors.onAccentContainer
                            ) {
                                Task { await exportSelectedToPhotos() }
                            }
                            .disabled(isSavingToPhotos)
                        }
                        if !selectedIds.isEmpty && !pib.isReadOnlyActionsHidden {
                            multiActionBtn("Hapus", icon: "trash", bg: colors.dangerSolid, fg: .white) {
                                showConfirmBatchDelete = true
                            }
                        }
                    }
                }
            } else {
                // Normal Mode Row 1: Filter Dot-Pills + 3K/4K/5K Columns
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            filterPill(.all, count: allUnified.count, dot: colors.primary)
                            filterPill(.online, count: onlineImages.count, dot: colors.successSolid)
                            filterPill(.offline, count: offlinePhotos.count, dot: Color(hex: 0xF59E0B))
                        }
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 2) {
                        ForEach([3, 4, 5], id: \.self) { col in
                            let active = uiPrefs.galleryColumns == col
                            Button {
                                uiPrefs.galleryColumns = col
                            } label: {
                                Text("\(col)K")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 5)
                                    .background(active ? colors.primary : Color.clear)
                                    .foregroundStyle(active ? colors.onPrimary : colors.inkMuted)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(colors.surfaceContainer)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                // Normal Mode Row 2: Pilih (N) + Tambah Foto Pemeriksaan
                HStack(spacing: 8) {
                    Button {
                        isSelecting = true
                    } label: {
                        Text("Pilih (\(filteredUnified.count))")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(colors.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .background(colors.surfaceContainer)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(filteredUnified.isEmpty)

                    if !pib.isReadOnlyActionsHidden {
                        Button(action: onOpenUpload) {
                            HStack(spacing: 6) {
                                Image(systemName: "camera.fill").font(.system(size: 13.5, weight: .bold))
                                Text("Tambah Foto Pemeriksaan")
                                    .font(.system(size: 13, weight: .bold))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(colors.primary)
                            .foregroundStyle(colors.onPrimary)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(colors.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
    }

    private func filterPill(_ mode: GalleryFilterMode, count: Int, dot: Color) -> some View {
        let active = filterMode == mode
        return Button {
            filterMode = mode
        } label: {
            HStack(spacing: 5) {
                Circle().fill(active ? colors.onPrimary : dot).frame(width: 7, height: 7)
                Text("\(mode.rawValue) (\(count))")
                    .font(.system(size: 11, weight: .bold))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(active ? dot : colors.surfaceContainer)
            .foregroundStyle(active ? .white : colors.ink)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func multiActionBtn(_ label: String, icon: String, bg: Color, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(label).font(.system(size: 12, weight: .bold))
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(bg)
            .foregroundStyle(fg)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func loadOnlineImages() async {
        isLoadingOnline = true
        defer { isLoadingOnline = false }
        let targetNokon = isLcl ? "" : nokon
        if let imgs = try? await SiapApiClient.shared.fetchImages(kodeTiket: pib.kodeTiket, nokon: targetNokon) {
            onlineImages = imgs
            app.onlinePhotoCounts["\(pib.kodeTiket)_\(nokon)"] = imgs.count
        }
    }

    private func uploadSingleOffline(_ rec: OfflinePhotoRecord) async {
        await uploadAllOffline([rec])
    }

    private func uploadAllOffline(_ records: [OfflinePhotoRecord]) async {
        guard !records.isEmpty else { return }
        isUploadingBatch = true
        defer { isUploadingBatch = false }
        var uploadedIds = Set<String>()
        var failCount = 0

        for rec in records {
            guard let jpegData = try? Data(contentsOf: rec.fileURL) else {
                failCount += 1
                continue
            }
            do {
                let remoteFilename = SiapCrypto.buildInspectionFileName(
                    kodeTiket: rec.kodeTiket,
                    isLcl: rec.isLcl,
                    nokon: rec.nokon,
                    waktuFoto: rec.waktuFoto,
                    stepLabel: rec.stepLabel,
                    stepCode: rec.stepCode,
                    urutanBarang: rec.urutanPl
                )
                let remoteDir = SiapCrypto.currentMonthYear()
                _ = try await SiapFtpClient.shared.upload(remoteDir: remoteDir, remoteFilename: remoteFilename, data: jpegData)
                let urlImage = "\(remoteDir)/\(remoteFilename)"
                _ = try await SiapApiClient.shared.insertImage(
                    isLcl: rec.isLcl,
                    kodeTiket: rec.kodeTiket,
                    nokon: rec.nokon,
                    urlImage: urlImage,
                    stepLabel: rec.stepLabel,
                    seriBarang: rec.urutanPl,
                    ketSeriBarang: rec.keteranganLain,
                    lokasi: rec.latLong,
                    ukuran: "\(jpegData.count)",
                    waktuFoto: rec.waktuFoto,
                    uraianBarang: rec.uraianBarang,
                    jumlahJenisKemasan: rec.jumlahJenisKemasan,
                    pelLorong: rec.dapatLorong == "Tidak" ? "0" : (rec.dapatLorong == "Ya" ? "1" : "0"),
                    alasanLorong: rec.alasanTidakLorong.isEmpty ? "-" : rec.alasanTidakLorong,
                    teknikPeriksa: rec.teknikPeriksa.isEmpty ? "-" : rec.teknikPeriksa,
                    satuanBarang: rec.satuanBarang,
                    negaraAsal: rec.negaraAsal,
                    spesifikasi: rec.spesifikasi
                )
                uploadedIds.insert(rec.id)
            } catch {
                failCount += 1
            }
        }

        if !uploadedIds.isEmpty {
            offlineStore.delete(ids: uploadedIds)
            selectedIds.removeAll()
            isSelecting = false
            await loadOnlineImages()
        }
        if failCount == 0 {
            app.showToast("\(uploadedIds.count) foto offline berhasil diunggah")
        } else {
            app.showToast("\(uploadedIds.count) berhasil, \(failCount) gagal diunggah")
        }
    }

    private func exportSelectedToPhotos() async {
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }
        var images: [UIImage] = []
        for item in selectedPhotos {
            switch item {
            case .offline(let rec):
                if let img = UIImage(contentsOfFile: rec.filePath) {
                    images.append(img)
                }
            case .online(let online):
                if let url = online.resolvedURL,
                   let (data, _) = try? await URLSession.shared.data(from: url),
                   let img = UIImage(data: data) {
                    images.append(img)
                }
            }
        }
        let saved = await PhotosLibraryExporter.saveImages(images)
        if saved > 0 {
            app.showToast("\(saved) foto disimpan ke Galeri iPhone")
            isSelecting = false
            selectedIds.removeAll()
        } else {
            app.showToast("Gagal menyimpan foto ke Galeri (cek izin Foto)")
        }
    }

    private func deleteSinglePhoto(_ photo: UnifiedGalleryPhoto) async {
        switch photo {
        case .offline(let rec):
            offlineStore.delete(ids: [rec.id])
            viewerPhotoIndex = nil
            app.showToast("Foto offline dihapus")
        case .online(let online):
            do {
                try await SiapApiClient.shared.deleteImage(imageId: online.id)
                viewerPhotoIndex = nil
                await loadOnlineImages()
                app.showToast("Foto online dihapus")
            } catch {
                app.showToast("Gagal hapus foto: \(error.localizedDescription)")
            }
        }
    }

    private func deleteSelectedPhotos() async {
        let offIds = Set(selectedOfflineRecords.map(\.id))
        if !offIds.isEmpty {
            offlineStore.delete(ids: offIds)
        }
        var onDeleted = 0
        for online in selectedOnlineItems {
            if (try? await SiapApiClient.shared.deleteImage(imageId: online.id)) != nil {
                onDeleted += 1
            }
        }
        selectedIds.removeAll()
        isSelecting = false
        if onDeleted > 0 {
            await loadOnlineImages()
        }
        app.showToast("\(offIds.count + onDeleted) foto berhasil dihapus")
    }
}

// MARK: - V2 Photo Lightbox Viewer

struct V2PhotoLightboxView: View {
    @Environment(\.dismiss) private var dismiss
    let photos: [UnifiedGalleryPhoto]
    let initialIndex: Int
    let canEditOrDelete: Bool
    let colors: SiapColors
    let onUploadOffline: (OfflinePhotoRecord) -> Void
    let onEditOffline: (OfflinePhotoRecord) -> Void
    let onDeletePhoto: (UnifiedGalleryPhoto) -> Void

    @State private var index: Int
    @State private var zoomScale: CGFloat = 1.0

    init(
        photos: [UnifiedGalleryPhoto],
        initialIndex: Int,
        canEditOrDelete: Bool,
        colors: SiapColors,
        onUploadOffline: @escaping (OfflinePhotoRecord) -> Void,
        onEditOffline: @escaping (OfflinePhotoRecord) -> Void,
        onDeletePhoto: @escaping (UnifiedGalleryPhoto) -> Void
    ) {
        self.photos = photos
        self.initialIndex = initialIndex
        self.canEditOrDelete = canEditOrDelete
        self.colors = colors
        self.onUploadOffline = onUploadOffline
        self.onEditOffline = onEditOffline
        self.onDeletePhoto = onDeletePhoto
        self._index = State(initialValue: min(max(0, initialIndex), max(0, photos.count - 1)))
    }

    private var currentPhoto: UnifiedGalleryPhoto? {
        guard index >= 0 && index < photos.count else { return nil }
        return photos[index]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if !photos.isEmpty {
                TabView(selection: $index) {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { idx, item in
                        zoomableContent(item)
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .onChange(of: index) { _ in zoomScale = 1.0 }
            }

            VStack(spacing: 0) {
                // Top Bar
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(currentPhoto?.captionLabel ?? "Foto")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if currentPhoto?.isOffline == true {
                                Text("Offline")
                                    .font(.system(size: 10, weight: .heavy))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color(hex: 0xF59E0B))
                                    .foregroundStyle(.black)
                                    .clipShape(Capsule())
                            }
                        }
                        Text("\(index + 1) / \(max(1, photos.count))")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    if canEditOrDelete, let cur = currentPhoto {
                        if case .offline(let rec) = cur {
                            Button { onEditOffline(rec) } label: {
                                Image(systemName: "pencil")
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(Color.white.opacity(0.16))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        Button { onDeletePhoto(cur) } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(Color(hex: 0xFCA5A5))
                                .frame(width: 36, height: 36)
                                .background(Color.white.opacity(0.16))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.65))

                Spacer()

                if case .offline(let rec) = currentPhoto, canEditOrDelete {
                    HStack(spacing: 10) {
                        SiapFilledButton("Unggah", icon: "icloud.and.arrow.up", bg: colors.primary, fg: colors.onPrimary) {
                            onUploadOffline(rec)
                            dismiss()
                        }
                        SiapOutlinedButton("Edit", icon: "pencil", color: .white, bg: Color.white.opacity(0.14)) {
                            onEditOffline(rec)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.72))
                }
            }
        }
    }

    @ViewBuilder
    private func zoomableContent(_ item: UnifiedGalleryPhoto) -> some View {
        Group {
            switch item {
            case .offline(let rec):
                if let img = UIImage(contentsOfFile: rec.filePath) {
                    Image(uiImage: img).resizable().scaledToFit()
                }
            case .online(let online):
                if let url = online.resolvedURL {
                    AsyncImage(url: url) { phase in
                        if let img = phase.image {
                            img.resizable().scaledToFit()
                        } else {
                            ProgressView().tint(.white)
                        }
                    }
                }
            }
        }
        .scaleEffect(zoomScale)
        .onTapGesture(count: 2) {
            withAnimation { zoomScale = zoomScale > 1.2 ? 1.0 : 2.5 }
        }
        .gesture(
            MagnificationGesture()
                .onChanged { val in zoomScale = min(max(val, 1.0), 4.0) }
        )
    }
}

struct OfflinePhotoEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var record: OfflinePhotoRecord
    let colors: SiapColors
    let onSave: (OfflinePhotoRecord) -> Void

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(title: "Edit Foto Offline", subtitle: record.stepLabel, colors: colors, onBack: { dismiss() }, backIcon: "xmark")
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    field("Urutan PL / Seri Barang", text: $record.urutanPl)
                    field("Uraian Barang", text: $record.uraianBarang)
                    field("Jumlah / Jenis Kemasan", text: $record.jumlahJenisKemasan)
                    field("Satuan Barang", text: $record.satuanBarang)
                    field("Negara Asal", text: $record.negaraAsal)
                    field("Spesifikasi", text: $record.spesifikasi)
                    field("Keterangan Lain", text: $record.keteranganLain)
                }
                .padding(14)
            }
            HStack(spacing: 10) {
                SiapOutlinedButton("Batal", color: colors.ink, bg: colors.surfaceContainer) { dismiss() }
                SiapFilledButton("Simpan", bg: colors.primary, fg: colors.onPrimary) {
                    onSave(record)
                    dismiss()
                }
            }
            .padding(14)
            .background(colors.surface)
        }
        .background(colors.canvas.ignoresSafeArea())
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11.5, weight: .bold)).foregroundStyle(colors.inkMuted)
            TextField(label, text: text)
                .font(.system(size: 13.5))
                .padding(10)
                .background(colors.surface)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.border, lineWidth: 1))
        }
    }
}

// MARK: - 3. Slot Foto 2x3 & Multi-Step Upload Panel (Exact Port of Android v2 UploadFotoPanel + V2PortraitPhotoSlotCard)

enum V2UploadTabMode: String, CaseIterable, Identifiable {
    case kontainer = "Kontainer"
    case barang = "Barang"
    case kemasan = "Kemasan"
    case segel = "Segel"
    case idPj = "ID PJ"
    case barcon = "Barcon"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .kontainer: return "shippingbox.fill"
        case .barang: return "cube.box.fill"
        case .kemasan: return "archivebox.fill"
        case .segel: return "lock.fill"
        case .idPj: return "person.text.rectangle.fill"
        case .barcon: return "flask.fill"
        }
    }
}

struct SlotFoto2x3UploadView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var offlineStore = OfflinePhotoStore.shared

    let pib: PibDocument
    let nokon: String
    let isLcl: Bool
    let colors: SiapColors
    let onDone: () -> Void

    @State private var mode: V2UploadTabMode = .kontainer
    @State private var selectedSlot: ContainerPhotoSlotSpec = ContainerPhotoSlotSpec.fclSlots[0]
    @State private var stepDraftPhotos: [String: [CaptureDraftPhoto]] = [:]
    @State private var onlineImages: [OnlineImageItem] = []

    // Inline Keterangan & Lorong state
    @State private var keteranganLain: String = ""
    @State private var dapatLorong: String = "Ya"
    @State private var alasanTidakLorong: String = ""
    @State private var teknikPeriksa: String = ""
    @State private var alasanOptions: [String] = []
    @State private var teknikOptions: [String] = []

    // Barang / LCL fields
    @State private var urutanPl: String = "1"
    @State private var jumlahJenisKemasan: String = ""
    @State private var satuanBarang: String = ""
    @State private var uraianBarang: String = ""
    @State private var negaraAsal: String = ""
    @State private var spesifikasi: String = ""
    @State private var negaraOptions: [String] = []

    // Capture & upload state
    @State private var activePickerSource: UIImagePickerController.SourceType? = nil
    @State private var showCameraCover = false
    @State private var showGallerySheet = false
    @State private var isUploading = false
    @State private var watermarkEnabled = true

    private var availableModes: [V2UploadTabMode] {
        isLcl ? [.barang, .kemasan, .segel, .idPj, .barcon] : [.barang, .kontainer, .idPj, .barcon]
    }

    private var activeStepCode: String {
        switch mode {
        case .kontainer: return selectedSlot.stepCode
        case .barang: return "6"
        case .kemasan: return "8"
        case .segel: return "2"
        case .idPj: return "1"
        case .barcon: return "9"
        }
    }

    private var activeStepLabel: String {
        switch mode {
        case .kontainer: return selectedSlot.stepLabel
        case .barang: return "Foto Barang"
        case .kemasan: return "Foto Kemasan Barang"
        case .segel: return "Foto Segel"
        case .idPj: return "ID Card PJ"
        case .barcon: return "Foto Barang Contoh"
        }
    }

    private var currentStepPhotos: [CaptureDraftPhoto] {
        stepDraftPhotos[activeStepLabel] ?? []
    }

    private var filledFclSlotsCount: Int {
        ContainerPhotoSlotSpec.fclSlots.filter { photoCountForSlot($0) > 0 }.count
    }

    private func photoCountForSlot(_ slot: ContainerPhotoSlotSpec) -> Int {
        let draftCnt = (stepDraftPhotos[slot.stepLabel] ?? []).count
        let offCnt = offlineStore.photos(forKodeTiket: pib.kodeTiket, nokon: nokon, isLcl: isLcl)
            .filter { $0.stepLabel == slot.stepLabel || $0.stepCode == slot.stepCode }.count
        let onCnt = onlineImages.filter { img in
            StepOption(code: slot.stepCode, label: slot.stepLabel).matches(img.ketPraPemeriksaan)
        }.count
        return draftCnt + offCnt + onCnt
    }

    private func previewFilePathForSlot(_ slot: ContainerPhotoSlotSpec) -> String? {
        if let draft = stepDraftPhotos[slot.stepLabel]?.last { return draft.filePath }
        if let off = offlineStore.photos(forKodeTiket: pib.kodeTiket, nokon: nokon, isLcl: isLcl)
            .first(where: { $0.stepLabel == slot.stepLabel || $0.stepCode == slot.stepCode }) {
            return off.filePath
        }
        return nil
    }

    private func previewOnlineURLForSlot(_ slot: ContainerPhotoSlotSpec) -> URL? {
        onlineImages.first(where: {
            StepOption(code: slot.stepCode, label: slot.stepLabel).matches($0.ketPraPemeriksaan)
        })?.resolvedURL
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Captured photos strip (when current step has unsent draft photos)
                    if !currentStepPhotos.isEmpty {
                        capturedPreviewStrip
                    }

                    if mode == .kontainer && !isLcl {
                        fcl2x3SlotSection
                    } else {
                        nonSlotFormSection
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .scrollDismissesKeyboard(.interactively)

            // Action Dock (Offline | Unggah | +Foto)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        saveCurrentStepOffline()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "square.and.arrow.down").font(.system(size: 13, weight: .bold))
                            Text("Offline").font(.system(size: 13, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(colors.surfaceContainer)
                        .foregroundStyle(colors.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(colors.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(currentStepPhotos.isEmpty || isUploading)

                    Button {
                        Task { await uploadCurrentStepOnline() }
                    } label: {
                        HStack(spacing: 5) {
                            if isUploading {
                                ProgressView().tint(colors.onPrimary).scaleEffect(0.8)
                            } else {
                                Image(systemName: "icloud.and.arrow.up.fill").font(.system(size: 13, weight: .bold))
                            }
                            Text(isUploading ? "Mengunggah..." : "Unggah (\(currentStepPhotos.count))")
                                .font(.system(size: 13, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(currentStepPhotos.isEmpty ? colors.outline : colors.primary)
                        .foregroundStyle(colors.onPrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(currentStepPhotos.isEmpty || isUploading)

                    if mode != .kontainer || isLcl {
                        Button {
                            launchCamera()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "camera.fill").font(.system(size: 13, weight: .bold))
                                Text("+Foto").font(.system(size: 12.5, weight: .bold))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(colors.secondary)
                            .foregroundStyle(colors.onSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Divider().background(colors.border)

                // PhotoUploadBottomActionBar
                HStack(spacing: 2) {
                    ForEach(availableModes) { m in
                        let active = mode == m
                        Button {
                            mode = m
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: m.icon)
                                    .font(.system(size: 15, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? colors.onAccentContainer : colors.inkMuted)
                                    .frame(width: 44, height: 24)
                                    .background(active ? colors.accentContainer : Color.clear)
                                    .clipShape(Capsule())
                                Text(m.rawValue)
                                    .font(.system(size: 10.5, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? colors.secondary : colors.inkMuted)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
            }
            .background(colors.surface.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
        }
        .background(colors.canvas)
        .onAppear {
            mode = isLcl ? .barang : .kontainer
            restoreDraftIfMatching()
        }
        .task {
            await loadSupportingData()
        }
        .fullScreenCover(isPresented: $showCameraCover) {
            ImagePicker(sourceType: .camera) { img in
                handleCapturedImage(img)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showGallerySheet) {
            ImagePicker(sourceType: .photoLibrary) { img in
                handleCapturedImage(img)
            }
        }
    }

    // MARK: - Captured Preview Strip

    private var capturedPreviewStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Draft \(activeStepLabel) (\(currentStepPhotos.count) foto)")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(colors.ink)
                Spacer()
                Button {
                    showGallerySheet = true
                } label: {
                    Label("Galeri", systemImage: "photo.on.rectangle")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(colors.secondary)
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(currentStepPhotos) { p in
                        ZStack(alignment: .topTrailing) {
                            if let img = UIImage(contentsOfFile: p.filePath) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 74, height: 74)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            Button {
                                removeDraftPhoto(p)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(.white, colors.dangerSolid)
                            }
                            .offset(x: 4, y: -4)
                        }
                    }

                    Button {
                        launchCamera()
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "plus.circle.fill").font(.system(size: 20))
                            Text("Kamera").font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(colors.secondary)
                        .frame(width: 74, height: 74)
                        .background(colors.accentContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(11)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.border, lineWidth: 1))
    }

    // MARK: - FCL 2x3 Slot Grid (5 Photo Slots + 6th Inline Keterangan Lain Cell)

    private var fcl2x3SlotSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Daftar Foto Kontainer")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(colors.ink)
                Spacer()
                V2StatusChip(
                    text: "\(filledFclSlotsCount)/5 Foto",
                    tone: filledFclSlotsCount >= 5 ? .proses : .accent,
                    colors: colors
                )
            }

            let slots = ContainerPhotoSlotSpec.fclSlots
            let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(slots) { slot in
                    portraitSlotCard(slot)
                }
                // 6th Cell: Inline Keterangan Lain + Lorong Ya/Tidak toggle (Exact Android KeteranganLainGridCell)
                keteranganLain6thCell
            }

            // Conditional Extra Lorong Panel when Foto Lorong active & Tidak
            if selectedSlot.stepCode == "7" && dapatLorong == "Tidak" {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Konfirmasi Tidak Dapat Dilorong Dasar")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(colors.ink)

                    pickerRow("Alasan Tidak Dapat Lorong *", selection: $alasanTidakLorong, options: alasanOptions)
                    pickerRow("Teknik Pemeriksaan *", selection: $teknikPeriksa, options: teknikOptions)
                }
                .padding(12)
                .background(colors.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.secondary.opacity(0.6), lineWidth: 1.2))
            }

            HStack(spacing: 10) {
                Toggle("Watermark WIB & GPS", isOn: $watermarkEnabled)
                    .font(.system(size: 12, weight: .semibold))
                    .tint(colors.secondary)
                Spacer()
                Button {
                    showGallerySheet = true
                } label: {
                    Label("Dari Galeri", systemImage: "photo")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(colors.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(colors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.border, lineWidth: 1))
        }
    }

    private func portraitSlotCard(_ slot: ContainerPhotoSlotSpec) -> some View {
        let count = photoCountForSlot(slot)
        let isSelected = selectedSlot.stepCode == slot.stepCode
        let borderColor: Color = isSelected ? colors.secondary : (count > 0 ? colors.statusProsesFg : colors.border)
        let borderWidth: CGFloat = (isSelected || count > 0) ? 1.8 : 1.0

        return Button {
            if isSelected || count == 0 {
                selectedSlot = slot
                launchCamera()
            } else {
                selectedSlot = slot
            }
        } label: {
            ZStack {
                colors.surface

                if let localPath = previewFilePathForSlot(slot), let img = UIImage(contentsOfFile: localPath) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else if let url = previewOnlineURLForSlot(slot) {
                    AsyncImage(url: url) { phase in
                        if let img = phase.image {
                            img.resizable().scaledToFill()
                        } else {
                            colors.surfaceContainer
                        }
                    }
                }

                // Scrim when preview exists
                if count > 0 {
                    Color.black.opacity(0.28)
                }

                VStack {
                    HStack {
                        Text(slot.shortTitle)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(count > 0 ? .white : colors.ink)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(count > 0 ? Color.black.opacity(0.55) : colors.surfaceContainer)
                            .clipShape(Capsule())
                        Spacer()
                        if count > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy))
                                Text("\(count)").font(.system(size: 10.5, weight: .heavy))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(colors.successSolid)
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }
                    }
                    .padding(7)

                    Spacer()

                    if count > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "camera.fill").font(.system(size: 11))
                            Text("\(count) foto • +").font(.system(size: 11, weight: .bold))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.62))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    } else {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(isSelected ? colors.secondary : colors.inkMuted.opacity(0.55))
                    }

                    Spacer()
                }
            }
            .frame(height: 132)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: V2ComponentTokens.slotRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: V2ComponentTokens.slotRadius, style: .continuous)
                    .stroke(borderColor, lineWidth: borderWidth)
            )
        }
        .buttonStyle(.plain)
    }

    private var keteranganLain6thCell: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Keterangan Lain")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(colors.ink)
                    .lineLimit(1)
                Spacer()
                if selectedSlot.stepCode == "7" {
                    Button {
                        dapatLorong = (dapatLorong == "Ya") ? "Tidak" : "Ya"
                    } label: {
                        Text("Lorong: \(dapatLorong)")
                            .font(.system(size: 9.5, weight: .heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(dapatLorong == "Ya" ? colors.statusProsesBg : colors.statusSiapBg)
                            .foregroundStyle(dapatLorong == "Ya" ? colors.statusProsesFg : colors.statusSiapFg)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            TextEditor(text: $keteranganLain)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .background(colors.surfaceContainer)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if keteranganLain.isEmpty {
                        Text("Opsional...")
                            .font(.system(size: 12))
                            .foregroundStyle(colors.inkMuted.opacity(0.6))
                            .padding(6)
                            .allowsHitTesting(false)
                    }
                }
        }
        .padding(8)
        .frame(height: 132)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: V2ComponentTokens.slotRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: V2ComponentTokens.slotRadius, style: .continuous)
                .stroke(colors.border, lineWidth: 1)
        )
    }

    // MARK: - Non-Slot Mode (Barang / Kemasan / Segel LCL / ID PJ / Barcon)

    private var nonSlotFormSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(activeStepLabel)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(colors.ink)
                Spacer()
                Button {
                    showGallerySheet = true
                } label: {
                    Label("Galeri", systemImage: "photo")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(colors.secondary)
                }
                .buttonStyle(.plain)
            }

            if mode == .barang || mode == .kemasan || mode == .barcon {
                // Urutan PL Stepper
                HStack(spacing: 8) {
                    Text("Urutan PL / Seri")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(colors.inkMuted)
                    Spacer()
                    Button {
                        let cur = Int(urutanPl) ?? 1
                        urutanPl = "\(max(1, cur - 1))"
                    } label: {
                        Image(systemName: "minus")
                            .frame(width: 34, height: 34)
                            .background(colors.surfaceContainer)
                            .foregroundStyle(colors.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)

                    TextField("1", text: $urutanPl)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .frame(width: 60, height: 34)
                        .background(colors.surfaceContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(urutanPl.trimmingCharacters(in: .whitespaces).isEmpty ? colors.dangerSolid : colors.secondary, lineWidth: 1.2)
                        )

                    Button {
                        let cur = Int(urutanPl) ?? 0
                        urutanPl = "\(cur + 1)"
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 34, height: 34)
                            .background(colors.surfaceContainer)
                            .foregroundStyle(colors.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    inputField("Jml / Satuan Barang", text: $satuanBarang)
                    inputField("Jml / Jenis Kemasan", text: $jumlahJenisKemasan)
                }

                inputField("Uraian Barang", text: $uraianBarang)

                HStack(spacing: 8) {
                    if !negaraOptions.isEmpty {
                        pickerRow("Negara Asal", selection: $negaraAsal, options: negaraOptions)
                    } else {
                        inputField("Negara Asal", text: $negaraAsal)
                    }
                    inputField("Spesifikasi", text: $spesifikasi)
                }
            }

            inputField("Keterangan Lain", text: $keteranganLain)

            Toggle("Watermark WIB & GPS", isOn: $watermarkEnabled)
                .font(.system(size: 12, weight: .semibold))
                .tint(colors.secondary)
        }
        .padding(12)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))
    }

    private func inputField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11.5, weight: .bold)).foregroundStyle(colors.inkMuted)
            TextField(title, text: text)
                .font(.system(size: 13))
                .padding(9)
                .background(colors.surfaceContainer)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }

    private func pickerRow(_ title: String, selection: Binding<String>, options: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11.5, weight: .bold)).foregroundStyle(colors.inkMuted)
            Menu {
                ForEach(options, id: \.self) { opt in
                    Button(opt) { selection.wrappedValue = opt }
                }
            } label: {
                HStack {
                    Text(selection.wrappedValue.isEmpty ? "Pilih..." : selection.wrappedValue)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(selection.wrappedValue.isEmpty ? colors.inkMuted : colors.ink)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 11)).foregroundStyle(colors.inkMuted)
                }
                .padding(9)
                .background(colors.surfaceContainer)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Actions & Multi-Step Draft Persistence

    private func launchCamera() {
        Task {
            let ok = await CameraPermissionHelper.ensureCameraAccess()
            if ok {
                showCameraCover = true
            } else {
                app.showToast("Izin kamera diperlukan. Buka Pengaturan atau pilih Galeri.")
                showGallerySheet = true
            }
        }
    }

    private func handleCapturedImage(_ img: UIImage) {
        let step = activeStepLabel
        let lokasi = app.locationManager.coordinateText
        let waktu = SiapCrypto.currentExifTimestamp()
        CameraThermalGuard.serialPhotoQueue.async {
            guard let jpeg = ImageWatermarkProcessor.process(
                image: img,
                watermark: watermarkEnabled,
                noPib: pib.noPib,
                nokon: isLcl ? "LCL" : nokon,
                stepLabel: step,
                lokasi: lokasi
            ),
            let savedPath = CaptureDraftStore.shared.saveDraftImage(jpeg) else { return }

            let photo = CaptureDraftPhoto(
                filePath: savedPath,
                latLong: lokasi,
                waktuFoto: waktu,
                fileSizeBytes: "\(jpeg.count)"
            )
            DispatchQueue.main.async {
                var list = stepDraftPhotos[step] ?? []
                list.append(photo)
                stepDraftPhotos[step] = list
                persistDrafts()
            }
        }
    }

    private func removeDraftPhoto(_ photo: CaptureDraftPhoto) {
        let step = activeStepLabel
        stepDraftPhotos[step]?.removeAll { $0.id == photo.id }
        try? FileManager.default.removeItem(atPath: photo.filePath)
        persistDrafts()
    }

    private func persistDrafts() {
        var steps: [CaptureStepDraft] = []
        for (label, photos) in stepDraftPhotos where !photos.isEmpty {
            steps.append(CaptureStepDraft(
                stepLabel: label,
                urutanPl: urutanPl,
                keteranganLain: keteranganLain,
                dapatLorongSelection: dapatLorong,
                alasanTidakLorong: alasanTidakLorong,
                teknikPeriksa: teknikPeriksa,
                jumlahJenisKemasan: jumlahJenisKemasan,
                uraianBarang: uraianBarang,
                satuanBarang: satuanBarang,
                negaraAsal: negaraAsal,
                spesifikasi: spesifikasi,
                photos: photos
            ))
        }
        if steps.isEmpty {
            CaptureDraftStore.shared.clear()
        } else {
            CaptureDraftStore.shared.save(CaptureDraftBundle(
                kodeTiket: pib.kodeTiket,
                nokon: nokon,
                savedAtMillis: Int64(Date().timeIntervalSince1970 * 1000),
                stepDrafts: steps
            ))
        }
    }

    private func restoreDraftIfMatching() {
        guard let bundle = CaptureDraftStore.shared.load(),
              bundle.kodeTiket == pib.kodeTiket,
              bundle.nokon == nokon else { return }
        var map: [String: [CaptureDraftPhoto]] = [:]
        for s in bundle.stepDrafts {
            if !s.photos.isEmpty {
                map[s.stepLabel] = s.photos
            }
            if !s.keteranganLain.isEmpty { keteranganLain = s.keteranganLain }
            if !s.uraianBarang.isEmpty { uraianBarang = s.uraianBarang }
            if !s.urutanPl.isEmpty { urutanPl = s.urutanPl }
        }
        stepDraftPhotos = map
    }

    private func advanceToNextRemainingDraftStep() {
        let remaining = stepDraftPhotos.filter { !$0.value.isEmpty }
        guard let first = remaining.first else {
            CaptureDraftStore.shared.clear()
            onDone()
            return
        }
        let otherCount = max(0, remaining.count - 1)
        if let slot = ContainerPhotoSlotSpec.fclSlots.first(where: { $0.stepLabel == first.key }) {
            mode = .kontainer
            selectedSlot = slot
        } else if first.key == "Foto Barang" {
            mode = .barang
        } else if first.key == "Foto Kemasan Barang" {
            mode = .kemasan
        } else if first.key == "ID Card PJ" {
            mode = .idPj
        } else if first.key == "Foto Barang Contoh" {
            mode = .barcon
        }
        let extra = otherCount > 0 ? " (+\(otherCount) jenis lain)" : ""
        app.showToast("Masih ada \(first.value.count) foto tersisa di \(first.key)\(extra). Silakan Unggah atau Simpan Offline.")
    }

    private func saveCurrentStepOffline() {
        let photos = currentStepPhotos
        guard !photos.isEmpty else { return }
        var saved = 0
        for p in photos {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: p.filePath)),
               OfflinePhotoStore.shared.savePhoto(
                jpegData: data,
                kodeTiket: pib.kodeTiket,
                noPib: pib.noPib,
                nokon: isLcl ? "LCL" : nokon,
                isLcl: isLcl,
                stepCode: activeStepCode,
                stepLabel: activeStepLabel,
                latLong: p.latLong,
                waktuFoto: p.waktuFoto,
                urutanPl: (mode == .barang || mode == .kemasan || mode == .barcon) ? urutanPl : "",
                uraianBarang: uraianBarang,
                jumlahJenisKemasan: jumlahJenisKemasan,
                satuanBarang: satuanBarang,
                negaraAsal: negaraAsal,
                spesifikasi: spesifikasi,
                keteranganLain: keteranganLain,
                dapatLorong: dapatLorong,
                alasanTidakLorong: alasanTidakLorong,
                teknikPeriksa: teknikPeriksa
               ) != nil {
                saved += 1
                try? FileManager.default.removeItem(atPath: p.filePath)
            }
        }
        stepDraftPhotos.removeValue(forKey: activeStepLabel)
        persistDrafts()
        app.showToast("\(saved) foto disimpan Offline")
        advanceToNextRemainingDraftStep()
    }

    private func uploadCurrentStepOnline() async {
        let photos = currentStepPhotos
        guard !photos.isEmpty else { return }
        isUploading = true
        defer { isUploading = false }

        let pelLorongCode = (mode == .kontainer && selectedSlot.stepCode == "7")
            ? (dapatLorong == "Tidak" ? "0" : "1")
            : "0"

        var uploaded = 0
        var remaining: [CaptureDraftPhoto] = []
        for p in photos {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: p.filePath)) else { continue }
            do {
                let seri = (mode == .barang || mode == .kemasan || mode == .barcon) ? urutanPl : ""
                let remoteFilename = SiapCrypto.buildInspectionFileName(
                    kodeTiket: pib.kodeTiket,
                    isLcl: isLcl,
                    nokon: nokon,
                    waktuFoto: p.waktuFoto,
                    stepLabel: activeStepLabel,
                    stepCode: activeStepCode,
                    urutanBarang: seri
                )
                let remoteDir = SiapCrypto.currentMonthYear()
                _ = try await SiapFtpClient.shared.upload(remoteDir: remoteDir, remoteFilename: remoteFilename, data: data)
                _ = try await SiapApiClient.shared.insertImage(
                    isLcl: isLcl,
                    kodeTiket: pib.kodeTiket,
                    nokon: nokon,
                    urlImage: "\(remoteDir)/\(remoteFilename)",
                    stepLabel: activeStepLabel,
                    seriBarang: seri,
                    ketSeriBarang: keteranganLain,
                    lokasi: p.latLong,
                    ukuran: "\(data.count)",
                    waktuFoto: p.waktuFoto,
                    uraianBarang: uraianBarang,
                    jumlahJenisKemasan: jumlahJenisKemasan,
                    pelLorong: pelLorongCode,
                    alasanLorong: alasanTidakLorong.isEmpty ? "-" : alasanTidakLorong,
                    teknikPeriksa: teknikPeriksa.isEmpty ? "-" : teknikPeriksa,
                    satuanBarang: satuanBarang,
                    negaraAsal: negaraAsal,
                    spesifikasi: spesifikasi
                )
                uploaded += 1
                try? FileManager.default.removeItem(atPath: p.filePath)
            } catch {
                remaining.append(p)
            }
        }

        if remaining.isEmpty {
            stepDraftPhotos.removeValue(forKey: activeStepLabel)
        } else {
            stepDraftPhotos[activeStepLabel] = remaining
        }
        persistDrafts()

        if let imgs = try? await SiapApiClient.shared.fetchImages(kodeTiket: pib.kodeTiket, nokon: isLcl ? "" : nokon) {
            onlineImages = imgs
            app.onlinePhotoCounts["\(pib.kodeTiket)_\(nokon)"] = imgs.count
        }

        if remaining.isEmpty {
            app.showToast("\(uploaded) foto \(activeStepLabel) berhasil diunggah")
            advanceToNextRemainingDraftStep()
        } else {
            app.showToast("\(uploaded) terunggah, \(remaining.count) gagal (tersimpan di draft)")
        }
    }

    private func loadSupportingData() async {
        async let imgsTask = SiapApiClient.shared.fetchImages(kodeTiket: pib.kodeTiket, nokon: isLcl ? "" : nokon)
        async let alasanTask = SiapApiClient.shared.fetchAlasanTidakLorong()
        async let teknikTask = SiapApiClient.shared.fetchTeknikPeriksa()
        async let negaraTask = SiapApiClient.shared.fetchNegaraAsal()

        if let imgs = try? await imgsTask { onlineImages = imgs }
        alasanOptions = await alasanTask
        teknikOptions = await teknikTask
        negaraOptions = await negaraTask
    }
}
