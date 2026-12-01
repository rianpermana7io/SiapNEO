import SwiftUI
import UIKit

// MARK: - Native BAP Form Screen (1:1 Port of Android BapFormScreenKt.java)

struct BapFormScreenView: View {
    @EnvironmentObject var app: AppState
    let colors: SiapColors

    @State private var showConfirmSave = false
    @State private var showConfirmClose = false
    @State private var isDataDokumenExpanded = false

    private var saveButtonRed: Color {
        colors.isDark ? Color(hex: 0xDA3226) : Color(hex: 0xB7281C)
    }

    var body: some View {
        ZStack(alignment: .top) {
            colors.backdrop.ignoresSafeArea()

            if let state = app.bapFormState {
                let form = state.form
                let grouped = BapFormSections.group(form.fields)
                let hasPihak = grouped.contains(where: { $0.section == .pihak })

                VStack(spacing: 0) {
                    // V2 Flat Tonal Top Header Bar + Photo Count Chip
                    headerBar(state: state)

                    // Scrollable Form Body
                    ScrollView {
                        VStack(spacing: 10) {
                            if let draft = state.draft {
                                BapDraftOfferCard(
                                    savedAtMillis: draft.savedAtMillis,
                                    count: draft.values.count,
                                    colors: colors,
                                    onApply: { app.applyBapDraft() },
                                    onDiscard: { app.discardBapDraft() }
                                )
                            }

                            // V2 Collapsible 1-Line Data Dokumen Strip
                            collapsibleDataDokumenStrip(state: state)

                            // Dynamic Sections (1...N)
                            ForEach(Array(grouped.enumerated()), id: \.element.id) { idx, group in
                                BapFormSectionCard(
                                    number: idx + 1,
                                    title: group.section.title,
                                    subtitle: group.section.subtitle,
                                    colors: colors
                                ) {
                                    sectionFieldsContent(group: group, state: state)
                                }
                            }

                            // Fallback Tanda Tangan section if PIHAK section wasn't present
                            if !hasPihak {
                                BapFormSectionCard(
                                    number: grouped.count + 1,
                                    title: "Tanda Tangan",
                                    subtitle: "Ditampilkan dari SIAP 3.0",
                                    colors: colors
                                ) {
                                    BapSignatureSectionView(form: form, colors: colors)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .padding(.bottom, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)

                    // Sticky Bottom Bar (Batal | Selesai & Simpan BAP)
                    bottomActionBar(state: state)
                }
            }

            // Toast overlay inside fullScreenCover so validation & server feedback are always visible
            if let msg = app.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(SiapColors.brandAmber)
                    Text(msg)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Color(hex: 0x0F2638).opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(SiapColors.brandAmber.opacity(0.45), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: Color.black.opacity(0.35), radius: 10, y: 5)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(250)
            }

            // Save Confirmation Modal (Exact port of Android ConfirmDialog)
            if showConfirmSave {
                BapConfirmDialogOverlay(
                    title: "Anda yakin ingin menyimpan data BAP ?",
                    message: "Putusan tidak dapat dibatalkan!",
                    confirmTitle: "Ya, lanjutkan!",
                    confirmColor: saveButtonRed,
                    colors: colors,
                    onCancel: { showConfirmSave = false },
                    onConfirm: {
                        showConfirmSave = false
                        Task { await app.submitBapForm() }
                    }
                )
                .zIndex(300)
            }

            // Close Confirmation Modal (Exact port of Android ConfirmDialog)
            if showConfirmClose {
                BapConfirmDialogOverlay(
                    title: "Tutup formulir BAP?",
                    message: "Isian yang belum disimpan akan hilang.",
                    confirmTitle: "Tutup",
                    confirmColor: colors.danger,
                    colors: colors,
                    onCancel: { showConfirmClose = false },
                    onConfirm: {
                        showConfirmClose = false
                        app.closeBapBuilder()
                    }
                )
                .zIndex(300)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.toastMessage)
        .interactiveDismissDisabled(true)
    }

    // MARK: - V2 Flat Tonal Header Bar + Photo Count Chip

    @ViewBuilder
    private func headerBar(state: BapFormUiState) -> some View {
        let titleText = state.form.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Input BAP" : state.form.title
        V2TonalTopBar(
            title: titleText,
            subtitle: "PIB \(state.item.noPib)",
            colors: colors,
            onBack: {
                guard !state.isSubmitting else { return }
                showConfirmClose = true
            },
            trailing: {
                if let count = state.photoCount {
                    if count == 0 {
                        V2StatusChip(text: "0 Foto • Tambah dulu", tone: .siap, colors: colors)
                    } else {
                        V2StatusChip(text: "✓ \(count) Foto", tone: .proses, colors: colors)
                    }
                } else {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(colors.textSecondary)
                        Text("Cek foto...")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(colors.textSecondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(colors.surfaceElevated)
                    .clipShape(Capsule())
                }
            }
        )
    }

    // MARK: - V2 Collapsible 1-Line Data Dokumen Summary Strip

    @ViewBuilder
    private func collapsibleDataDokumenStrip(state: BapFormUiState) -> some View {
        let rawNoPib = (state.values["nomor_pib"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let noPib = rawNoPib.isEmpty ? state.item.noPib : rawNoPib
        let rawTglPib = (state.values["tanggal_pib"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let tglPib = PibDateFormat.displayPibDate(rawTglPib.isEmpty ? state.item.tglPib : rawTglPib)
        let rawImp = (state.values["nama_importir"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let importir = rawImp.isEmpty ? state.item.importir : rawImp

        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isDataDokumenExpanded.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(colors.primaryAction)
                    Text("PIB \(noPib) · \(tglPib) · \(importir)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: isDataDokumenExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(colors.textSecondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(colors.surfaceElevated)
            }
            .buttonStyle(.plain)

            if isDataDokumenExpanded {
                Divider().overlay(colors.cardBorder)
                dataDokumenContent(state: state)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.surface)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(colors.cardBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    // MARK: - Section 1: Data Dokumen

    @ViewBuilder
    private func dataDokumenContent(state: BapFormUiState) -> some View {
        let rawNoPib = (state.values["nomor_pib"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let noPib = rawNoPib.isEmpty ? state.item.noPib : rawNoPib
        let rawTglPib = (state.values["tanggal_pib"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let tglPib = rawTglPib.isEmpty ? state.item.tglPib : rawTglPib
        let rawImp = (state.values["nama_importir"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let importir = rawImp.isEmpty ? state.item.importir : rawImp

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 0) {
                    Text("No PIB")
                        .font(.system(size: 11.5))
                        .foregroundStyle(colors.textSecondary)
                        .frame(width: 55, alignment: .leading)
                    Text(": \(noPib)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 0) {
                    Text("Tgl")
                        .font(.system(size: 11.5))
                        .foregroundStyle(colors.textSecondary)
                        .frame(width: 30, alignment: .leading)
                    Text(": \(tglPib)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(colors.textPrimary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            BapInfoLineView(label: "Importir", value: importir, colors: colors)

            ForEach(state.form.displayInfo) { info in
                BapInfoLineView(label: info.label, value: info.value, colors: colors)
            }
        }
    }

    // MARK: - Dynamic Section Content (Exact port of BapFormScreen$5$1$2$3$1)

    @ViewBuilder
    private func sectionFieldsContent(group: BapFormSectionGroup, state: BapFormUiState) -> some View {
        let regularFields = group.fields.filter { BapFormSections.conditionalOf($0) == nil }
        let conditionalOrder: [BapFormConditional] = [.barcon, .pendampingan]
        let conditionalMap: [BapFormConditional: [BapFormField]] = Dictionary(
            grouping: group.fields.filter { BapFormSections.conditionalOf($0) != nil },
            by: { BapFormSections.conditionalOf($0)! }
        )

        VStack(alignment: .leading, spacing: 10) {
            if group.section == .kondisi {
                let gridNames: Set<String> = ["ada_importir", "ada_barang", "ada_buruh", "ada_peralatan"]
                let kendalaField = regularFields.first(where: { $0.name == "kendala" })
                let keteranganField = regularFields.first(where: { $0.name == "keterangan" })
                let gridFields = regularFields.filter { gridNames.contains($0.name) }
                let otherFields = regularFields.filter {
                    !gridNames.contains($0.name) && $0.name != "kendala" && $0.name != "keterangan"
                }

                if let kf = kendalaField {
                    fieldView(for: kf, state: state)
                }
                if !gridFields.isEmpty {
                    BapKondisiGridView(
                        fields: gridFields,
                        values: state.values,
                        enabled: !state.isSubmitting,
                        colors: colors,
                        onValueChange: { name, val in app.updateBapValue(name: name, value: val) }
                    )
                }
                ForEach(otherFields) { f in
                    fieldView(for: f, state: state)
                }
                if let ket = keteranganField {
                    fieldView(for: ket, state: state)
                }
            } else {
                ForEach(regularFields) { f in
                    fieldView(for: f, state: state)
                    if f.name == "nama_pengurus" {
                        BapSignatureSectionView(form: state.form, colors: colors)
                            .padding(.top, 4)
                    }
                }
            }

            // Conditional Detail Boxes (Barcon & Pendampingan)
            ForEach(conditionalOrder, id: \.self) { cond in
                if let boxFields = conditionalMap[cond], !boxFields.isEmpty {
                    let isVisible = (state.values[cond.parent] ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .caseInsensitiveCompare("YA") == .orderedSame
                    if isVisible {
                        BapConditionalBoxView(
                            title: cond.title,
                            note: cond.note,
                            colors: colors
                        ) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(boxFields) { bf in
                                    fieldView(for: bf, state: state)
                                }
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: state.values["barcon"])
        .animation(.easeInOut(duration: 0.2), value: state.values["pendampingan"])
    }

    @ViewBuilder
    private func fieldView(for field: BapFormField, state: BapFormUiState) -> some View {
        let currentValue = state.values[field.name] ?? field.value
        BapFieldInputView(
            field: field,
            value: currentValue,
            form: state.form,
            photoItemNumbers: state.photoItemNumbers,
            enabled: !state.isSubmitting,
            colors: colors,
            onChange: { newVal in
                app.updateBapValue(name: field.name, value: newVal)
            }
        )
    }

    // MARK: - Bottom Action Bar

    @ViewBuilder
    private func bottomActionBar(state: BapFormUiState) -> some View {
        let canSave = !state.isSubmitting && (state.photoCount == nil || state.photoCount != 0)

        HStack(spacing: 10) {
            // Batal (weight 1.0)
            Button {
                guard !state.isSubmitting else { return }
                showConfirmClose = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                    Text("Batal")
                        .font(.system(size: 13.5, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(colors.surface)
                .foregroundStyle(colors.textPrimary)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(colors.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(state.isSubmitting)
            .frame(maxWidth: 118)

            // Selesai & Simpan BAP (weight 1.6)
            Button {
                guard canSave else { return }
                let gen = UIImpactFeedbackGenerator(style: .medium)
                gen.impactOccurred()
                showConfirmSave = true
            } label: {
                HStack(spacing: 6) {
                    if state.isSubmitting {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.85)
                        Text("Menyimpan...")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 15, weight: .bold))
                        Text("Selesai & Simpan BAP")
                            .font(.system(size: 13.5, weight: .bold))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(canSave ? saveButtonRed : colors.surfaceElevated)
                .foregroundStyle(canSave ? .white : colors.textHint)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(canSave ? saveButtonRed : colors.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 8)
        .background(
            colors.surface
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            Rectangle().fill(colors.divider).frame(height: 0.75)
        }
    }
}

// MARK: - Collapsible Numbered Form Section Card

private struct BapFormSectionCard<Content: View>: View {
    let number: Int
    let title: String
    let subtitle: String
    let colors: SiapColors
    @ViewBuilder let content: () -> Content

    @State private var isExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text("\(number)")
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(colors.onPrimaryAction)
                        .frame(width: 20, height: 20)
                        .background(colors.primaryAction)
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(colors.textPrimary)
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(colors.textSecondary)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textSecondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(colors.surfaceElevated)
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().overlay(colors.cardBorder)
                VStack(alignment: .leading, spacing: 8) {
                    content()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.surface)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(colors.cardBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

// MARK: - Info Line (Section 1: Data Dokumen)

private struct BapInfoLineView: View {
    let label: String
    let value: String
    let colors: SiapColors

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(colors.textSecondary)
                .frame(width: 90, alignment: .leading)
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            Text(": \(cleaned.isEmpty ? "-" : cleaned)")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(colors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 1)
    }
}

// MARK: - Draft Offer Card (Exact port of Android DraftOfferCard)

private struct BapDraftOfferCard: View {
    let savedAtMillis: Int64
    let count: Int
    let colors: SiapColors
    let onApply: () -> Void
    let onDiscard: () -> Void

    private var formattedTime: String {
        let date = Date(timeIntervalSince1970: Double(savedAtMillis) / 1000.0)
        var cal = Calendar.current
        if let jkt = TimeZone(identifier: "Asia/Jakarta") {
            cal.timeZone = jkt
        }
        let isToday = cal.isDateInToday(date)
        let df = DateFormatter()
        df.locale = Locale(identifier: "id_ID")
        df.timeZone = TimeZone(identifier: "Asia/Jakarta")
        df.dateFormat = isToday ? "HH.mm" : "d MMM, HH.mm"
        return df.string(from: date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ada draf isian yang belum disimpan")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(colors.textPrimary)

            Text("\(count) isian, tersimpan otomatis pukul \(formattedTime).")
                .font(.system(size: 13.5))
                .foregroundStyle(colors.textSecondary)

            HStack(spacing: 10) {
                Button(action: onDiscard) {
                    HStack(spacing: 5) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                        Text("Abaikan")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(colors.surface)
                    .foregroundStyle(colors.textPrimary)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(colors.cardBorder, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                Button(action: onApply) {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 12, weight: .bold))
                        Text("Lanjutkan draf")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(colors.primaryAction)
                    .foregroundStyle(colors.onPrimaryAction)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.surfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(colors.primaryAction.opacity(0.5), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

// MARK: - 2x2 Kondisi Grid (ada_importir, ada_barang, ada_buruh, ada_peralatan)

private struct BapKondisiGridView: View {
    let fields: [BapFormField]
    let values: [String: String]
    let enabled: Bool
    let colors: SiapColors
    let onValueChange: (String, String) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private func shortTitle(for field: BapFormField) -> String {
        switch field.name {
        case "ada_importir": return "Importir"
        case "ada_barang": return "Barang"
        case "ada_buruh": return "Buruh"
        case "ada_peralatan": return "Alat"
        default: return field.label
        }
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(fields) { f in
                BapKondisiItemView(
                    title: shortTitle(for: f),
                    field: f,
                    value: values[f.name] ?? f.value,
                    enabled: enabled,
                    colors: colors,
                    onChange: { newVal in onValueChange(f.name, newVal) }
                )
            }
        }
    }
}

private struct BapKondisiItemView: View {
    let title: String
    let field: BapFormField
    let value: String
    let enabled: Bool
    let colors: SiapColors
    let onChange: (String) -> Void

    private var positiveOption: BapFormOption? {
        field.options.first(where: {
            $0.value.range(of: "Ada", options: .caseInsensitive) != nil
            || $0.value.range(of: "Siap", options: .caseInsensitive) != nil
        }) ?? field.options.first
    }

    private var negativeOption: BapFormOption? {
        field.options.first(where: {
            $0.value.range(of: "Tidak", options: .caseInsensitive) != nil
        }) ?? (field.options.count > 1 ? field.options[1] : nil)
    }

    var body: some View {
        let posOpt = positiveOption
        let negOpt = negativeOption
        let isPos = posOpt != nil && value == posOpt?.value
        let isNeg = negOpt != nil && value == negOpt?.value

        let negBg: Color = isNeg
            ? (colors.isDark ? Color(hex: 0x7F1D1D) : Color(hex: 0xFEE2E2))
            : colors.surface
        let negBorder: Color = isNeg
            ? (colors.isDark ? Color(hex: 0xF87171) : Color(hex: 0xDA3226))
            : colors.cardBorder
        let negFg: Color = isNeg
            ? (colors.isDark ? Color(hex: 0xFCA5A5) : Color(hex: 0x991B1B))
            : colors.textPrimary

        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(colors.textPrimary)
                .lineLimit(1)

            HStack(spacing: 5) {
                Button {
                    guard enabled, let opt = posOpt else { return }
                    onChange(opt.value)
                } label: {
                    Text("✅ Ada")
                        .font(.system(size: 11, weight: isPos ? .bold : .medium))
                        .foregroundStyle(isPos ? colors.onPrimaryAction : colors.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(isPos ? colors.primaryAction : colors.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(isPos ? colors.primaryAction : colors.cardBorder, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!enabled)

                Button {
                    guard enabled, let opt = negOpt else { return }
                    onChange(opt.value)
                } label: {
                    Text("❌ Tidak")
                        .font(.system(size: 11, weight: isNeg ? .bold : .medium))
                        .foregroundStyle(negFg)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(negBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(negBorder, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
            }
        }
        .padding(7)
        .background(colors.surfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(colors.cardBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - Conditional Detail Box (Barcon & Pendampingan)

private struct BapConditionalBoxView<Content: View>: View {
    let title: String
    let note: String
    let colors: SiapColors
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(colors.secondary)
                .frame(width: 5)

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(colors.secondary)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(colors.secondary)
                        Text(note)
                            .font(.system(size: 12))
                            .foregroundStyle(colors.textSecondary)
                    }
                }

                content()
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(colors.surfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(colors.secondary.opacity(0.5), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Signature Preview Section (TTD PJ & TTD Pemeriksa)

private struct BapSignatureSectionView: View {
    let form: BapWebForm
    let colors: SiapColors

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BapSignatureCardView(
                title: "Tanda Tangan PJ (Pengurus)",
                imageBytes: form.ttdPjBytes,
                missingNotice: "Belum diinput (isi lewat tombol TTD)",
                colors: colors
            )
            BapSignatureCardView(
                title: "Tanda Tangan Pemeriksa",
                imageBytes: form.ttdPpfBytes,
                missingNotice: "Belum tersedia (unggah di Akun)",
                colors: colors
            )
        }
    }
}

private struct BapSignatureCardView: View {
    let title: String
    let imageBytes: Data?
    let missingNotice: String
    let colors: SiapColors

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "signature")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(colors.primaryAction)
                Text(title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(colors.textPrimary)
            }

            if let data = imageBytes, let uiImg = UIImage(data: data) {
                ZStack {
                    Color.white
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 92)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(colors.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            } else {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(colors.secondary)
                        .padding(.top, 1)
                    Text(missingNotice)
                        .font(.system(size: 12))
                        .foregroundStyle(colors.textSecondary)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(colors.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
    }
}

// MARK: - Field Input (TEXT, TEXTAREA, SELECT, MULTISELECT)

private struct BapFieldInputView: View {
    let field: BapFormField
    let value: String
    let form: BapWebForm
    let photoItemNumbers: [String]
    let enabled: Bool
    let colors: SiapColors
    let onChange: (String) -> Void

    @State private var showPickerSheet = false
    @State private var multiSearchQuery = ""
    @State private var showAllServerItems = false

    private var isNumericField: Bool {
        field.name == "jumlah_barcon"
    }

    var body: some View {
        if field.type == .hidden {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(field.label)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(colors.textPrimary)

                switch field.type {
                case .hidden:
                    EmptyView()

                case .text:
                    TextField(
                        field.placeholder.isEmpty ? "Masukkan \(field.label)" : field.placeholder,
                        text: Binding(
                            get: { value },
                            set: { onChange($0) }
                        )
                    )
                    .keyboardType(isNumericField ? .numberPad : .default)
                    .font(.system(size: 13.5))
                    .foregroundStyle(colors.textPrimary)
                    .disabled(!enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(colors.surfaceElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(colors.cardBorder, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                case .textarea:
                    TextField(
                        field.placeholder.isEmpty ? "Tulis \(field.label.lowercased())..." : field.placeholder,
                        text: Binding(
                            get: { value },
                            set: { onChange($0) }
                        ),
                        axis: .vertical
                    )
                    .lineLimit(3...6)
                    .font(.system(size: 13.5))
                    .foregroundStyle(colors.textPrimary)
                    .disabled(!enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(colors.surfaceElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(colors.cardBorder, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                case .select:
                    selectInputView

                case .multiselect:
                    multiselectInputView
                }
            }
        }
    }

    @ViewBuilder
    private var selectInputView: some View {
        let opts = field.options
        let useInlinePills = opts.count >= 2 && opts.count <= 3 && opts.allSatisfy { $0.label.count <= 26 }

        if useInlinePills {
            HStack(spacing: 8) {
                ForEach(opts) { opt in
                    let isSelected = value == opt.value
                    Button {
                        guard enabled else { return }
                        onChange(opt.value)
                    } label: {
                        Text(opt.label)
                            .font(.system(size: 12.5, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? colors.onPrimaryAction : colors.textPrimary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(isSelected ? colors.primaryAction : colors.surface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isSelected ? colors.primaryAction : colors.cardBorder, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!enabled)
                }
            }
        } else {
            let currentLabel = opts.first(where: { $0.value == value })?.label
                ?? (value.isEmpty ? "Pilih \(field.label)" : value)

            Button {
                guard enabled else { return }
                showPickerSheet = true
            } label: {
                HStack(spacing: 8) {
                    Text(currentLabel)
                        .font(.system(size: 13.5, weight: value.isEmpty ? .regular : .semibold))
                        .foregroundStyle(value.isEmpty ? colors.textHint : colors.textPrimary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(colors.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .sheet(isPresented: $showPickerSheet) {
                BapOptionPickerSheet(
                    title: field.label,
                    options: opts,
                    selectedValue: value,
                    colors: colors,
                    onSelect: { chosen in
                        onChange(chosen)
                        showPickerSheet = false
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var multiselectInputView: some View {
        let photoOptions = BapFormParser.itemOptionsFromPhotos(
            seriNumbers: photoItemNumbers,
            server: form.noplOptions
        )
        let serverOrFieldOptions = form.noplOptions.isEmpty ? field.options : form.noplOptions
        let baseOptions: [BapFormOption] = {
            if !photoOptions.isEmpty && !showAllServerItems {
                return photoOptions
            }
            if !serverOrFieldOptions.isEmpty {
                return serverOrFieldOptions
            }
            return photoOptions
        }()

        let selectedSet = Set(BapWebForm.splitMulti(value))
        let trimmedQuery = multiSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let shownOptions = trimmedQuery.isEmpty
            ? baseOptions
            : baseOptions.filter {
                $0.label.localizedCaseInsensitiveContains(trimmedQuery)
                || $0.value.localizedCaseInsensitiveContains(trimmedQuery)
            }

        VStack(alignment: .leading, spacing: 8) {
            if !photoOptions.isEmpty && serverOrFieldOptions.count > photoOptions.count {
                HStack(spacing: 6) {
                    Button {
                        showAllServerItems = false
                    } label: {
                        Text("Dari foto (\(photoOptions.count))")
                            .font(.system(size: 11.5, weight: .bold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(!showAllServerItems ? colors.primaryAction : colors.surface)
                            .foregroundStyle(!showAllServerItems ? colors.onPrimaryAction : colors.textSecondary)
                            .overlay(
                                Capsule().stroke(colors.cardBorder, lineWidth: !showAllServerItems ? 0 : 1)
                            )
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showAllServerItems = true
                    } label: {
                        Text("Semua item (\(serverOrFieldOptions.count))")
                            .font(.system(size: 11.5, weight: .bold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(showAllServerItems ? colors.primaryAction : colors.surface)
                            .foregroundStyle(showAllServerItems ? colors.onPrimaryAction : colors.textSecondary)
                            .overlay(
                                Capsule().stroke(colors.cardBorder, lineWidth: showAllServerItems ? 0 : 1)
                            )
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if baseOptions.count > 8 {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5))
                        .foregroundStyle(colors.textHint)
                    TextField("Cari nomor item...", text: $multiSearchQuery)
                        .font(.system(size: 13))
                        .foregroundStyle(colors.textPrimary)
                        .autocorrectionDisabled()
                    if !multiSearchQuery.isEmpty {
                        Button { multiSearchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(colors.textHint)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(colors.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(colors.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if shownOptions.isEmpty {
                Text(baseOptions.isEmpty
                     ? "Belum ada item barang tersedia dari foto pemeriksaan maupun server SIAP 3.0."
                     : "Item \"\(trimmedQuery)\" tidak ditemukan.")
                    .font(.system(size: 12))
                    .foregroundStyle(colors.textSecondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else {
                BapFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(shownOptions) { opt in
                        let isSelected = selectedSet.contains(opt.value)
                        Button {
                            guard enabled else { return }
                            var nextSet = selectedSet
                            if isSelected {
                                nextSet.remove(opt.value)
                            } else {
                                nextSet.insert(opt.value)
                            }
                            let allOrdered = (baseOptions + serverOrFieldOptions).map(\.value)
                            var seen = Set<String>()
                            var orderedSelected: [String] = []
                            for v in allOrdered where nextSet.contains(v) && seen.insert(v).inserted {
                                orderedSelected.append(v)
                            }
                            for v in nextSet where seen.insert(v).inserted {
                                orderedSelected.append(v)
                            }
                            onChange(BapWebForm.joinMulti(orderedSelected))
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(isSelected ? colors.onPrimaryAction : colors.primaryAction)
                                Text(displayChipLabel(opt.label))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(isSelected ? colors.onPrimaryAction : colors.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .frame(minHeight: 40)
                            .background(isSelected ? colors.primaryAction : colors.surface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isSelected ? colors.primaryAction : colors.cardBorder, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!enabled)
                    }
                }
            }

            if !selectedSet.isEmpty {
                Text("\(selectedSet.count) item dipilih")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(colors.primaryAction)
            }
        }
    }

    private func displayChipLabel(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = t.lowercased()
        if low.hasPrefix("no ") || low.hasPrefix("no.") || low.hasPrefix("item ") {
            return t
        }
        return "No \(t)"
    }
}

// MARK: - Option Picker Sheet (for long SELECT dropdowns)

private struct BapOptionPickerSheet: View {
    let title: String
    let options: [BapFormOption]
    let selectedValue: String
    let colors: SiapColors
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [BapFormOption] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return options }
        return options.filter {
            $0.label.localizedCaseInsensitiveContains(q) || $0.value.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if options.count > 6 {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(colors.textHint)
                        TextField("Cari pilihan...", text: $query)
                            .font(.system(size: 14))
                            .foregroundStyle(colors.textPrimary)
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(colors.textHint)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .background(colors.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                List(filtered) { opt in
                    let isSelected = opt.value == selectedValue
                    Button {
                        onSelect(opt.value)
                    } label: {
                        HStack(spacing: 10) {
                            Text(opt.label)
                                .font(.system(size: 14, weight: isSelected ? .bold : .regular))
                                .foregroundStyle(isSelected ? colors.primaryAction : colors.textPrimary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(colors.primaryAction)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(colors.surface)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(colors.backdrop)
            }
            .background(colors.backdrop.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Confirmation Dialog Overlay (Exact port of Android ConfirmDialog)

private struct BapConfirmDialogOverlay: View {
    let title: String
    let message: String
    let confirmTitle: String
    let confirmColor: Color
    let colors: SiapColors
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)

            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(colors.warning)

                Text(title)
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundStyle(colors.textPrimary)

                Text(message)
                    .font(.system(size: 13.5))
                    .foregroundStyle(colors.textSecondary)

                Divider()
                    .overlay(colors.cardBorder)
                    .padding(.vertical, 4)

                HStack(spacing: 10) {
                    Button(action: onCancel) {
                        HStack(spacing: 5) {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                            Text("Batal")
                                .font(.system(size: 13.5, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(colors.surface)
                        .foregroundStyle(colors.textPrimary)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(colors.cardBorder, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: onConfirm) {
                        Text(confirmTitle)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(confirmColor)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .background(colors.surfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(colors.cardBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.35), radius: 18, y: 8)
            .padding(.horizontal, 24)
        }
    }
}

// MARK: - Wrapping Flow Layout (iOS 16+ Native SwiftUI Layout for nopl[] chips)

private struct BapFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var curX: CGFloat = 0
        var curY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if curX > 0 && curX + size.width > maxWidth {
                curX = 0
                curY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, curX + size.width)
            curX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : usedWidth, height: curY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var curX = bounds.minX
        var curY = bounds.minY
        var rowHeight: CGFloat = 0

        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if curX > bounds.minX && curX + size.width > bounds.maxX {
                curX = bounds.minX
                curY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: curX, y: curY), proposal: ProposedViewSize(size))
            curX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
