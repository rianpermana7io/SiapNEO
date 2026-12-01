import Foundation
import SwiftUI
import UIKit
import PDFKit
import Photos

// MARK: - 1. PibDateFormat (1:1 Port of Android core/model/PibDateFormat.java)

enum PibDateFormat {
    static let stepWajibLengkap: [String: String] = [
        "0": "Pilih",
        "1": "ID Card PJ",
        "2": "Foto Segel",
        "3": "Foto Kontainer Tertutup",
        "4": "Foto Kontainer Buka Setengah",
        "5": "Foto Kontainer Buka Seluruh",
        "6": "Foto Barang",
        "7": "Foto Lorong",
        "8": "Foto Kemasan Barang",
        "9": "Foto Barang Contoh"
    ]

    static let stepWajibReverse: [String: String] = [
        "Pilih": "0",
        "ID Card PJ": "1",
        "Foto Segel": "2",
        "Foto Kontainer Tertutup": "3",
        "Foto Kontainer Buka Setengah": "4",
        "Foto Kontainer Buka Seluruh": "5",
        "Foto Barang": "6",
        "Foto Lorong": "7",
        "Foto Kemasan Barang": "8",
        "Foto Barang Contoh": "9",
        "Barang Contoh": "9"
    ]

    private static let isoDateRegex = try! NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2}$"#)
    private static let ymdFlexRegex = try! NSRegularExpression(pattern: #"^(\d{4})[-/](\d{2})[-/](\d{2})(?:[ T].*)?$"#)
    private static let dmyFlexRegex = try! NSRegularExpression(pattern: #"^(\d{2})[-/](\d{2})[-/](\d{4})(?:[ T].*)?$"#)

    static func toIsoDate(_ raw: String?) -> String {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        let ns = s as NSString
        let range = NSRange(location: 0, length: ns.length)
        if let m = ymdFlexRegex.firstMatch(in: s, range: range) {
            return "\(ns.substring(with: m.range(at: 1)))-\(ns.substring(with: m.range(at: 2)))-\(ns.substring(with: m.range(at: 3)))"
        }
        if let m = dmyFlexRegex.firstMatch(in: s, range: range) {
            return "\(ns.substring(with: m.range(at: 3)))-\(ns.substring(with: m.range(at: 2)))-\(ns.substring(with: m.range(at: 1)))"
        }
        return s
    }

    static func dateParse(_ raw: String?) -> String {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s.caseInsensitiveCompare("null") == .orderedSame { return "-" }
        let parts = s.components(separatedBy: "-")
        if parts.count == 3 {
            return "\(parts[2].trimmingCharacters(in: .whitespaces))-\(parts[1].trimmingCharacters(in: .whitespaces))-\(parts[0].trimmingCharacters(in: .whitespaces))"
        }
        return s
    }

    static func displayPibDate(_ raw: String?) -> String {
        let iso = toIsoDate(raw)
        let ns = iso as NSString
        if isoDateRegex.firstMatch(in: iso, range: NSRange(location: 0, length: ns.length)) != nil {
            return dateParse(iso)
        }
        return dateParse(raw)
    }
}

// MARK: - 2. Beranda v2 Completion Filtering & Backfill (1:1 Port of Android core/model/SiapModelsKt.java)

enum SiapV2BerandaFilter {
    static func cleanServerField(_ raw: String?, default defaultIfNullOrEmpty: String = "-") -> String {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let low = s.lowercased()
        if s.isEmpty || low == "null" || low == "not found" || s == "-" || low == "n/a" {
            return defaultIfNullOrEmpty
        }
        return s
    }

    static func isMeaningful(_ raw: String?) -> Bool {
        !cleanServerField(raw, default: "").isEmpty
    }

    static func normalizeBerandaPibKey(_ raw: String?) -> String {
        let cleaned = cleanServerField(raw, default: "")
        let stripped = String(cleaned.drop(while: { $0 == "0" }))
        return stripped.uppercased()
    }

    static func isFinishedForBerandaStatus(_ status: String) -> Bool {
        let upper = status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !upper.isEmpty else { return false }
        return SiapBapStatusHelper.isLockedInspectionStatus(upper)
            || upper.contains("SUDAH PERIKSA")
            || upper.contains("SUDAH PEMERIKSAAN")
            || upper.contains("BATAL")
            || upper.contains("TOLAK")
    }

    static func matchesInstruksiForBeranda(
        kodeTiket: String,
        noPib: String,
        tglPib: String,
        item: InstruksiLorongItem
    ) -> Bool {
        let t1 = cleanServerField(kodeTiket, default: "").uppercased()
        let t2 = cleanServerField(item.kodeTiket, default: "").uppercased()
        if !t1.isEmpty && !t2.isEmpty {
            return t1 == t2
        }
        let p1 = normalizeBerandaPibKey(noPib)
        let p2 = normalizeBerandaPibKey(item.noPib)
        guard !p1.isEmpty && p1 == p2 else { return false }
        let d1 = cleanServerField(PibDateFormat.displayPibDate(cleanServerField(tglPib, default: "")), default: "")
        let d2 = cleanServerField(PibDateFormat.displayPibDate(cleanServerField(item.tglPib, default: "")), default: "")
        return d1.isEmpty || d2.isEmpty || d1 == d2
    }

    static func isFinishedInInstruksiList(
        kodeTiket: String,
        noPib: String,
        tglPib: String,
        instruksiList: [InstruksiLorongItem]
    ) -> Bool {
        guard !instruksiList.isEmpty else { return false }
        let matched = instruksiList.filter {
            matchesInstruksiForBeranda(kodeTiket: kodeTiket, noPib: noPib, tglPib: tglPib, item: $0)
        }
        guard !matched.isEmpty else { return false }
        return matched.allSatisfy { isFinishedForBerandaStatus($0.status) }
    }

    static func isFinishedForBeranda(_ doc: PibDocument, instruksiList: [InstruksiLorongItem] = []) -> Bool {
        doc.isSudahBap
            || doc.isSelesaiPeriksa
            || isFinishedForBerandaStatus(doc.status)
            || isFinishedInInstruksiList(kodeTiket: doc.kodeTiket, noPib: doc.noPib, tglPib: doc.tglPib, instruksiList: instruksiList)
    }

    static func isFinishedForBeranda(_ item: AssignedIpItem, instruksiList: [InstruksiLorongItem] = []) -> Bool {
        item.isSudahBap
            || isFinishedForBerandaStatus(item.status)
            || isFinishedInInstruksiList(kodeTiket: item.kodeTiket, noPib: item.noPib, tglPib: item.tglPib, instruksiList: instruksiList)
    }

    /// 5-tier selection priority from Android SiapApiClient.selectMatchingActivePib
    static func selectMatchingActivePib(
        noPib: String,
        activeContainers: [InstruksiLorongItem],
        candidates: [PibDocument]
    ) -> PibDocument? {
        guard !candidates.isEmpty else { return nil }
        let targetNoPib = normalizeBerandaPibKey(noPib)
        let activeTiketSet: Set<String> = Set(
            activeContainers.compactMap { item -> String? in
                guard normalizeBerandaPibKey(item.noPib) == targetNoPib else { return nil }
                let tk = cleanServerField(item.kodeTiket, default: "").uppercased()
                return tk.isEmpty ? nil : tk
            }
        )
        if !activeTiketSet.isEmpty {
            if let hit = candidates.first(where: {
                activeTiketSet.contains(cleanServerField($0.kodeTiket, default: "").uppercased())
                && !isFinishedForBeranda($0, instruksiList: [])
            }) { return hit }
            if let hit = candidates.first(where: {
                activeTiketSet.contains(cleanServerField($0.kodeTiket, default: "").uppercased())
            }) { return hit }
        }
        if let hit = candidates.first(where: {
            normalizeBerandaPibKey($0.noPib) == targetNoPib && !isFinishedForBeranda($0, instruksiList: [])
        }) { return hit }
        if let hit = candidates.first(where: { !isFinishedForBeranda($0, instruksiList: []) }) {
            return hit
        }
        return candidates.first
    }

    /// 13-field backfill merge matching Android SiapModelsKt.mergeBypassBerandaFromAssigned
    static func mergeBypassBerandaFromAssigned(
        currentHeader: [PibDocument],
        assignedItems: [AssignedIpItem],
        instruksiList: [InstruksiLorongItem] = []
    ) -> [PibDocument] {
        var headerMap: [String: PibDocument] = [:]
        for doc in currentHeader where !isFinishedForBeranda(doc, instruksiList: instruksiList) {
            headerMap[doc.clientIdentityKey] = doc
        }
        return assignedItems
            .filter { !isFinishedForBeranda($0, instruksiList: instruksiList) }
            .map { assigned -> PibDocument in
                let base = assigned.toPibDocument()
                guard let prev = headerMap[base.clientIdentityKey] else { return base }
                func pick(_ a: String, _ b: String) -> String { isMeaningful(a) ? a : b }
                return PibDocument(
                    kodeTiket: base.kodeTiket,
                    noPib: base.noPib,
                    tglPib: base.tglPib,
                    jenisDokumen: base.jenisDokumen,
                    importir: base.importir,
                    kodeTps: base.kodeTps,
                    jenisKontainer: base.jenisKontainer,
                    ipCeisa: pick(base.ipCeisa, prev.ipCeisa),
                    namaPfpd: pick(base.namaPfpd, prev.namaPfpd),
                    noHpPfpd: pick(base.noHpPfpd, prev.noHpPfpd),
                    atensi: pick(base.atensi, prev.atensi),
                    namaPj: pick(base.namaPj, prev.namaPj),
                    hpPj: pick(base.hpPj, prev.hpPj),
                    nomorBap: base.nomorBap,
                    tglBap: base.tglBap,
                    persentasePeriksa: pick(base.persentasePeriksa, prev.persentasePeriksa),
                    status: base.status,
                    jumlahItem: base.jumlahItem,
                    barcon: pick(base.barcon, prev.barcon),
                    pendampingan: pick(base.pendampingan, prev.pendampingan),
                    bidangPendamping: pick(base.bidangPendamping, prev.bidangPendamping),
                    namaPendamping: pick(base.namaPendamping, prev.namaPendamping),
                    kendala: pick(base.kendala, prev.kendala),
                    cluster: pick(base.cluster, prev.cluster)
                )
            }
    }

    static func resolveBypassBerandaPibs(
        incomingPibs: [PibDocument],
        assignedIpList: [AssignedIpItem],
        instruksiList: [InstruksiLorongItem] = []
    ) -> [PibDocument] {
        let active = incomingPibs.filter { !isFinishedForBeranda($0, instruksiList: instruksiList) }
        if !active.isEmpty || assignedIpList.isEmpty {
            return active
        }
        return assignedIpList
            .filter { !isFinishedForBeranda($0, instruksiList: instruksiList) }
            .map { $0.toPibDocument() }
    }
}

// MARK: - 3. ContainerPhotoSlotSpec (Exact 5 Mandatory FCL Slots + 6th Inline Keterangan Cell)

struct ContainerPhotoSlotSpec: Identifiable, Hashable {
    var id: String { stepCode }
    let shortTitle: String
    let stepCode: String
    let stepLabel: String

    static let fclSlots: [ContainerPhotoSlotSpec] = [
        ContainerPhotoSlotSpec(shortTitle: "Segel", stepCode: "2", stepLabel: "Foto Segel"),
        ContainerPhotoSlotSpec(shortTitle: "Tertutup", stepCode: "3", stepLabel: "Foto Kontainer Tertutup"),
        ContainerPhotoSlotSpec(shortTitle: "Buka Setengah", stepCode: "4", stepLabel: "Foto Kontainer Buka Setengah"),
        ContainerPhotoSlotSpec(shortTitle: "Buka Seluruh", stepCode: "5", stepLabel: "Foto Kontainer Buka Seluruh"),
        ContainerPhotoSlotSpec(shortTitle: "Lorong", stepCode: "7", stepLabel: "Foto Lorong")
    ]
}

// MARK: - 4. Offline Photo Store (Disk-Backed Offline Queue for Galeri Terpisah v2)

struct OfflinePhotoRecord: Identifiable, Codable, Hashable {
    let id: String
    let kodeTiket: String
    let noPib: String
    let nokon: String
    let isLcl: Bool
    let stepCode: String
    let stepLabel: String
    let filePath: String
    let latLong: String
    let waktuFoto: String
    var urutanPl: String
    var uraianBarang: String
    var jumlahJenisKemasan: String
    var satuanBarang: String
    var negaraAsal: String
    var spesifikasi: String
    var keteranganLain: String
    var dapatLorong: String
    var alasanTidakLorong: String
    var teknikPeriksa: String
    var isLocked: Bool
    let createdAtMillis: Int64

    var fileURL: URL { URL(fileURLWithPath: filePath) }
}

final class OfflinePhotoStore: ObservableObject {
    static let shared = OfflinePhotoStore()

    @Published private(set) var items: [OfflinePhotoRecord] = []

    private let indexURL: URL
    private let dirURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.dirURL = base.appendingPathComponent("siap_offline_photos", isDirectory: true)
        self.indexURL = dirURL.appendingPathComponent("offline_index.json")
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        loadFromDisk()
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([OfflinePhotoRecord].self, from: data) else {
            items = []
            return
        }
        let valid = decoded.filter { FileManager.default.fileExists(atPath: $0.filePath) }
        items = valid
        if valid.count != decoded.count {
            persist()
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func savePhoto(
        jpegData: Data,
        kodeTiket: String,
        noPib: String,
        nokon: String,
        isLcl: Bool,
        stepCode: String,
        stepLabel: String,
        latLong: String,
        waktuFoto: String,
        urutanPl: String = "",
        uraianBarang: String = "",
        jumlahJenisKemasan: String = "",
        satuanBarang: String = "",
        negaraAsal: String = "",
        spesifikasi: String = "",
        keteranganLain: String = "",
        dapatLorong: String = "",
        alasanTidakLorong: String = "",
        teknikPeriksa: String = ""
    ) -> OfflinePhotoRecord? {
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let fname = "OFF_\(SiapCrypto.sanitizeToken(kodeTiket))_\(Int(Date().timeIntervalSince1970))_\(id.prefix(6)).jpg"
        let url = dirURL.appendingPathComponent(fname)
        do {
            try jpegData.write(to: url, options: .atomic)
            let rec = OfflinePhotoRecord(
                id: id,
                kodeTiket: kodeTiket,
                noPib: noPib,
                nokon: nokon,
                isLcl: isLcl,
                stepCode: stepCode,
                stepLabel: stepLabel,
                filePath: url.path,
                latLong: latLong,
                waktuFoto: waktuFoto,
                urutanPl: urutanPl,
                uraianBarang: uraianBarang,
                jumlahJenisKemasan: jumlahJenisKemasan,
                satuanBarang: satuanBarang,
                negaraAsal: negaraAsal,
                spesifikasi: spesifikasi,
                keteranganLain: keteranganLain,
                dapatLorong: dapatLorong,
                alasanTidakLorong: alasanTidakLorong,
                teknikPeriksa: teknikPeriksa,
                isLocked: false,
                createdAtMillis: Int64(Date().timeIntervalSince1970 * 1000)
            )
            DispatchQueue.main.async {
                self.items.insert(rec, at: 0)
                self.persist()
            }
            return rec
        } catch {
            return nil
        }
    }

    func photos(forKodeTiket kodeTiket: String, nokon: String, isLcl: Bool) -> [OfflinePhotoRecord] {
        let tk = kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        let nk = nokon.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { rec in
            guard rec.kodeTiket.caseInsensitiveCompare(tk) == .orderedSame else { return false }
            if isLcl { return true }
            return rec.nokon.caseInsensitiveCompare(nk) == .orderedSame
        }
    }

    func count(forKodeTiket kodeTiket: String, nokon: String, isLcl: Bool) -> Int {
        photos(forKodeTiket: kodeTiket, nokon: nokon, isLcl: isLcl).count
    }

    func update(_ updated: OfflinePhotoRecord) {
        if let idx = items.firstIndex(where: { $0.id == updated.id }) {
            items[idx] = updated
            persist()
        }
    }

    func delete(ids: Set<String>) {
        let toRemove = items.filter { ids.contains($0.id) }
        for r in toRemove {
            try? FileManager.default.removeItem(atPath: r.filePath)
        }
        items.removeAll { ids.contains($0.id) }
        persist()
    }

    func totalStorageBytes() -> Int64 {
        var total: Int64 = 0
        for rec in items {
            if let attr = try? FileManager.default.attributesOfItem(atPath: rec.filePath),
               let sz = attr[.size] as? NSNumber {
                total += sz.int64Value
            }
        }
        return total
    }
}

// MARK: - 5. CaptureDraftStore (1:1 Port of Android core/storage/CaptureDraftStore.java, 7-day TTL)

struct CaptureDraftPhoto: Codable, Hashable, Identifiable {
    var id: String { filePath }
    let filePath: String
    let latLong: String
    let waktuFoto: String
    let fileSizeBytes: String
}

struct CaptureStepDraft: Codable, Hashable {
    var stepLabel: String
    var urutanPl: String = ""
    var keteranganLain: String = ""
    var dapatLorongSelection: String = "Pilih"
    var alasanTidakLorong: String = ""
    var teknikPeriksa: String = ""
    var jumlahJenisKemasan: String = ""
    var uraianBarang: String = ""
    var satuanBarang: String = ""
    var negaraAsal: String = ""
    var spesifikasi: String = ""
    var photos: [CaptureDraftPhoto] = []
}

struct CaptureDraftBundle: Codable, Hashable {
    let kodeTiket: String
    let nokon: String
    let savedAtMillis: Int64
    var stepDrafts: [CaptureStepDraft] = []
}

final class CaptureDraftStore {
    static let shared = CaptureDraftStore()
    static let ttlMs: Int64 = 604_800_000 // 7 days

    private let fileURL: URL
    private let draftImgDir: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.draftImgDir = base.appendingPathComponent("siap_capture_drafts", isDirectory: true)
        self.fileURL = draftImgDir.appendingPathComponent("capture_draft.json")
        try? FileManager.default.createDirectory(at: draftImgDir, withIntermediateDirectories: true)
    }

    func saveDraftImage(_ jpegData: Data) -> String? {
        try? FileManager.default.createDirectory(at: draftImgDir, withIntermediateDirectories: true)
        let url = draftImgDir.appendingPathComponent("draft_\(UUID().uuidString.prefix(10)).jpg")
        do {
            try jpegData.write(to: url, options: .atomic)
            return url.path
        } catch {
            return nil
        }
    }

    func save(_ bundle: CaptureDraftBundle) {
        try? FileManager.default.createDirectory(at: draftImgDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(bundle) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func load(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> CaptureDraftBundle? {
        guard let data = try? Data(contentsOf: fileURL),
              let bundle = try? JSONDecoder().decode(CaptureDraftBundle.self, from: data) else {
            return nil
        }
        if nowMs - bundle.savedAtMillis > Self.ttlMs || bundle.kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            clear()
            return nil
        }
        let filteredSteps: [CaptureStepDraft] = bundle.stepDrafts.compactMap { step in
            let existingPhotos = step.photos.filter { p in
                guard let attr = try? FileManager.default.attributesOfItem(atPath: p.filePath),
                      let sz = attr[.size] as? NSNumber else { return false }
                return sz.int64Value > 0
            }
            let hasFields = !step.keteranganLain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !step.uraianBarang.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !step.jumlahJenisKemasan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !step.satuanBarang.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !step.negaraAsal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !step.spesifikasi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard !existingPhotos.isEmpty || hasFields else { return nil }
            var copy = step
            copy.photos = existingPhotos
            return copy
        }
        guard !filteredSteps.isEmpty else {
            clear()
            return nil
        }
        return CaptureDraftBundle(
            kodeTiket: bundle.kodeTiket,
            nokon: bundle.nokon,
            savedAtMillis: bundle.savedAtMillis,
            stepDrafts: filteredSteps
        )
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        if let files = try? FileManager.default.contentsOfDirectory(at: draftImgDir, includingPropertiesForKeys: nil) {
            for f in files where f.pathExtension.lowercased() == "jpg" {
                try? FileManager.default.removeItem(at: f)
            }
        }
    }
}

// MARK: - 6. PhotoRotationStore (1:1 Port of Android core/storage/PhotoRotationStore.java)

final class PhotoRotationStore: ObservableObject {
    static let shared = PhotoRotationStore()
    private static let storageKey = "siap_v2_photo_rotation"

    @Published private var rotations: [String: Int] = [:]

    private init() {
        if let dict = UserDefaults.standard.dictionary(forKey: Self.storageKey) as? [String: Int] {
            rotations = dict
        }
    }

    func degrees(for key: String) -> Int {
        rotations[key] ?? 0
    }

    func rotateClockwise(for key: String) -> Int {
        let next = ((rotations[key] ?? 0) + 90) % 360
        if next == 0 {
            rotations.removeValue(forKey: key)
        } else {
            rotations[key] = next
        }
        UserDefaults.standard.set(rotations, forKey: Self.storageKey)
        return next
    }
}

// MARK: - 7. CameraThermalGuard (1:1 Port of Android core/camera/CameraThermalGuard.java)

enum ThermalTier: String {
    case normal = "NORMAL"
    case moderate = "MODERATE"
    case severe = "SEVERE"
}

final class CameraThermalGuard: ObservableObject {
    static let shared = CameraThermalGuard()
    static let gpsPollIntervalMs: Int = 15_000
    static let idleTorchTimeoutMs: Int = 180_000
    static let serialPhotoQueue = DispatchQueue(label: "com.siapneo.v2.serialPhotoProcessor", qos: .userInitiated)

    @Published private(set) var tier: ThermalTier = .normal

    private init() {
        refresh()
        NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    func refresh() {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal, .fair:
            tier = .normal
        case .serious:
            tier = .moderate
        case .critical:
            tier = .severe
        @unknown default:
            tier = .normal
        }
    }

    var analyzeIntervalMs: Int {
        switch tier {
        case .normal: return 450
        case .moderate: return 900
        case .severe: return 1_400
        }
    }

    var previewMaxFps: Int {
        tier == .severe ? 24 : 30
    }

    /// Elevated container-number ROI (normalized top-left CGRect matching Android computeElevatedRoiCropRect)
    static let elevatedRoiNormalizedTopLeft = CGRect(x: 0.04, y: 0.16, width: 0.92, height: 0.38)
}

// MARK: - 8. WaTemplatesStore v2 (Full 1:1 Port of Android core/util/WaTemplates.java + WaTemplateDialogKt)

enum WaTemplateRole: String, CaseIterable, Identifiable {
    case pic = "tpl_pic"
    case pfpd = "tpl_pfpd"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .pic: return "Pengguna Jasa"
        case .pfpd: return "PFPD"
        }
    }
    var tabLabel: String {
        switch self {
        case .pic: return "Pesan ke Pengguna Jasa"
        case .pfpd: return "Pesan ke PFPD"
        }
    }
    var defaultTemplate: String {
        switch self {
        case .pic:
            return "{salam}, saya PPF {Nama}, dapat IP {pib}, di {tps}."
        case .pfpd:
            return "{salam}, Izin Pak, saya {Nama}, PPF terkait {pib} {Tanggal PIB}, {importir}."
        }
    }
}

struct WaActiveFormatState: Equatable {
    var bold: Bool = false
    var italic: Bool = false
    var strike: Bool = false
    var mono: Bool = false
    var bullet: Bool = false
    var numbered: Bool = false
    var quote: Bool = false
}

enum WaPreviewBlock: Identifiable, Equatable {
    case paragraph(id: Int, text: String)
    case monospace(id: Int, text: String)
    case quote(id: Int, text: String)
    case bullet(id: Int, text: String)
    case numbered(id: Int, number: String, text: String)

    var id: Int {
        switch self {
        case .paragraph(let id, _),
             .monospace(let id, _),
             .quote(let id, _),
             .bullet(let id, _),
             .numbered(let id, _, _):
            return id
        }
    }
}

final class WaTemplatesStore: ObservableObject {
    static let shared = WaTemplatesStore()

    static let placeholders: [String] = [
        "{salam}", "{Nama}", "{pib}", "{Tanggal PIB}", "{importir}", "{tps}", "{waktu_ip}", "{PJ}"
    ]

    private static let keyCustomSenderName = "siap_v2_wa_custom_sender_name"
    private static let keySessionSenderName = "siap_v2_wa_session_sender_name"
    private static let keyPrefix = "siap_v2_wa_"

    @Published var picTemplate: String
    @Published var pfpdTemplate: String
    @Published var customSenderName: String
    @Published var sessionSenderName: String

    private init() {
        let ud = UserDefaults.standard
        self.picTemplate = ud.string(forKey: Self.keyPrefix + WaTemplateRole.pic.rawValue) ?? WaTemplateRole.pic.defaultTemplate
        self.pfpdTemplate = ud.string(forKey: Self.keyPrefix + WaTemplateRole.pfpd.rawValue) ?? WaTemplateRole.pfpd.defaultTemplate
        self.customSenderName = ud.string(forKey: Self.keyCustomSenderName) ?? ""
        self.sessionSenderName = ud.string(forKey: Self.keySessionSenderName) ?? ""
    }

    func template(for role: WaTemplateRole) -> String {
        let raw = role == .pic ? picTemplate : pfpdTemplate
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? role.defaultTemplate : t
    }

    func setTemplate(_ text: String, for role: WaTemplateRole) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Self.keyPrefix + role.rawValue
        if t.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(t, forKey: key)
        }
        if role == .pic {
            picTemplate = t.isEmpty ? role.defaultTemplate : t
        } else {
            pfpdTemplate = t.isEmpty ? role.defaultTemplate : t
        }
    }

    func resetToDefault(for role: WaTemplateRole) {
        UserDefaults.standard.removeObject(forKey: Self.keyPrefix + role.rawValue)
        if role == .pic {
            picTemplate = role.defaultTemplate
        } else {
            pfpdTemplate = role.defaultTemplate
        }
    }

    func senderName(fallback: String = "") -> String {
        let custom = customSenderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        let sess = sessionSenderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sess.isEmpty { return sess }
        return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func setSenderName(_ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.keyCustomSenderName)
            customSenderName = ""
        } else {
            UserDefaults.standard.set(t, forKey: Self.keyCustomSenderName)
            customSenderName = t
        }
    }

    func syncSessionSenderName(_ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        UserDefaults.standard.set(t, forKey: Self.keySessionSenderName)
        DispatchQueue.main.async {
            self.sessionSenderName = t
        }
    }

    static func greeting(date: Date = Date()) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Jakarta") ?? .current
        let hour = cal.component(.hour, from: date)
        if (4..<11).contains(hour) { return "Pagi" }
        if (11..<15).contains(hour) { return "Siang" }
        if (15..<19).contains(hour) { return "Sore" }
        return "Malam"
    }

    static func normalizeTpsForWa(_ raw: String?) -> String? {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "-" || s.caseInsensitiveCompare("null") == .orderedSame { return nil }
        return s
    }

    private static func clean(_ raw: String?) -> String? {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "-" || s.caseInsensitiveCompare("null") == .orderedSame { return nil }
        return s
    }

    func render(
        role: WaTemplateRole,
        customTemplate: String? = nil,
        pib: String? = nil,
        tglPib: String? = nil,
        importir: String? = nil,
        tps: String? = nil,
        waktuIp: String? = nil,
        namaPj: String? = nil,
        senderNameOverride: String? = nil
    ) -> String {
        let tpl = customTemplate ?? template(for: role)
        var text = tpl
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let resolvedSender = Self.clean(senderNameOverride) ?? Self.clean(senderName())
        let formattedDate = Self.clean(tglPib).map { PibDateFormat.displayPibDate($0) }
        let formattedTps = Self.normalizeTpsForWa(tps)

        let pairs: [(String, String?)] = [
            ("{salam}", Self.greeting()),
            ("{Nama}", resolvedSender),
            ("{nama}", resolvedSender),
            ("{pib}", Self.clean(pib)),
            ("{Tanggal PIB}", formattedDate),
            ("{tanggal pib}", formattedDate),
            ("{tanggal_pib}", formattedDate),
            ("{tgl_pib}", formattedDate),
            ("{importir}", Self.clean(importir)),
            ("{tps}", formattedTps),
            ("{waktu_ip}", Self.clean(waktuIp)),
            ("{PJ}", Self.clean(namaPj)),
            ("{pj}", Self.clean(namaPj))
        ]

        for (token, value) in pairs {
            if let v = value, !v.isEmpty {
                text = text.replacingOccurrences(of: token, with: v)
            } else if text.contains(token) {
                let q = NSRegularExpression.escapedPattern(for: token)
                let stripPatterns = [
                    #"[ \t]*\([ \t]*"# + q + #"[ \t]*\)"#,
                    #"[ \t]+di[ \t]+"# + q,
                    #"```[ \t]*"# + q + #"[ \t]*```"#,
                    #"`[ \t]*"# + q + #"[ \t]*`"#,
                    #"\*[ \t]*"# + q + #"[ \t]*\*"#,
                    #"_[ \t]*"# + q + #"[ \t]*_"#,
                    #"~[ \t]*"# + q + #"[ \t]*~"#,
                    q
                ]
                for pat in stripPatterns {
                    if let rx = try? NSRegularExpression(pattern: pat) {
                        text = rx.stringByReplacingMatches(
                            in: text,
                            range: NSRange(location: 0, length: (text as NSString).length),
                            withTemplate: ""
                        )
                    }
                }
            }
        }
        return Self.normalizeFormattedWaLines(text)
    }

    static func normalizeFormattedWaLines(_ input: String) -> String {
        let prefixRx = try? NSRegularExpression(pattern: #"^(> |[-*] |\d+\. )(.*)$"#)
        let multiSpaceRx = try? NSRegularExpression(pattern: #"[ \t]{2,}"#)
        let commaDotRx = try? NSRegularExpression(pattern: #",[ \t]*\."#)

        let lines = input.components(separatedBy: "\n").map { rawLine -> String in
            var prefix = ""
            var body = rawLine
            if let rx = prefixRx {
                let ns = rawLine as NSString
                if let m = rx.firstMatch(in: rawLine, range: NSRange(location: 0, length: ns.length)) {
                    prefix = ns.substring(with: m.range(at: 1))
                    body = ns.substring(with: m.range(at: 2))
                }
            }
            if let rx = multiSpaceRx {
                body = rx.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: (body as NSString).length), withTemplate: " ")
            }
            body = body.replacingOccurrences(of: " ,", with: ",").replacingOccurrences(of: " .", with: ".")
            if let rx = commaDotRx {
                body = rx.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: (body as NSString).length), withTemplate: ".")
            }
            while body.hasSuffix(" ") || body.hasSuffix("\t") { body.removeLast() }
            if !prefix.isEmpty {
                body = body.trimmingCharacters(in: .whitespaces)
                return body.isEmpty ? "" : (prefix + body)
            } else {
                while body.hasPrefix(" ") || body.hasPrefix("\t") { body.removeFirst() }
                return body
            }
        }
        var joined = lines.joined(separator: "\n")
        if let rx = try? NSRegularExpression(pattern: #"\n{3,}"#) {
            joined = rx.stringByReplacingMatches(in: joined, range: NSRange(location: 0, length: (joined as NSString).length), withTemplate: "\n\n")
        }
        return joined.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n"))
    }

    static func normalizePhone(_ raw: String) -> String {
        var digits = raw.filter(\.isNumber)
        if digits.hasPrefix("0") {
            digits = "62" + digits.dropFirst()
        } else if digits.hasPrefix("8") {
            digits = "62" + digits
        }
        return digits
    }

    static func buildNativeWhatsAppURL(phone: String, message: String) -> URL? {
        let norm = normalizePhone(phone)
        guard norm.count >= 8 else { return nil }
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if msg.isEmpty {
            return URL(string: "whatsapp://send?phone=\(norm)")
        }
        let enc = msg.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "whatsapp://send?phone=\(norm)&text=\(enc)")
    }

    static func buildWebWhatsAppURL(phone: String, message: String) -> URL? {
        let norm = normalizePhone(phone)
        guard norm.count >= 8 else { return nil }
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if msg.isEmpty {
            return URL(string: "https://api.whatsapp.com/send?phone=\(norm)")
        }
        let enc = msg.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "https://api.whatsapp.com/send?phone=\(norm)&text=\(enc)")
    }

    static func openWhatsApp(phone: String, message: String) -> Bool {
        if let native = buildNativeWhatsAppURL(phone: phone, message: message),
           UIApplication.shared.canOpenURL(native) {
            UIApplication.shared.open(native)
            return true
        }
        if let web = buildWebWhatsAppURL(phone: phone, message: message) {
            UIApplication.shared.open(web)
            return true
        }
        return false
    }

    static func parsePreviewBlocks(_ text: String) -> [WaPreviewBlock] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [WaPreviewBlock] = []
        var idx = 0
        var inMono = false
        var monoBuf: [String] = []
        let numRx = try? NSRegularExpression(pattern: #"^(\d+\.)\s+(.*)$"#)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") && trimmed.hasSuffix("```") && trimmed.count > 6 {
                let inner = String(trimmed.dropFirst(3).dropLast(3))
                blocks.append(.monospace(id: idx, text: inner))
                idx += 1
                continue
            }
            if trimmed == "```" {
                if inMono {
                    blocks.append(.monospace(id: idx, text: monoBuf.joined(separator: "\n")))
                    idx += 1
                    monoBuf.removeAll()
                    inMono = false
                } else {
                    inMono = true
                }
                continue
            }
            if inMono {
                monoBuf.append(line)
                continue
            }
            if line.hasPrefix("> ") {
                blocks.append(.quote(id: idx, text: String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                blocks.append(.bullet(id: idx, text: String(line.dropFirst(2))))
            } else if let rx = numRx,
                      let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                let ns = line as NSString
                blocks.append(.numbered(id: idx, number: ns.substring(with: m.range(at: 1)), text: ns.substring(with: m.range(at: 2))))
            } else {
                blocks.append(.paragraph(id: idx, text: line))
            }
            idx += 1
        }
        if inMono && !monoBuf.isEmpty {
            blocks.append(.monospace(id: idx, text: monoBuf.joined(separator: "\n")))
        }
        return blocks
    }
}

// MARK: - 9. CoachMarkStore, CoachMarkTours & MigrationStoryStore (1:1 Port of Android v2)

struct CoachMarkStepItem: Identifiable, Equatable {
    let id: String
    let targetId: String
    let title: String
    let description: String
}

enum CoachMarkTourId: String, CaseIterable {
    case beranda = "beranda"
    case rincianPib = "rincian_pib"
    case daftarIp = "daftar_ip"
    case browse = "browse"
    case tpsGraha = "tps_graha"
}

enum CoachMarkTours {
    static func steps(for tour: CoachMarkTourId) -> [CoachMarkStepItem] {
        switch tour {
        case .beranda:
            return [
                CoachMarkStepItem(id: "beranda_1", targetId: "beranda_card_1", title: "Kartu PIB (Tampilan Grid)", description: "Ketuk kartu untuk membuka Rincian PIB. Tekan lama kartu untuk menu Batalkan Pemeriksaan PIB atau Redist Dokumen."),
                CoachMarkStepItem(id: "beranda_3", targetId: "beranda_btn_redist", title: "Tombol Redist", description: "Ajukan atau lihat riwayat Redist langsung dari bagian atas."),
                CoachMarkStepItem(id: "beranda_4", targetId: "beranda_btn_hold", title: "Tombol Hold", description: "Ajukan Hold antrean langsung dari bagian atas."),
                CoachMarkStepItem(id: "beranda_5", targetId: "beranda_btn_layout", title: "Alih Tampilan Grid / Daftar", description: "Pilih tampilan luas (grid 2 kolom) atau ringkas (daftar). Ketuk 2× tab Beranda juga langsung menukar mode."),
                CoachMarkStepItem(id: "beranda_6", targetId: "beranda_bottom_nav", title: "Navigasi Bawah 6 Tab", description: "Pindah cepat antara Beranda, Daftar IP, Browse, Graha, NPCT, dan TPSL — atau geser layar kanan/kiri.")
            ]
        case .rincianPib:
            return [
                CoachMarkStepItem(id: "rincian_1", targetId: "rincian_header_btn", title: "Tombol Rincian di Header", description: "Ketuk tombol Rincian di kanan atas untuk membuka atau menutup detail lengkap PIB & menyalin Nomor Tiket."),
                CoachMarkStepItem(id: "rincian_3", targetId: "rincian_foto_barang", title: "Foto Online & Offline", description: "Ketuk kontainer untuk membuka Galeri Terpisah. Ikon kamera menunjukkan foto online di server, sedangkan tanda awan silang menandakan foto offline lokal."),
                CoachMarkStepItem(id: "rincian_4", targetId: "rincian_kontak_panel", title: "Kontak PFPD & PJ", description: "Ketuk tombol Kontak lalu pilih PFPD atau PJ untuk membuka WhatsApp. Tekan lama tombol kontak untuk menyalin nomor telepon.")
            ]
        case .daftarIp:
            return [
                CoachMarkStepItem(id: "daftar_ip_1", targetId: "daftar_ip_more_btn", title: "Kendala/Temuan & Barcon", description: "Ketuk titik tiga (⋮) atau geser kartu ke kanan untuk membuka aksi cepat Kendala/Temuan & Aju Barcon."),
                CoachMarkStepItem(id: "daftar_ip_3", targetId: "daftar_ip_status_chips", title: "Status Laporan", description: "Chip status menunjukkan laporan Kendala/Temuan atau Barcon yang sudah diisi."),
                CoachMarkStepItem(id: "daftar_ip_4", targetId: "daftar_ip_bap_btn", title: "Tombol BAP", description: "Buat BAP dari sini setelah pemeriksaan selesai. Terkunci bila belum Selesai Periksa."),
                CoachMarkStepItem(id: "daftar_ip_5", targetId: "daftar_ip_search_btn", title: "Cari di Browse", description: "Cari status dokumen PIB ini secara langsung di menu Browse.")
            ]
        case .browse:
            return [
                CoachMarkStepItem(id: "browse_1", targetId: "browse_search_bar", title: "Kolom Pencarian di Atas", description: "Cari No. PIB, tiket, atau importir — atau ketuk chip PIB cepat di bawah kolom pencarian."),
                CoachMarkStepItem(id: "browse_2", targetId: "browse_result_card", title: "Ketuk Baris untuk Rincian", description: "Ketuk kartu hasil pencarian untuk membuka Rincian Browse, salin No. PIB/Tiket, atau hubungi PJ via WA."),
                CoachMarkStepItem(id: "browse_3", targetId: "browse_btn_riwayat", title: "Riwayat & Lampiran Dokumen", description: "Buka timeline Riwayat Dokumen dan Lampiran PDF (DOK) dengan desain bottom sheet terbaru.")
            ]
        case .tpsGraha:
            return [
                CoachMarkStepItem(id: "tps_1", targetId: "tps_search_summary", title: "Kotak Cari & Ringkasan", description: "Cari kontainer/PIB/importir, lihat waktu pembaruan, jumlah 20ft/40ft, dan total."),
                CoachMarkStepItem(id: "tps_2", targetId: "tps_status_tabs", title: "Tab Status", description: "Saring antrean per status (SEMUA, SIAP, PROSES, PPK)."),
                CoachMarkStepItem(id: "tps_3", targetId: "tps_first_row", title: "Baris Antrean Baru", description: "Bentuk baris 3 kolom baru: lokasi di kiri, nomor kontainer & PIB di tengah, cari di Browse di kanan.")
            ]
        }
    }
}

final class CoachMarkStore: ObservableObject {
    static let shared = CoachMarkStore()
    private static let seenKey = "siap_v2_seen_tour_ids"
    private static let storyShownKey = "siap_v2_migration_story_shown"

    @Published var activeTour: CoachMarkTourId? = nil
    @Published var activeStepIndex: Int = 0
    @Published var showMigrationStory: Bool = false

    private var seenTours: Set<String>

    private init() {
        let arr = UserDefaults.standard.stringArray(forKey: Self.seenKey) ?? []
        self.seenTours = Set(arr)
    }

    var hasShownMigrationStory: Bool {
        UserDefaults.standard.bool(forKey: Self.storyShownKey)
    }

    func triggerMigrationStoryIfFirstRun() {
        if !hasShownMigrationStory {
            showMigrationStory = true
        }
    }

    func markMigrationStoryShown() {
        UserDefaults.standard.set(true, forKey: Self.storyShownKey)
        showMigrationStory = false
    }

    func replayMigrationStory() {
        showMigrationStory = true
    }

    func startTourIfUnseen(_ tour: CoachMarkTourId) {
        guard !showMigrationStory, activeTour == nil, !seenTours.contains(tour.rawValue) else { return }
        activeTour = tour
        activeStepIndex = 0
    }

    func startTour(_ tour: CoachMarkTourId) {
        activeTour = tour
        activeStepIndex = 0
    }

    func nextStep() {
        guard let tour = activeTour else { return }
        let steps = CoachMarkTours.steps(for: tour)
        if activeStepIndex + 1 < steps.count {
            activeStepIndex += 1
        } else {
            finishCurrentTour()
        }
    }

    func finishCurrentTour() {
        if let tour = activeTour {
            seenTours.insert(tour.rawValue)
            UserDefaults.standard.set(Array(seenTours), forKey: Self.seenKey)
        }
        activeTour = nil
        activeStepIndex = 0
    }

    func resetAllTours() {
        seenTours.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.seenKey)
    }
}

// MARK: - 10. SiapV2UiPrefs (Persists v2 Layout/Density/Gallery Preferences)

final class SiapV2UiPrefs: ObservableObject {
    static let shared = SiapV2UiPrefs()

    @Published var homeLayoutIsList: Bool {
        didSet { UserDefaults.standard.set(homeLayoutIsList, forKey: "siap_v2_home_layout_is_list") }
    }
    @Published var assignedIpCompactDensity: Bool {
        didSet { UserDefaults.standard.set(assignedIpCompactDensity, forKey: "siap_v2_assigned_ip_compact_density") }
    }
    @Published var galleryColumns: Int {
        didSet { UserDefaults.standard.set(galleryColumns, forKey: "siap_v2_gallery_columns") }
    }
    @Published var showManualPibTab: Bool {
        didSet { UserDefaults.standard.set(showManualPibTab, forKey: "siap_v2_show_manual_pib_tab") }
    }

    private init() {
        let ud = UserDefaults.standard
        self.homeLayoutIsList = ud.bool(forKey: "siap_v2_home_layout_is_list")
        self.assignedIpCompactDensity = ud.bool(forKey: "siap_v2_assigned_ip_compact_density")
        let savedCols = ud.integer(forKey: "siap_v2_gallery_columns")
        self.galleryColumns = (3...5).contains(savedCols) ? savedCols : 3
        self.showManualPibTab = ud.bool(forKey: "siap_v2_show_manual_pib_tab")
    }
}

// MARK: - 11. BapPdfBarconDetector (1:1 Port of Android core/util/BapPdfBarconDetector.java)

enum BapPdfBarconDetector {
    static func extractReadableText(pdfData: Data) -> String {
        guard let doc = PDFDocument(data: pdfData) else { return "" }
        var out = ""
        for i in 0..<doc.pageCount {
            if let s = doc.page(at: i)?.string {
                out += s + "\n"
            }
        }
        return out
    }

    static func detectContohBarangFromText(_ text: String) -> Bool? {
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        if let rx = try? NSRegularExpression(pattern: #"contoh\s*barang\s*[:\-]?\s*(?:[|]\s*)?(ya|ada|tidak)\b"#, options: .caseInsensitive),
           let m = rx.firstMatch(in: text, range: range) {
            let val = ns.substring(with: m.range(at: 1)).lowercased()
            return val == "ya" || val == "ada"
        }
        if let rx1 = try? NSRegularExpression(pattern: #"contoh\s*barang\b"#, options: .caseInsensitive),
           let m1 = rx1.firstMatch(in: text, range: range) {
            let start = m1.range.upperBound
            let len = min(45, ns.length - start)
            if len > 0 {
                let tail = ns.substring(with: NSRange(location: start, length: len))
                if let rx2 = try? NSRegularExpression(pattern: #"\b(ya|ada|tidak)\b"#, options: .caseInsensitive),
                   let m2 = rx2.firstMatch(in: tail, range: NSRange(location: 0, length: (tail as NSString).length)) {
                    let val = (tail as NSString).substring(with: m2.range(at: 1)).lowercased()
                    return val == "ya" || val == "ada"
                }
            }
        }
        return nil
    }
}

// MARK: - 12. CompactAttachmentTitleHelper (Exact Port of Android PendokBrowseScreenKt.compactAttachmentTitle)

enum CompactAttachmentTitleHelper {
    static func compactTitle(rawNama: String, rawJenis: String) -> String {
        let base = rawNama.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? rawJenis : rawNama
        var s = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "Dokumen Lampiran" }
        // Strip file extensions
        for ext in [".pdf", ".jpg", ".jpeg", ".png", ".doc", ".docx", ".xls", ".xlsx"] {
            if s.lowercased().hasSuffix(ext) {
                s = String(s.dropLast(ext.count))
            }
        }
        s = s.replacingOccurrences(of: "_", with: " ")
        if let rx = try? NSRegularExpression(pattern: #"\s+"#) {
            s = rx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: " ")
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 24 {
            let replacements: [(String, String)] = [
                (#"^LAMPIRAN\s+"#, ""),
                (#"SURAT\s+PERSETUJUAN\s+PENGELUARAN\s+BARANG"#, "SPPB"),
                (#"PEMBERITAHUAN\s+IMPOR\s+BARANG"#, "PIB"),
                (#"COMMERCIAL\s+INVOICE"#, "INVOICE"),
                (#"PACKING\s+LIST"#, "PL"),
                (#"BILL\s+OF\s+LADING"#, "B/L"),
                (#"DOKUMEN\s+PELENGKAP"#, "DOKAP"),
                (#"NOMOR\s+"#, "No. "),
                (#"TANGGAL\s+"#, "Tgl ")
            ]
            for (pat, rep) in replacements {
                if let rx = try? NSRegularExpression(pattern: pat, options: .caseInsensitive) {
                    s = rx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: rep)
                }
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 13. Photos Library Batch Exporter ("Simpan (N)" in Galeri Terpisah v2)

enum PhotosLibraryExporter {
    static func saveImages(_ images: [UIImage]) async -> Int {
        guard !images.isEmpty else { return 0 }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return 0 }
        var saved = 0
        for img in images {
            let ok: Bool = await withCheckedContinuation { cont in
                PHPhotoLibrary.shared().performChanges({
                    PHAssetChangeRequest.creationRequestForAsset(from: img)
                }) { success, _ in
                    cont.resume(returning: success)
                }
            }
            if ok { saved += 1 }
        }
        return saved
    }
}
