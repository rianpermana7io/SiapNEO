import SwiftUI
import UIKit

// MARK: - Upload Navigation Context

struct UploadFotoContext: Equatable {
    let pib: PibDocument
    let nokon: String
    let containers: [ContainerItem]
}

struct BarconFormTarget: Identifiable {
    let id = UUID()
    let pib: PibDocument
    let isKendalaTemuan: Bool
    var title: String { isKendalaTemuan ? "Kendala / Temuan Pemeriksaan" : "Aju Barcon" }
    var formId: String {
        isKendalaTemuan
            ? BarconFormConstants.kendalaTemuanFormId
            : BarconFormConstants.barconFormId
    }
    var formUrl: URL {
        BarconFormConstants.viewFormUrl(formId: formId)
    }
}

// MARK: - App State

@MainActor
final class AppState: ObservableObject {
    @Published var session: UserSession?
    @Published var pibs: [PibDocument] = []
    @Published var lorongItems: [InstruksiLorongItem] = []
    @Published var assignedIps: [AssignedIpItem] = []
    @Published var isLoadingPibs = false
    @Published var isLoadingLorong = false
    @Published var isLoadingAssignedIps = false
    @Published var lastPibError: String?
    @Published var assignedIpError: String?
    @Published var assignedIpTotal = 0
    @Published var assignedIpHasMore = false
    @Published var lastUpdatedText: String = ""
    @Published var toastMessage: String?

    // Navigation state (Matches Android v2 ScreenHome / HomeSubView)
    @Published var activeTab: SiapBottomTab = .beranda
    @Published var selectedPib: PibDocument?
    @Published var activeGalleryContext: GalleryContext?
    @Published var activeUploadContext: UploadFotoContext?
    @Published var activeDokap: DokapTarget?
    @Published var isHeaderRincianExpanded = false
    @Published var selectedPibContainerCount = 0
    @Published var showAkunSheet = false
    @Published var showManualSheet = false
    @Published var showRedistSheet = false
    @Published var showHoldSheet = false
    @Published var preselectedRedistPib: PibDocument?
    @Published var redistHistory: [RedistHistoryItem] = []
    @Published var holdHistory: [HoldHistoryItem] = []
    @Published var pendingBrowseQuery: String?
    @Published var pendingBrowseAutoExpand = false
    @Published var browseReturnToTps = false
    @Published var browseOriginTab: SiapBottomTab?
    @Published var onlinePhotoCounts: [String: Int] = [:]
    @Published var containerLocations: [String: String] = [:]
    @Published var submittedKendalaKeys: Set<String> = []
    @Published var submittedTemuanKeys: Set<String> = []
    let locationManager = LocationManager()

    // TPS Monitoring State (Matches Android HomeUiState.tpsSnapshot)
    @Published var tpsSnapshot = TpsMonitorSnapshot()
    @Published var activeTpsSource: TpsSource = .graha

    @Published var availableUpdate: AppUpdateInfo?
    @Published var showUpdatePromptSheet = false
    @Published var isCheckingUpdate = false
    @Published var lastUpdateCheckText: String = ""
    @Published var autoCheckUpdates: Bool {
        didSet { UserDefaults.standard.set(autoCheckUpdates, forKey: autoCheckUpdatesKey) }
    }
    @Published var barconSheetTarget: BarconFormTarget?
    @Published var submittedBarconKeys: Set<String> = []
    @Published var bapFormState: BapFormUiState?
    @Published var isOpeningBapForm = false
    @Published var globalLoadingMessage: String?

    // Theme & UI Density (Matches Android ThemeState)
    @Published var themeMode: SiapThemeMode {
        didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: themeModeKey) }
    }
    @Published var uiDensity: SiapUiDensity {
        didSet { UserDefaults.standard.set(uiDensity.rawValue, forKey: densityKey) }
    }

    private let sessionKey = "siapneo_ios_session_v2"
    private let rememberedUserKey = "siapneo_ios_remembered_user"
    private let themeModeKey = "siapneo_ios_theme_mode"
    private let densityKey = "siapneo_ios_ui_density"
    private let autoCheckUpdatesKey = "siapneo_ios_auto_check_updates"
    private let snoozedUpdateBuildKey = "siapneo_ios_snoozed_update_build"
    private let lastRunBuildKey = "siapneo_ios_last_run_build"
    private var lastAutoCheckAt: Date = .distantPast
    private var foregroundPollTask: Task<Void, Never>?
    private var foregroundPollerStartedOnce = false
    private var lastDocCheckAt: Date = .distantPast
    private var pendingNotificationTarget: NotificationOpenRequest?
    private var lastTpsFetchAt: Date = .distantPast
    private var tpsRefreshTask: Task<Void, Never>?
    private var bapDraftSaveTask: Task<Void, Never>?
    private var npctImporterObserver: NSObjectProtocol?

    var rememberedUsername: String {
        get { UserDefaults.standard.string(forKey: rememberedUserKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: rememberedUserKey) }
    }

    var isCompact: Bool { uiDensity == .compactPro }

    init() {
        let savedTheme = UserDefaults.standard.string(forKey: "siapneo_ios_theme_mode") ?? "system"
        self.themeMode = SiapThemeMode(rawValue: savedTheme) ?? .system
        let savedDensity = UserDefaults.standard.string(forKey: "siapneo_ios_ui_density") ?? "STANDARD"
        self.uiDensity = SiapUiDensity(rawValue: savedDensity) ?? .standard
        if UserDefaults.standard.object(forKey: "siapneo_ios_auto_check_updates") == nil {
            self.autoCheckUpdates = true
        } else {
            self.autoCheckUpdates = UserDefaults.standard.bool(forKey: "siapneo_ios_auto_check_updates")
        }
        let savedBarcons = UserDefaults.standard.stringArray(forKey: "siapneo_submitted_barcons") ?? []
        self.submittedBarconKeys = Set(savedBarcons)
        let savedKendala = UserDefaults.standard.stringArray(forKey: "siapneo_submitted_kendala") ?? []
        self.submittedKendalaKeys = Set(savedKendala)
        let savedTemuan = UserDefaults.standard.stringArray(forKey: "siapneo_submitted_temuan") ?? []
        self.submittedTemuanKeys = Set(savedTemuan)

        if let data = UserDefaults.standard.data(forKey: sessionKey),
           let saved = try? JSONDecoder().decode(UserSession.self, from: data),
           !saved.nip.isEmpty {
            self.session = saved
            WaTemplatesStore.shared.syncSessionSenderName(saved.namaPemeriksa)
        }

        let prevBuild = UserDefaults.standard.integer(forKey: lastRunBuildKey)
        let nowBuild = Int((Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "223") ?? 223
        if prevBuild > 0 && nowBuild > prevBuild {
            let ver = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.0.0"
            self.toastMessage = "SIAP NEO berhasil diperbarui ke v\(ver)!"
        }
        UserDefaults.standard.set(nowBuild, forKey: lastRunBuildKey)

        // Restore non-expired TPS monitoring cache (matches Android HomeViewModel init)
        if let cached = TpsMonitorCache.shared.load(),
           !TpsMonitorCache.isExpired(timestampMillis: cached.timestampMillis) {
            self.tpsSnapshot = cached.snapshot
        }

        self.npctImporterObserver = NotificationCenter.default.addObserver(
            forName: .siapNpctImportersUpdated,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let map = note.object as? [String: String], !map.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.applyLateNpctImporters(map)
            }
        }
    }

    func selectRootTab(_ tab: SiapBottomTab) {
        isHeaderRincianExpanded = false
        activeTab = tab
        switch tab {
        case .graha:
            activeTpsSource = .graha
            CoachMarkStore.shared.startTourIfUnseen(.tpsGraha)
        case .npct:
            activeTpsSource = .npct
        case .tpsl:
            activeTpsSource = .tpsl
        case .beranda:
            CoachMarkStore.shared.startTourIfUnseen(.beranda)
        case .daftarIp:
            CoachMarkStore.shared.startTourIfUnseen(.daftarIp)
        case .browse:
            CoachMarkStore.shared.startTourIfUnseen(.browse)
        }
    }

    func navigateBack() {
        isHeaderRincianExpanded = false
        if activeDokap != nil {
            activeDokap = nil
        } else if activeUploadContext != nil {
            activeUploadContext = nil
        } else if activeGalleryContext != nil {
            activeGalleryContext = nil
        } else if selectedPib != nil {
            selectedPib = nil
        }
    }

    func openPib(_ pib: PibDocument) {
        isHeaderRincianExpanded = false
        activeDokap = nil
        activeUploadContext = nil
        activeGalleryContext = nil
        selectedPib = pib
        CoachMarkStore.shared.startTourIfUnseen(.rincianPib)
    }

    func openGallery(pib: PibDocument, nokon: String, isLcl: Bool, containerItem: ContainerItem?, allContainers: [ContainerItem]) {
        isHeaderRincianExpanded = false
        activeUploadContext = nil
        activeGalleryContext = GalleryContext(
            pib: pib,
            nokon: nokon,
            isLcl: isLcl,
            containerItem: containerItem,
            allContainers: allContainers
        )
    }

    func openUpload(pib: PibDocument, nokon: String, containers: [ContainerItem]) {
        isHeaderRincianExpanded = false
        activeUploadContext = UploadFotoContext(pib: pib, nokon: nokon, containers: containers)
    }

    func openRedistFormForPib(_ pib: PibDocument) {
        preselectedRedistPib = pib
        showRedistSheet = true
    }

    /// Exact port of Android HomeViewModel.openPibByNumber + searchPibInBrowse from Monitoring TPS
    func openPibFromTps(noPib: String, fallbackQuery: String) {
        let digits = noPib.filter(\.isNumber)
        let normTarget = String(digits.drop(while: { $0 == "0" }))
        if !digits.isEmpty {
            if let existing = pibs.first(where: { doc in
                let d = doc.noPib.filter(\.isNumber)
                let nd = String(d.drop(while: { $0 == "0" }))
                return d == digits || (!normTarget.isEmpty && nd == normTarget)
            }) {
                openPib(existing)
                return
            }
        }
        let query = !digits.isEmpty ? digits : fallbackQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            showToast("Nomor PIB tidak tersedia untuk baris ini")
            return
        }
        searchPibInBrowse(query: query, fromTps: true, origin: activeTab)
    }

    func searchPibInBrowse(query: String, fromTps: Bool = true, origin: SiapBottomTab? = nil) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isHeaderRincianExpanded = false
        selectedPib = nil
        activeGalleryContext = nil
        activeUploadContext = nil
        activeDokap = nil
        browseOriginTab = origin ?? (fromTps ? activeTab : nil)
        browseReturnToTps = (browseOriginTab != nil)
        pendingBrowseAutoExpand = true
        pendingBrowseQuery = trimmed
        activeTab = .browse
    }

    // MARK: - Barcon, Kendala/Temuan, Quick BAP & TrollStore Auto-Update

    private func barconKey(for pib: PibDocument) -> String {
        let d = pib.noPib.filter(\.isNumber)
        return d.isEmpty ? pib.kodeTiket : d
    }

    func isKendalaSubmitted(for pib: PibDocument) -> Bool {
        submittedKendalaKeys.contains(barconKey(for: pib))
    }

    func isTemuanSubmitted(for pib: PibDocument) -> Bool {
        submittedTemuanKeys.contains(barconKey(for: pib))
    }

    func markKendalaTemuanSubmitted(for pib: PibDocument, isTemuan: Bool = false) {
        let key = barconKey(for: pib)
        if isTemuan {
            submittedTemuanKeys.insert(key)
            UserDefaults.standard.set(Array(submittedTemuanKeys), forKey: "siapneo_submitted_temuan")
        } else {
            submittedKendalaKeys.insert(key)
            UserDefaults.standard.set(Array(submittedKendalaKeys), forKey: "siapneo_submitted_kendala")
        }
    }

    func isBarconSubmitted(for pib: PibDocument) -> Bool {
        submittedBarconKeys.contains(barconKey(for: pib))
    }

    func toggleBarconSubmitted(for pib: PibDocument) {
        let key = barconKey(for: pib)
        if submittedBarconKeys.contains(key) {
            submittedBarconKeys.remove(key)
            showToast("Status Aju Barcon PIB \(pib.noPib) dibatalkan")
        } else {
            submittedBarconKeys.insert(key)
            showToast("Aju Barcon PIB \(pib.noPib) ditandai sudah diajukan")
        }
        UserDefaults.standard.set(Array(submittedBarconKeys), forKey: "siapneo_submitted_barcons")
    }

    func markBarconSubmitted(for pib: PibDocument) {
        let key = barconKey(for: pib)
        guard !submittedBarconKeys.contains(key) else { return }
        submittedBarconKeys.insert(key)
        UserDefaults.standard.set(Array(submittedBarconKeys), forKey: "siapneo_submitted_barcons")
        showToast("Aju Barcon PIB \(pib.noPib) terekam & ditandai selesai!")
    }

    /// Exact port of Android HomeViewModel.prefillBarconAnswers PIB enrichment from headerPibList
    private func resolvedPibForForm(_ pib: PibDocument) -> PibDocument {
        let targetTiket = pib.kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetDigits = String(pib.noPib.filter(\.isNumber).drop(while: { $0 == "0" }))
        guard let full = pibs.first(where: { doc in
            let docTiket = doc.kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
            if !targetTiket.isEmpty && !docTiket.isEmpty {
                return docTiket.caseInsensitiveCompare(targetTiket) == .orderedSame
            }
            let docDigits = String(doc.noPib.filter(\.isNumber).drop(while: { $0 == "0" }))
            return !targetDigits.isEmpty && docDigits == targetDigits
        }) else {
            return pib
        }
        func pick(_ primary: String, _ fallback: String) -> String {
            let p = BarconPrefillEngine.cleanServerField(primary)
            return p.isEmpty ? fallback : primary
        }
        return PibDocument(
            kodeTiket: pick(pib.kodeTiket, full.kodeTiket),
            noPib: pick(pib.noPib, full.noPib),
            tglPib: pick(pib.tglPib, full.tglPib),
            jenisDokumen: pick(pib.jenisDokumen, full.jenisDokumen),
            importir: pick(pib.importir, full.importir),
            kodeTps: pick(pib.kodeTps, full.kodeTps),
            jenisKontainer: pick(pib.jenisKontainer, full.jenisKontainer),
            ipCeisa: pick(pib.ipCeisa, full.ipCeisa),
            namaPfpd: pick(pib.namaPfpd, full.namaPfpd),
            noHpPfpd: pick(pib.noHpPfpd, full.noHpPfpd),
            atensi: pick(pib.atensi, full.atensi),
            namaPj: pick(pib.namaPj, full.namaPj),
            hpPj: pick(pib.hpPj, full.hpPj),
            nomorBap: pick(pib.nomorBap, full.nomorBap),
            tglBap: pick(pib.tglBap, full.tglBap),
            persentasePeriksa: pick(pib.persentasePeriksa, full.persentasePeriksa),
            status: pick(pib.status, full.status),
            jumlahItem: pick(pib.jumlahItem, full.jumlahItem),
            barcon: pick(pib.barcon, full.barcon),
            pendampingan: pick(pib.pendampingan, full.pendampingan),
            bidangPendamping: pick(pib.bidangPendamping, full.bidangPendamping),
            namaPendamping: pick(pib.namaPendamping, full.namaPendamping),
            kendala: pick(pib.kendala, full.kendala),
            cluster: pick(pib.cluster, full.cluster)
        )
    }

    func openBarconForm(for pib: PibDocument) {
        barconSheetTarget = BarconFormTarget(pib: resolvedPibForForm(pib), isKendalaTemuan: false)
    }

    func openKendalaTemuanForm(for pib: PibDocument) {
        barconSheetTarget = BarconFormTarget(pib: resolvedPibForForm(pib), isKendalaTemuan: true)
    }

    func openBapForPib(_ pib: PibDocument) async {
        guard let sess = session else { return }
        showToast("Mencari dokumen BAP PIB \(pib.noPib)...")
        if let dokap = try? await SiapApiClient.shared.fetchDokumen(kodeTiket: pib.kodeTiket) {
            for (k, v) in dokap {
                if k.lowercased().contains("bap") {
                    if let u = URL(string: SiapApiClient.shared.absolutizeSiap3(v)) {
                        activeDokap = DokapTarget(title: "BAP • PIB \(pib.noPib)", url: u)
                        return
                    }
                }
            }
        }
        if let bapStr = try? await SiapApiClient.shared.fetchBapUrlForPib(
            username: sess.username,
            password: sess.password,
            fallbackEmail: sess.usernameEmail,
            noPib: pib.noPib
        ), let u = URL(string: bapStr) {
            activeDokap = DokapTarget(title: "BAP • PIB \(pib.noPib)", url: u)
            return
        }
        showToast("Dokumen BAP untuk PIB \(pib.noPib) belum tersedia di server")
    }

    // MARK: - Native BAP Form Builder (1:1 Port of Android HomeViewModel BAP Orchestration)

    func hasPublishedBap(for pib: PibDocument) -> Bool {
        if pib.isSudahBap { return true }
        return assignedIps.contains { $0.isSudahBap && SiapBapStatusHelper.matchesAssignedItem(pib: pib, assigned: $0) }
    }

    func openBapBuilder(for pib: PibDocument) {
        let normNoPib = SiapBapStatusHelper.normalizeNumericKey(pib.noPib)
        let matched = assignedIps.first { item in
            SiapBapStatusHelper.normalizeNumericKey(item.noPib) == normNoPib
                || (!pib.kodeTiket.isEmpty && item.kodeTiket.caseInsensitiveCompare(pib.kodeTiket) == .orderedSame)
        }
        let targetItem = matched ?? AssignedIpItem(
            kodeTiket: pib.kodeTiket,
            noPib: pib.noPib,
            tglPib: pib.tglPib,
            importir: pib.importir,
            jenisDokumen: pib.jenisDokumen,
            jenisKontainer: pib.jenisKontainer,
            jumlahKontainer: "\(pib.jumlahItem) Item",
            tps: pib.kodeTps,
            waktuIp: pib.ipCeisa,
            status: pib.status,
            namaPj: pib.namaPj,
            hpPj: pib.hpPj,
            namaPfpd: pib.namaPfpd,
            hpPfpd: pib.noHpPfpd,
            atensi: pib.atensi,
            hashId: "",
            linkCetakBap: "",
            linkBuatBap: ""
        )
        openBapBuilder(item: targetItem)
    }

    func openBapBuilder(item: AssignedIpItem) {
        if item.isSudahBap {
            BapDraftStore.shared.delete(kodeTiket: item.kodeTiket)
            showToast("Dokumen ini berstatus SUDAH BAP dan tidak dapat diedit lagi")
            return
        }
        if isOpeningBapForm || bapFormState != nil {
            return
        }
        guard let sess = session else {
            showToast("Silakan login terlebih dahulu")
            return
        }
        let customUser = (UserDefaults.standard.string(forKey: "siapneo_siap3_user") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let customPass = UserDefaults.standard.string(forKey: "siapneo_siap3_pass") ?? ""
        let effUser = customUser.isEmpty ? sess.username.trimmingCharacters(in: .whitespacesAndNewlines) : customUser
        let effPass = customPass.isEmpty ? sess.password : customPass
        if effUser.isEmpty || effPass.isEmpty {
            showToast("Kredensial SIAP 3.0 belum diisi di menu Akun")
            return
        }

        isOpeningBapForm = true
        globalLoadingMessage = "Membuka formulir BAP SIAP 3.0..."

        Task {
            defer {
                self.isOpeningBapForm = false
                self.globalLoadingMessage = nil
            }
            do {
                let form = try await SiapApiClient.shared.loadBapForm(
                    username: sess.username,
                    password: sess.password,
                    fallbackEmail: sess.usernameEmail,
                    item: item
                )
                let initialState = BapFormUiState(
                    item: item,
                    form: form,
                    values: form.initialValues()
                )
                let withDraft = attachBapDraftOffer(to: initialState)
                self.bapFormState = withDraft
                self.updateBapPhotoCount(for: item)
            } catch {
                self.showToast(error.localizedDescription.isEmpty ? "Gagal membuka formulir BAP" : error.localizedDescription)
            }
        }
    }

    private func attachBapDraftOffer(to state: BapFormUiState) -> BapFormUiState {
        guard let loaded = BapDraftStore.shared.load(kodeTiket: state.item.kodeTiket) else {
            return state
        }
        let initial = state.form.initialValues()
        let edited = BapDraftStore.editedValues(
            values: loaded.values,
            initial: initial,
            restorable: state.restorableFieldNames
        )
        let hasRealDiff = edited.contains { key, val in
            let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && val != (initial[key] ?? "")
        }
        if !hasRealDiff {
            BapDraftStore.shared.delete(kodeTiket: state.item.kodeTiket)
            return state
        }
        var next = state
        next.draft = BapDraftStore.Draft(savedAtMillis: loaded.savedAtMillis, values: edited)
        return next
    }

    private func updateBapPhotoCount(for item: AssignedIpItem) {
        let targetKode = item.kodeTiket
        Task {
            let photos = await SiapApiClient.shared.fetchDocumentPhotos(kodeTiket: targetKode)
            guard var current = self.bapFormState,
                  current.item.kodeTiket == targetKode else { return }
            current.photoCount = photos?.count ?? 1
            current.photoItemNumbers = photos.map { SiapApiClient.photoItemNumbers(from: $0) } ?? []
            self.bapFormState = current
        }
    }

    func updateBapValue(name: String, value: String) {
        guard var current = bapFormState, !current.isSubmitting else { return }
        current.values[name] = value
        bapFormState = current
        scheduleBapDraftSave()
    }

    func applyBapDraft() {
        guard var current = bapFormState, let draft = current.draft else { return }
        for (k, v) in draft.values {
            current.values[k] = v
        }
        current.draft = nil
        bapFormState = current
        scheduleBapDraftSave()
    }

    func discardBapDraft() {
        guard var current = bapFormState else { return }
        bapDraftSaveTask?.cancel()
        bapDraftSaveTask = nil
        BapDraftStore.shared.delete(kodeTiket: current.item.kodeTiket)
        current.draft = nil
        bapFormState = current
    }

    func closeBapBuilder() {
        guard let current = bapFormState, !current.isSubmitting else { return }
        bapDraftSaveTask?.cancel()
        bapDraftSaveTask = nil
        BapDraftStore.shared.delete(kodeTiket: current.item.kodeTiket)
        bapFormState = nil
    }

    private func scheduleBapDraftSave() {
        bapDraftSaveTask?.cancel()
        bapDraftSaveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled,
                  let current = self.bapFormState,
                  current.draft == nil else { return }
            let edited = BapDraftStore.editedValues(
                values: current.values,
                initial: current.form.initialValues(),
                restorable: current.restorableFieldNames
            )
            BapDraftStore.shared.save(kodeTiket: current.item.kodeTiket, edited: edited)
        }
    }

    func submitBapForm() async {
        guard var state = bapFormState, !state.isSubmitting else { return }

        // Exact client-side validations from Android HomeViewModel.submitBapForm
        if let count = state.photoCount, count == 0 {
            showToast("Tambahkan foto dahulu sebelum menyimpan BAP")
            return
        }
        let values = state.values
        if state.form.field("id_pelayanan") != nil {
            let idPel = (values["id_pelayanan"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if idPel.isEmpty {
                showToast("Data Tidak Boleh Kosong")
                return
            }
        }
        if (values["barcon"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("YA") == .orderedSame,
           state.form.field("nopl[]") != nil {
            if BapWebForm.splitMulti(values["nopl[]"] ?? "").isEmpty {
                showToast("Pilih Nomor Item Barang")
                return
            }
        }
        if (values["pendampingan"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("YA") == .orderedSame {
            let namaPendamping = (values["nama_pendamping"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if namaPendamping.isEmpty {
                showToast("Isi Nama Pendamping")
                return
            }
        }

        guard let sess = session else {
            showToast("Sesi login tidak aktif")
            return
        }

        state.isSubmitting = true
        bapFormState = state

        do {
            let outcome = try await SiapApiClient.shared.submitBapForm(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                form: state.form,
                values: values
            )

            switch outcome {
            case .success:
                bapDraftSaveTask?.cancel()
                bapDraftSaveTask = nil
                BapDraftStore.shared.delete(kodeTiket: state.item.kodeTiket)

                let namaPengurus = (values["nama_pengurus"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let targetTiket = state.item.kodeTiket
                let targetNoPib = SiapBapStatusHelper.normalizeNumericKey(state.item.noPib)
                assignedIps = assignedIps.map { row in
                    let sameTiket = !targetTiket.isEmpty && row.kodeTiket.caseInsensitiveCompare(targetTiket) == .orderedSame
                    let samePib = !targetNoPib.isEmpty && SiapBapStatusHelper.normalizeNumericKey(row.noPib) == targetNoPib
                    if sameTiket || samePib {
                        return row.withUpdatedStatus("Sudah BAP", namaPj: namaPengurus.isEmpty ? nil : namaPengurus)
                    }
                    return row
                }

                bapFormState = nil
                showToast("Data Berhasil Disimpan")

                Task {
                    await self.loadAssignedIps(reset: true)
                    await self.loadPibs()
                }

            case .rejected(let message):
                if var cur = bapFormState {
                    cur.isSubmitting = false
                    bapFormState = cur
                }
                showToast(message)
            }
        } catch {
            if var cur = bapFormState {
                cur.isSubmitting = false
                bapFormState = cur
            }
            showToast(error.localizedDescription.isEmpty ? "Gagal menyimpan BAP" : error.localizedDescription)
            Task { await self.loadAssignedIps(reset: true) }
        }
    }

    var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.19.7"
    }

    var currentAppBuild: Int {
        Int((Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "147") ?? 147
    }

    var isTrollStoreUrlSchemeReady: Bool {
        guard let url = URL(string: "apple-magnifier://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    func checkForAppUpdate(silent: Bool, force: Bool = false) async {
        if silent && !autoCheckUpdates { return }
        if silent && !force && Date().timeIntervalSince(lastAutoCheckAt) < 900 {
            return
        }
        if isCheckingUpdate { return }
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }
        lastAutoCheckAt = Date()

        guard let info = await SiapApiClient.shared.checkLatestReleaseUpdate() else {
            if !silent { showToast("Gagal memeriksa pembaruan dari server update") }
            return
        }
        let df = SiapCrypto.wibFormatter("HH:mm")
        lastUpdateCheckText = "Dicek \(df.string(from: Date())) WIB"

        let isNewer = SiapApiClient.shared.isVersionNewer(
            remoteVersion: info.remoteVersion,
            remoteBuild: info.remoteBuild,
            localVersion: currentAppVersion,
            localBuild: currentAppBuild
        )
        if isNewer {
            availableUpdate = info
            let snoozedBuild = UserDefaults.standard.integer(forKey: snoozedUpdateBuildKey)
            if !silent || info.mandatory || snoozedBuild != info.remoteBuild {
                showUpdatePromptSheet = true
            }
            if !silent {
                showToast("Pembaruan v\(info.remoteVersion) (\(info.remoteBuild)) tersedia!")
            }
        } else {
            availableUpdate = nil
            showUpdatePromptSheet = false
            if !silent { showToast("SIAP NEO sudah versi terbaru (v\(currentAppVersion))") }
        }
    }

    func dismissUpdatePrompt(snoozeBuild: Bool) {
        if snoozeBuild, let upd = availableUpdate {
            UserDefaults.standard.set(upd.remoteBuild, forKey: snoozedUpdateBuildKey)
        }
        showUpdatePromptSheet = false
    }

    func triggerTrollStoreUpdate(_ info: AppUpdateInfo) {
        showUpdatePromptSheet = false
        let encoded = info.ipaDownloadUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? info.ipaDownloadUrl
        if let trollUrl = URL(string: "apple-magnifier://install?url=\(encoded)"),
           UIApplication.shared.canOpenURL(trollUrl) {
            UIApplication.shared.open(trollUrl)
        } else if let directUrl = URL(string: info.ipaDownloadUrl) {
            showToast("URL Scheme TrollStore belum aktif — membuka unduhan Safari")
            UIApplication.shared.open(directUrl)
        }
    }

    func openDirectIpaDownload(_ info: AppUpdateInfo) {
        showUpdatePromptSheet = false
        if let directUrl = URL(string: info.ipaDownloadUrl) {
            UIApplication.shared.open(directUrl)
        }
    }

    func saveSession(_ s: UserSession) {
        self.session = s
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: sessionKey)
        }
    }

    func logout() {
        stopForegroundDocPolling()
        foregroundPollerStartedOnce = false
        lastDocCheckAt = .distantPast
        pendingNotificationTarget = nil
        self.session = nil
        self.pibs = []
        self.assignedIps = []
        self.assignedIpTotal = 0
        self.assignedIpHasMore = false
        self.assignedIpError = nil
        self.lorongItems = []
        self.redistHistory = []
        self.holdHistory = []
        self.showRedistSheet = false
        self.showHoldSheet = false
        self.selectedPib = nil
        self.activeGalleryContext = nil
        self.activeUploadContext = nil
        self.activeDokap = nil
        self.isHeaderRincianExpanded = false
        self.showAkunSheet = false
        self.onlinePhotoCounts = [:]
        self.containerLocations = [:]
        self.preselectedRedistPib = nil
        self.bapFormState = nil
        self.isOpeningBapForm = false
        self.globalLoadingMessage = nil
        self.bapDraftSaveTask?.cancel()
        self.bapDraftSaveTask = nil
        self.activeTab = .beranda
        self.tpsRefreshTask?.cancel()
        self.tpsRefreshTask = nil
        self.tpsSnapshot = TpsMonitorSnapshot()
        self.lastTpsFetchAt = .distantPast
        TpsMonitorCache.shared.clear()
        CaptureDraftStore.shared.clear()
        SiapApiClient.shared.invalidateSiap3Session()
        UserDefaults.standard.removeObject(forKey: sessionKey)
        Task { await SiapNotificationManager.shared.onLogout() }
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if toastMessage == msg { toastMessage = nil }
        }
    }

    private func sortPibs(_ list: [PibDocument]) -> [PibDocument] {
        list.sorted { a, b in
            let ka = SiapApiClient.shared.toSortableTimestamp(a.tglPib)
            let kb = SiapApiClient.shared.toSortableTimestamp(b.tglPib)
            if ka != kb { return ka > kb }
            return a.noPib > b.noPib
        }
    }

    func loadPibs() async {
        guard let nip = session?.nip, !nip.isEmpty else { return }
        isLoadingPibs = true
        lastPibError = nil
        defer { isLoadingPibs = false }
        do {
            let fetched = try await SiapApiClient.shared.fetchHomescreen(nip: nip)
            lastDocCheckAt = Date()
            pibs = sortPibs(fetched)
            let df = SiapCrypto.wibFormatter("HH:mm")
            lastUpdatedText = "Diperbarui \(df.string(from: Date())) WIB"
            _ = await SiapNotificationManager.shared.handleFetchedDocuments(fetched, nip: nip, isBackground: false)
            refinePendingNotificationTarget(with: pibs)
            reconcileTpsSnapshotMyTasks()
        } catch {
            lastPibError = error.localizedDescription
            showToast("Gagal memuat PIB: \(error.localizedDescription)")
        }
    }

    // MARK: - New Document Foreground Polling & Notification Deep-Link (Exact Android HomeViewModel Port)

    func startForegroundDocPolling() {
        guard session != nil else { return }
        if let existing = foregroundPollTask, !existing.isCancelled {
            return
        }
        let resumedFromBackground = foregroundPollerStartedOnce
        foregroundPollerStartedOnce = true
        foregroundPollTask = Task { [weak self] in
            guard let self else { return }
            if !resumedFromBackground {
                try? await Task.sleep(nanoseconds: SiapNotificationManager.foregroundPollIntervalNs)
            } else {
                let elapsed = Date().timeIntervalSince(self.lastDocCheckAt)
                if elapsed >= 0 && elapsed < SiapNotificationManager.resumeMinGapSeconds {
                    let remainNs = UInt64((SiapNotificationManager.resumeMinGapSeconds - elapsed) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: remainNs)
                }
            }
            while !Task.isCancelled {
                _ = await self.checkNewDocsOnce(manual: false)
                if Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: SiapNotificationManager.foregroundPollIntervalNs)
            }
        }
    }

    func stopForegroundDocPolling() {
        foregroundPollTask?.cancel()
        foregroundPollTask = nil
    }

    @discardableResult
    func checkNewDocsOnce(manual: Bool = false) async -> Int {
        guard let nip = session?.nip, !nip.isEmpty else { return 0 }
        if !manual && isLoadingPibs { return 0 }
        do {
            let fetched = try await SiapApiClient.shared.fetchHomescreen(nip: nip)
            lastDocCheckAt = Date()
            pibs = sortPibs(fetched)
            let df = SiapCrypto.wibFormatter("HH:mm")
            lastUpdatedText = "Diperbarui \(df.string(from: Date())) WIB"
            let newCount = await SiapNotificationManager.shared.handleFetchedDocuments(fetched, nip: nip, isBackground: false)
            refinePendingNotificationTarget(with: pibs)
            reconcileTpsSnapshotMyTasks()
            if manual {
                if newCount > 0 {
                    showToast("Ditemukan \(newCount) dokumen baru!")
                } else {
                    showToast("Tidak ada dokumen baru • \(pibs.count) PIB aktif")
                }
            }
            return newCount
        } catch {
            if manual {
                showToast("Gagal memeriksa dokumen baru: \(error.localizedDescription)")
            }
            return 0
        }
    }

    func applyBackgroundFetchedPibs(_ fetched: [PibDocument]) {
        lastDocCheckAt = Date()
        pibs = sortPibs(fetched)
        let df = SiapCrypto.wibFormatter("HH:mm")
        lastUpdatedText = "Diperbarui \(df.string(from: Date())) WIB"
        refinePendingNotificationTarget(with: pibs)
        reconcileTpsSnapshotMyTasks()
    }

    private func matchesNotificationTarget(_ doc: PibDocument, kodeTiket: String, noPib: String) -> Bool {
        let tk = kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tk.isEmpty && tk != "-" && doc.kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(tk) == .orderedSame {
            return true
        }
        let targetDigits = noPib.filter(\.isNumber)
        let docDigits = doc.noPib.filter(\.isNumber)
        if !targetDigits.isEmpty && !docDigits.isEmpty {
            let nt = String(targetDigits.drop(while: { $0 == "0" }))
            let nd = String(docDigits.drop(while: { $0 == "0" }))
            return targetDigits == docDigits || (!nt.isEmpty && nt == nd)
        }
        return false
    }

    private func refinePendingNotificationTarget(with docs: [PibDocument]) {
        guard let pending = pendingNotificationTarget else { return }
        guard let matched = docs.first(where: { matchesNotificationTarget($0, kodeTiket: pending.kodeTiket, noPib: pending.noPib) }) else {
            return
        }
        pendingNotificationTarget = nil
        if let current = selectedPib,
           matchesNotificationTarget(current, kodeTiket: pending.kodeTiket, noPib: pending.noPib) {
            selectedPib = matched
        }
    }

    func handleNotificationOpen(_ request: NotificationOpenRequest) {
        if let phone = request.hubPjPhone, !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            openWhatsApp(phone: phone, message: request.hubPjMessage ?? "")
            return
        }

        let tk = request.kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        let np = request.noPib.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tk.isEmpty || !np.isEmpty else { return }

        let matched = pibs.first { matchesNotificationTarget($0, kodeTiket: tk, noPib: np) }
        let target: PibDocument
        if let matched {
            target = matched
            pendingNotificationTarget = nil
        } else {
            target = request.pib ?? PibDocument(
                kodeTiket: tk,
                noPib: np,
                tglPib: "",
                jenisDokumen: "PIB",
                importir: "-",
                kodeTps: "-",
                jenisKontainer: "-",
                ipCeisa: "-",
                namaPfpd: "-",
                noHpPfpd: "",
                atensi: "",
                namaPj: "-",
                hpPj: "",
                nomorBap: "",
                tglBap: "-",
                persentasePeriksa: "-",
                status: "Aktif",
                jumlahItem: "-",
                barcon: "-",
                pendampingan: "-",
                bidangPendamping: "-",
                namaPendamping: "-",
                kendala: "-",
                cluster: "-"
            )
            pendingNotificationTarget = request
            Task { await loadPibs() }
        }

        activeTab = .beranda
        openPib(target)

        if request.openPibDocument {
            Task { await openPibPdf(for: target) }
        }
    }

    func openPibPdf(for pib: PibDocument) async {
        showToast("Membuka dokumen PIB \(pib.noPib)...")
        if !pib.kodeTiket.isEmpty,
           let dokap = try? await SiapApiClient.shared.fetchDokumen(kodeTiket: pib.kodeTiket) {
            for (k, v) in dokap where k.lowercased().contains("pib") {
                if let u = URL(string: SiapApiClient.shared.absolutizeSiap3(v)) {
                    activeDokap = DokapTarget(title: "PIB \(pib.noPib)", url: u)
                    return
                }
            }
            for (k, v) in dokap {
                let ku = k.uppercased()
                if !ku.contains("B/L") && !ku.contains("BILL") && !ku.contains("LADING"),
                   let u = URL(string: SiapApiClient.shared.absolutizeSiap3(v)) {
                    activeDokap = DokapTarget(title: "PIB \(pib.noPib)", url: u)
                    return
                }
            }
        }
        if let sess = session,
           let atts = try? await SiapApiClient.shared.fetchAttachmentsForPib(
               username: sess.username,
               password: sess.password,
               fallbackEmail: sess.usernameEmail,
               noPib: pib.noPib,
               importirHint: pib.importir
           ),
           let pibAtt = atts.first(where: { $0.namaDokumen.uppercased().contains("PIB") || $0.jenisDokumen.uppercased().contains("PIB") }),
           let u = URL(string: pibAtt.fileUrl) {
            activeDokap = DokapTarget(title: "PIB \(pib.noPib)", url: u)
            return
        }
        showToast("Dokumen PIB \(pib.noPib) belum tersedia — cek Lampiran Dokumen")
    }

    func loadAssignedIps(query: String = "", reset: Bool = true) async {
        guard let sess = session else { return }
        isLoadingAssignedIps = true
        assignedIpError = nil
        defer { isLoadingAssignedIps = false }
        let startIdx = reset ? 0 : assignedIps.count
        let pageSize = reset ? 25 : 15
        do {
            let res = try await SiapApiClient.shared.fetchAssignedIpList(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                start: startIdx,
                length: pageSize,
                query: query
            )
            if reset {
                assignedIps = res.items
            } else {
                let existing = Set(assignedIps.map(\.id))
                let fresh = res.items.filter { !existing.contains($0.id) }
                assignedIps.append(contentsOf: fresh)
            }
            assignedIpTotal = max(res.totalRecords, assignedIps.count)
            assignedIpHasMore = res.items.count >= pageSize && assignedIps.count < assignedIpTotal
            reconcileTpsSnapshotMyTasks()
        } catch {
            assignedIpError = error.localizedDescription
            showToast("Gagal memuat Daftar IP: \(error.localizedDescription)")
        }
    }

    func loadLorong() async {
        guard let nip = session?.nip, !nip.isEmpty else { return }
        isLoadingLorong = true
        defer { isLoadingLorong = false }
        do {
            let fetched = try await SiapApiClient.shared.fetchDetailKontainerNip(nip: nip)
            lorongItems = fetched.sorted { a, b in
                let ka = SiapApiClient.shared.toSortableTimestamp(a.tglPib)
                let kb = SiapApiClient.shared.toSortableTimestamp(b.tglPib)
                if ka != kb { return ka > kb }
                return a.noPib > b.noPib
            }
            reconcileTpsSnapshotMyTasks()
        } catch {
            showToast("Gagal memuat Instruksi Lorong: \(error.localizedDescription)")
        }
    }

    // MARK: - TPS Monitoring Snapshot, Enrichment & Reconciliation (1:1 Port of Android HomeViewModel)

    private func buildMyTaskSets() -> (pibs: Set<String>, containers: Set<String>) {
        var pibSet = Set<String>()
        for doc in pibs where !doc.noPib.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pibSet.insert(doc.noPib)
        }
        for item in lorongItems where !item.noPib.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pibSet.insert(item.noPib)
        }
        for ip in assignedIps where !ip.noPib.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pibSet.insert(ip.noPib)
        }
        var contSet = Set<String>()
        for item in lorongItems {
            let norm = TpsRowKit.normalizeContainer(item.noContainer)
            if !norm.isEmpty { contSet.insert(norm) }
        }
        return (pibSet, contSet)
    }

    private func buildPibMetadataLookup() -> [String: (tglPib: String, importir: String)] {
        var meta = TpsMonitorRepository.shared.getKnownPkbMetadata()

        func merge(noPib: String, tglPib: String, importir: String) {
            let key = TpsMonitorRepository.normalizePibKey(noPib)
            guard !key.isEmpty else { return }
            let cleanTgl = TpsRowKit.cleanServerField(tglPib, fallback: "")
            let cleanImp = TpsRowKit.cleanServerField(importir, fallback: "")
            let tglVal = (cleanTgl == "-") ? "" : cleanTgl
            let impVal = (cleanImp == "-") ? "" : cleanImp
            guard !tglVal.isEmpty || !impVal.isEmpty else { return }
            let prev = meta[key]
            meta[key] = (
                tglVal.isEmpty ? (prev?.tglPib ?? "") : tglVal,
                impVal.isEmpty ? (prev?.importir ?? "") : impVal
            )
        }

        for ip in assignedIps {
            merge(noPib: ip.noPib, tglPib: ip.tglPib, importir: ip.importir)
        }
        for item in lorongItems {
            merge(noPib: item.noPib, tglPib: item.tglPib, importir: "")
        }
        for doc in pibs {
            merge(noPib: doc.noPib, tglPib: doc.tglPib, importir: doc.importir)
        }
        return meta
    }

    private func reconcileSnapshot(_ raw: TpsMonitorSnapshot) -> TpsMonitorSnapshot {
        let sets = buildMyTaskSets()
        var reconciled = TpsMonitorRepository.recomputeMyTasks(
            snapshot: raw,
            activeMyPibs: sets.pibs,
            activeMyContainers: sets.containers
        )
        let meta = buildPibMetadataLookup()
        if !meta.isEmpty {
            reconciled.grahaRows = reconciled.grahaRows.map { row in
                let key = TpsMonitorRepository.normalizePibKey(row.noPib)
                guard !key.isEmpty, let info = meta[key] else { return row }
                let curTgl = TpsRowKit.cleanServerField(row.tglPib, fallback: "")
                let curImp = TpsRowKit.cleanServerField(row.importir, fallback: "")
                let newTgl = (curTgl.isEmpty || curTgl == "-") && !info.tglPib.isEmpty ? info.tglPib : row.tglPib
                let newImp = (curImp.isEmpty || curImp == "-") && !info.importir.isEmpty ? info.importir : row.importir
                if newTgl == row.tglPib && newImp == row.importir { return row }
                return row.with(tglPib: newTgl, importir: newImp)
            }
            reconciled.npctRows = reconciled.npctRows.map { row in
                let key = TpsMonitorRepository.normalizePibKey(row.noPib)
                guard !key.isEmpty, let info = meta[key] else { return row }
                let curTgl = TpsRowKit.cleanServerField(row.tglPib, fallback: "")
                let curImp = TpsRowKit.cleanServerField(row.importir, fallback: "")
                let newTgl = (curTgl.isEmpty || curTgl == "-") && !info.tglPib.isEmpty ? info.tglPib : row.tglPib
                let newImp = (curImp.isEmpty || curImp == "-") && !info.importir.isEmpty ? info.importir : row.importir
                if newTgl == row.tglPib && newImp == row.importir { return row }
                return row.with(tglPib: newTgl, importir: newImp)
            }
        }
        return reconciled
    }

    func reconcileTpsSnapshotMyTasks() {
        guard tpsSnapshot.hasAnyData else { return }
        let updated = reconcileSnapshot(tpsSnapshot)
        if updated != tpsSnapshot {
            tpsSnapshot = updated
            if updated.hasAnyData && !updated.isLoading {
                TpsMonitorCache.shared.saveInBackground(updated)
            }
        }
    }

    func applyLateNpctImporters(_ importersMap: [String: String]) {
        guard !tpsSnapshot.npctRows.isEmpty, !importersMap.isEmpty else { return }
        let pkbMeta = buildPibMetadataLookup()
        let enriched = TpsMonitorRepository.shared.enrichNpctRows(
            tpsSnapshot.npctRows,
            importersMap: importersMap,
            pkbMeta: pkbMeta
        )
        if enriched != tpsSnapshot.npctRows {
            var next = tpsSnapshot
            next.npctRows = enriched
            tpsSnapshot = next
            if next.hasAnyData && !next.isLoading {
                TpsMonitorCache.shared.saveInBackground(next)
            }
        }
    }

    func refreshTpsMonitoring(force: Bool = false) async {
        // Check TTL if non-forced refresh
        if !force {
            if let cached = TpsMonitorCache.shared.load(),
               TpsMonitorCache.isExpired(timestampMillis: cached.timestampMillis) {
                TpsMonitorCache.shared.clear()
                tpsSnapshot = TpsMonitorSnapshot()
                lastTpsFetchAt = .distantPast
            } else if tpsSnapshot.hasAnyData && Date().timeIntervalSince(lastTpsFetchAt) < 120 {
                reconcileTpsSnapshotMyTasks()
                return
            }
        }

        if tpsSnapshot.isLoading { return }

        let previous = tpsSnapshot
        tpsSnapshot.isLoading = true
        tpsSnapshot.errorMessage = nil

        let sets = buildMyTaskSets()
        let fetched = await TpsMonitorRepository.shared.fetchFullSnapshot(
            activeMyPibs: sets.pibs,
            activeMyContainers: sets.containers
        )

        // Preserve previous rows for any terminal that transiently failed if we already have them
        var merged = fetched
        if merged.grahaRows.isEmpty && merged.failedSources.contains("Graha") && !previous.grahaRows.isEmpty {
            merged.grahaRows = previous.grahaRows
        }
        if merged.npctRows.isEmpty && merged.failedSources.contains("NPCT") && !previous.npctRows.isEmpty {
            merged.npctRows = previous.npctRows
        }
        if merged.tpslRows.isEmpty && merged.failedSources.contains("TPSL") && !previous.tpslRows.isEmpty {
            merged.tpslRows = previous.tpslRows
        }
        if merged.errorMessage == nil && !merged.failedSources.isEmpty {
            let activeTag: String
            switch activeTpsSource {
            case .graha: activeTag = "Graha"
            case .npct: activeTag = "NPCT"
            case .tpsl: activeTag = "TPSL"
            }
            let activeEmpty = (activeTpsSource == .graha && merged.grahaRows.isEmpty)
                || (activeTpsSource == .npct && merged.npctRows.isEmpty)
                || (activeTpsSource == .tpsl && merged.tpslRows.isEmpty)
            if merged.failedSources.contains(activeTag) && activeEmpty {
                merged.errorMessage = "Gagal memuat antrian \(activeTpsSource.rawValue). Ketuk Coba Lagi."
            }
        }

        let finalSnap = reconcileSnapshot(merged)
        tpsSnapshot = finalSnap
        lastTpsFetchAt = Date()
        // Persist container -> location map for Rincian PIB cards (Matches Android TpsMonitoringDelegate)
        var locMap = containerLocations
        for r in finalSnap.grahaRows {
            let k = r.noContainer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let v = SiapV2BerandaFilter.cleanServerField(r.lokasi, default: "")
            if !k.isEmpty && !v.isEmpty { locMap[k] = "GRAHA · \(v)" }
        }
        for r in finalSnap.npctRows {
            let k = r.noContainer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let v = SiapV2BerandaFilter.cleanServerField(r.lokasi, default: "")
            if !k.isEmpty && !v.isEmpty { locMap[k] = "NPCT · \(v)" }
        }
        containerLocations = locMap
        if finalSnap.hasAnyData {
            TpsMonitorCache.shared.saveInBackground(finalSnap)
        }
    }

    func openWhatsApp(phone: String, message: String) {
        if !WaTemplatesStore.openWhatsApp(phone: phone, message: message) {
            showToast("Nomor WhatsApp tidak valid atau kosong")
        }
    }

    func openWhatsAppForPib(_ pib: PibDocument, role: WaTemplateRole) {
        let phone = (role == .pfpd) ? pib.noHpPfpd : pib.hpPj
        let rendered = WaTemplatesStore.shared.render(
            role: role,
            pib: pib.noPib,
            tglPib: pib.tglPib,
            importir: pib.importir,
            tps: pib.kodeTps,
            waktuIp: pib.ipCeisa,
            namaPj: pib.cleanedNamaPj,
            senderNameOverride: WaTemplatesStore.shared.senderName(fallback: session?.namaPemeriksa ?? "")
        )
        openWhatsApp(phone: phone, message: rendered)
    }

    func copyPhoneNumber(_ raw: String, roleLabel: String) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.filter(\.isNumber).count >= 6 else {
            showToast("Nomor telepon \(roleLabel) tidak tersedia")
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIPasteboard.general.string = clean
        showToast("Nomor \(roleLabel) disalin: \(clean)")
    }
}

// MARK: - Login View (Authentic SIAP NEO with Official Shield Logo)

struct LoginView: View {
    @EnvironmentObject var app: AppState
    let colors: SiapColors

    @State private var username = ""
    @State private var password = ""
    @State private var rememberUser = true
    @State private var showPassword = false
    @State private var isLoading = false
    @State private var errorMsg: String?

    private let domainChips = ["@customs.go.id", "@kemenkeu.go.id", "@gmail.com", "@yahoo.com"]
    private let forbiddenChars = CharacterSet(charactersIn: "*'\"!=()[]")

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [colors.headerBrandStart, colors.headerBrandEnd],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 18) {
                    Spacer(minLength: 24)

                    VStack(spacing: 9) {
                        Image("SiapLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .stroke(colors.headerOnBrandAccent.opacity(0.85), lineWidth: 1.5)
                            )
                            .shadow(color: Color.black.opacity(0.35), radius: 14, y: 6)

                        Text("SIAP NEO")
                            .font(.system(size: 27, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)

                        Text("Sistem Informasi Pemeriksa Fisik Barang")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(colors.headerOnBrandMuted)

                        Text("KPU Bea dan Cukai Tipe A Tanjung Priok")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(colors.headerOnBrandMuted.opacity(0.82))
                    }

                    VStack(spacing: 0) {
                        // Branded Gradient Form Header (Matches Android v2 LoginScreenKt)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Masuk ke Akun Pemeriksa")
                                .font(.system(size: 16.5, weight: .bold))
                                .foregroundStyle(colors.headerOnBrand)
                            Text("Gunakan alamat email dinas atau email terdaftar Anda")
                                .font(.system(size: 11.5))
                                .foregroundStyle(colors.headerOnBrandMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 14)
                        .background(
                            LinearGradient(
                                colors: [colors.headerBrandStart, colors.headerBrandEnd],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )

                        VStack(alignment: .leading, spacing: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Email")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(colors.inkMuted)
                                HStack(spacing: 8) {
                                    Image(systemName: "envelope.fill")
                                        .foregroundStyle(colors.secondary)
                                    TextField("nama@kemenkeu.go.id", text: $username)
                                        .keyboardType(.emailAddress)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .foregroundStyle(colors.ink)
                                    if !username.isEmpty {
                                        Button { username = "" } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundStyle(colors.inkMuted)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(12)
                                .background(colors.surfaceContainer)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(colors.border, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                // Quick Email Domain Chips (NEW in v2.0.0)
                                TpsFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                                    ForEach(domainChips, id: \.self) { dom in
                                        Button {
                                            let base = username.split(separator: "@").first.map(String.init) ?? username
                                            username = base.trimmingCharacters(in: .whitespaces) + dom
                                        } label: {
                                            Text(dom)
                                                .font(.system(size: 10.5, weight: .bold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(colors.accentContainer)
                                                .foregroundStyle(colors.onAccentContainer)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.top, 2)
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Password")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(colors.inkMuted)
                                HStack(spacing: 8) {
                                    Image(systemName: "lock.fill")
                                        .foregroundStyle(colors.secondary)
                                    if showPassword {
                                        TextField("Masukkan password", text: $password)
                                            .textInputAutocapitalization(.never)
                                            .autocorrectionDisabled()
                                            .foregroundStyle(colors.ink)
                                    } else {
                                        SecureField("Masukkan password", text: $password)
                                            .foregroundStyle(colors.ink)
                                    }
                                    Button { showPassword.toggle() } label: {
                                        Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                                            .foregroundStyle(colors.inkMuted)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(showPassword ? "Sembunyikan Password" : "Tampilkan Password")
                                }
                                .padding(12)
                                .background(colors.surfaceContainer)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(colors.border, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            Toggle(isOn: $rememberUser) {
                                Text("Ingat Email Pemeriksa")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(colors.ink)
                            }
                            .tint(colors.secondary)

                            if let errorMsg {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                    Text(errorMsg).font(.system(size: 12, weight: .medium))
                                }
                                .foregroundStyle(colors.statusSiapFg)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(colors.statusSiapBg)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            SiapFilledButton(
                                isLoading ? "Menghubungkan ke SIAP..." : "Masuk",
                                icon: isLoading ? nil : "arrow.right.circle.fill",
                                bg: colors.primary,
                                fg: colors.onPrimary,
                                isLoading: isLoading
                            ) {
                                Task { await performLogin() }
                            }
                            .disabled(isLoading)
                        }
                        .padding(18)
                        .background(colors.surface)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(colors.border.opacity(0.6), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.32), radius: 20, y: 8)
                    .padding(.horizontal, 16)

                    // Footer Connectivity & Version
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: 0x34D399)).frame(width: 7, height: 7)
                        Text("Internet tersambung  •  v\(app.currentAppVersion)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(colors.headerOnBrandMuted)
                    }
                    .padding(.bottom, 24)
                }
            }
        }
        .onAppear {
            if username.isEmpty && !app.rememberedUsername.isEmpty {
                username = app.rememberedUsername
            }
        }
    }

    private func performLogin() async {
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanUser.isEmpty || password.isEmpty {
            errorMsg = "Email / Password tidak boleh kosong"
            return
        }
        if cleanUser.rangeOfCharacter(from: forbiddenChars) != nil {
            errorMsg = "Email mengandung karakter yang tidak diizinkan"
            return
        }
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }
        do {
            let sess = try await SiapApiClient.shared.login(username: cleanUser, password: password)
            if rememberUser { app.rememberedUsername = cleanUser }
            app.saveSession(sess)
            async let p: Void = app.loadPibs()
            async let l: Void = app.loadLorong()
            _ = await (p, l)
            app.showToast("Berhasil Login • \(sess.displayName)")
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}

// MARK: - Tab 1: Beranda (Authentic Android HomeDashboardContent + PibGridCard)

struct HomeDashboardView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var uiPrefs = SiapV2UiPrefs.shared
    let colors: SiapColors

    @State private var batalTarget: PibDocument?

    private let gridColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // V2 Top Dark Command Bar (Matches Android HomeCardsAndListsKt)
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text("IP")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(colors.headerOnBrand)
                            Text("\(app.pibs.count) Dok")
                                .font(.system(size: 12.5, weight: .heavy))
                                .foregroundStyle(SiapColors.brandAmber)
                        }
                        if !app.lastUpdatedText.isEmpty {
                            Text(app.lastUpdatedText)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(colors.headerOnBrandMuted)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    // Redist Button
                    Button {
                        app.preselectedRedistPib = nil
                        app.showRedistSheet = true
                    } label: {
                        Text("Redist")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(colors.searchActionBg)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(colors.searchFieldBorder, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    // Hold Button (Amber Solid)
                    Button {
                        app.showHoldSheet = true
                    } label: {
                        Text("Hold")
                            .font(.system(size: 11.5, weight: .heavy))
                            .foregroundStyle(Color(hex: 0x1E1202))
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(SiapColors.brandAmber)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    // Layout Segmented Toggle: Grid 2-Col vs Daftar Ringkas
                    HStack(spacing: 2) {
                        Button {
                            uiPrefs.homeLayoutIsList = false
                        } label: {
                            Image(systemName: "square.grid.2x2.fill")
                                .font(.system(size: 12.5, weight: .bold))
                                .frame(width: 28, height: 28)
                                .background(!uiPrefs.homeLayoutIsList ? colors.headerOnBrand : Color.clear)
                                .foregroundStyle(!uiPrefs.homeLayoutIsList ? colors.commandBarBg : colors.headerOnBrandMuted)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            uiPrefs.homeLayoutIsList = true
                        } label: {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 12.5, weight: .bold))
                                .frame(width: 28, height: 28)
                                .background(uiPrefs.homeLayoutIsList ? colors.headerOnBrand : Color.clear)
                                .foregroundStyle(uiPrefs.homeLayoutIsList ? colors.commandBarBg : colors.headerOnBrandMuted)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(3)
                    .background(colors.searchActionBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    // Refresh Button
                    Button {
                        Task { await app.loadPibs() }
                    } label: {
                        Group {
                            if app.isLoadingPibs {
                                ProgressView().tint(colors.headerOnBrandAccent).scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 34, height: 34)
                        .background(colors.searchActionBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(app.isLoadingPibs)
                }
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .background(colors.commandBarBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(colors.isDark ? colors.commandBarBorder : Color.clear, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.top, 10)

                if app.isLoadingPibs && !app.pibs.isEmpty {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(colors.secondary)
                        .padding(.horizontal, 12)
                }

                // Loading / Empty / Grid or Daftar Ringkas
                if app.isLoadingPibs && app.pibs.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView().tint(colors.secondary).scaleEffect(1.1)
                        Text("Memuat daftar PIB dari server SIAP...")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(colors.inkMuted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else if app.pibs.isEmpty {
                    VStack(spacing: 10) {
                        Text("Belum ada dokumen PIB aktif. Tarik ke bawah untuk memuat ulang.")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(colors.inkMuted)
                            .multilineTextAlignment(.center)
                        if let err = app.lastPibError, !err.isEmpty {
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundStyle(colors.danger)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 28)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                } else if uiPrefs.homeLayoutIsList {
                    // V2 Daftar Ringkas (PibCompactListCard)
                    LazyVStack(spacing: 8) {
                        ForEach(app.pibs) { doc in
                            PibCompactListCardView(
                                doc: doc,
                                colors: colors,
                                onTap: { app.openPib(doc) },
                                onBatal: { batalTarget = doc },
                                onRedist: { app.openRedistFormForPib(doc) }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                } else {
                    // V2 Grid 2-Column (PibGridCard)
                    LazyVGrid(columns: gridColumns, spacing: 8) {
                        ForEach(app.pibs) { doc in
                            PibGridCardView(
                                doc: doc,
                                colors: colors,
                                isCompact: app.isCompact,
                                onTap: { app.openPib(doc) },
                                onWhatsAppPfpd: { app.openWhatsAppForPib(doc, role: .pfpd) },
                                onWhatsAppPj: { app.openWhatsAppForPib(doc, role: .pic) },
                                onBatal: { batalTarget = doc },
                                onRedist: { app.openRedistFormForPib(doc) }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            .padding(.bottom, 20)
        }
        .refreshable {
            await app.loadPibs()
        }
        .task {
            if app.pibs.isEmpty && app.session != nil {
                await app.loadPibs()
            }
        }
        .alert("Batalkan Pemeriksaan PIB?", isPresented: Binding(
            get: { batalTarget != nil },
            set: { if !$0 { batalTarget = nil } }
        )) {
            Button("Batal", role: .cancel) { batalTarget = nil }
            Button("Ya, Batalkan", role: .destructive) {
                if let target = batalTarget {
                    Task {
                        do {
                            try await SiapApiClient.shared.updateBatalPeriksa(kodeTiket: target.kodeTiket)
                            app.showToast("PIB \(target.noPib) dibatalkan")
                            await app.loadPibs()
                        } catch {
                            app.showToast("Gagal batal: \(error.localizedDescription)")
                        }
                        batalTarget = nil
                    }
                }
            }
        } message: {
            Text("Batalkan pemeriksaan untuk PIB No. \(batalTarget?.noPib ?? "")?")
        }
    }
}

/// Exact Port of Android v2.0.0 PibCompactListCard (Daftar Ringkas Mode with Inline PFPD | PJ WA & Long-Press Copy Strip)
struct PibCompactListCardView: View {
    @EnvironmentObject var app: AppState
    let doc: PibDocument
    let colors: SiapColors
    let onTap: () -> Void
    let onBatal: () -> Void
    let onRedist: () -> Void

    private var hasPfpdPhone: Bool { doc.noHpPfpd.filter(\.isNumber).count >= 6 }
    private var hasPjPhone: Bool { doc.hpPj.filter(\.isNumber).count >= 6 }

    var body: some View {
        let st = colors.statusBadgeStyle(for: doc.status)
        let contType = doc.cleanedContainerType.isEmpty ? (doc.isLclDefault ? "LCL" : "FCL") : doc.cleanedContainerType

        VStack(alignment: .leading, spacing: 0) {
            // Top Status Strip
            HStack(spacing: 6) {
                Text("\(doc.status.isEmpty ? "AKTIF" : doc.status.uppercased()) · \(contType)")
                    .font(.system(size: 10.5, weight: .heavy))
                    .foregroundStyle(st.fg)
                    .lineLimit(1)
                Spacer()
                let ip = SiapV2BerandaFilter.cleanServerField(doc.ipCeisa, default: "")
                if !ip.isEmpty {
                    Text("IP \(ip)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(st.fg.opacity(0.85))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(st.bg)

            VStack(alignment: .leading, spacing: 6) {
                // Row 1: PIB + Date | TPS
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(doc.noPib)
                        .font(.system(size: 15.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(colors.ink)
                    Text(doc.tglPibFormatted)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(colors.inkMuted)
                    Spacer()
                    Text(doc.tpsCardText)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(colors.secondary)
                        .lineLimit(1)
                }

                // Row 2: Importir (1 line)
                Text(doc.importir == "-" || doc.importir.isEmpty ? "IMPORTIR -" : doc.importir.uppercased())
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(colors.ink)
                    .lineLimit(1)

                // Row 3: Inline PFPD | PJ Split Contact Strip (Tap = WA, Long-Press = Copy)
                HStack(spacing: 0) {
                    HStack(spacing: 4) {
                        Text(doc.pfpdCardText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(colors.ink)
                            .lineLimit(1)
                        if hasPfpdPhone {
                            Text("· WA")
                                .font(.system(size: 10.5, weight: .heavy))
                                .foregroundStyle(colors.statusProsesFg)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if hasPfpdPhone { app.openWhatsAppForPib(doc, role: .pfpd) }
                    }
                    .onLongPressGesture {
                        app.copyPhoneNumber(doc.noHpPfpd, roleLabel: "PFPD")
                    }

                    Rectangle().fill(colors.outline.opacity(0.45)).frame(width: 1, height: 18)

                    HStack(spacing: 4) {
                        Text(doc.cleanedNamaPj)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(colors.ink)
                            .lineLimit(1)
                        if hasPjPhone {
                            Text("· WA")
                                .font(.system(size: 10.5, weight: .heavy))
                                .foregroundStyle(colors.statusProsesFg)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if hasPjPhone { app.openWhatsAppForPib(doc, role: .pic) }
                    }
                    .onLongPressGesture {
                        app.copyPhoneNumber(doc.hpPj, roleLabel: "PJ")
                    }
                }
                .background(colors.surfaceContainer.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(colors.outline.opacity(0.45), lineWidth: 0.9))

                // Row 4: Flags + Rincian pill
                HStack(spacing: 6) {
                    if app.isKendalaSubmitted(for: doc) {
                        V2StatusChip(text: "✓ Kendala", tone: .pending, colors: colors)
                    }
                    if app.isBarconSubmitted(for: doc) {
                        V2StatusChip(text: "Barcon", tone: .proses, colors: colors)
                    }
                    if doc.isReadOnlyActionsHidden {
                        V2StatusChip(text: "Terkunci", tone: .neutral, colors: colors)
                    }
                    Spacer()
                    Button(action: onTap) {
                        Text("Rincian")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(colors.secondary)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(colors.surface)
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(colors.secondary.opacity(0.7), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
        }
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(colors.border, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .contextMenu {
            if !doc.isReadOnlyActionsHidden {
                Button(role: .destructive) { onBatal() } label: {
                    Label("Batalkan Pemeriksaan PIB", systemImage: "nosign")
                }
                Button { onRedist() } label: {
                    Label("Redist Dokumen", systemImage: "arrow.left.arrow.right")
                }
            }
        }
    }
}

struct HomeMetricBox: View {
    let label: String
    let value: String
    let accent: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .foregroundStyle(accent)
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Authentic Android 2-Column PibGridCard (Exact Visual Match)

struct PibGridCardView: View {
    @EnvironmentObject var app: AppState
    let doc: PibDocument
    let colors: SiapColors
    let isCompact: Bool
    let onTap: () -> Void
    let onWhatsAppPfpd: () -> Void
    let onWhatsAppPj: () -> Void
    let onBatal: () -> Void
    var onRedist: (() -> Void)? = nil

    private var statusHeaderInfo: (label: String, bg: Color, fg: Color) {
        let s = doc.status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.contains("BAP") || s.contains("SELESAI") {
            return (
                s.contains("BAP") ? "SUDAH BAP" : "SELESAI",
                colors.isDark ? Color(hex: 0x0E2A3A) : Color(hex: 0xE0F2FE),
                colors.isDark ? Color(hex: 0x38BDF8) : Color(hex: 0x0369A1)
            )
        } else if s.contains("BELUM") || s == "IP" || s.contains("SIAP") {
            return (
                "BELUM PERIKSA",
                colors.isDark ? Color(hex: 0x361E1E) : Color(hex: 0xFEE2E2),
                colors.isDark ? Color(hex: 0xFCA5A5) : Color(hex: 0xB91C1C)
            )
        } else {
            return (
                "PROSES",
                colors.isDark ? Color(hex: 0x0F2B1D) : Color(hex: 0xDCFCE7),
                colors.isDark ? Color(hex: 0x4ADE80) : Color(hex: 0x15803D)
            )
        }
    }

    private var pfpdInitials: String {
        let cleaned = doc.namaPfpd
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: CharacterSet.whitespaces)
            .filter { !$0.isEmpty && $0 != "-" }
        if cleaned.isEmpty { return "-" }
        if cleaned.count == 1 { return String(cleaned[0].prefix(2)).uppercased() }
        let a = cleaned[0].prefix(1)
        let b = cleaned[1].prefix(1)
        return "\(a)\(b)".uppercased()
    }

    private var containerBadgeLabel: String {
        let j = doc.jenisKontainer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if j.isEmpty || j == "-" { return doc.isLclDefault ? "LCL" : "FCL" }
        return j.contains("LCL") ? "LCL" : "FCL"
    }

    var body: some View {
        let hdr = statusHeaderInfo

        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                // Top Status Header Bar (PROSES / BELUM PERIKSA / SUDAH BAP + FCL/LCL chip)
                HStack(spacing: 4) {
                    Text(hdr.label)
                        .font(.system(size: 10.5, weight: .heavy))
                        .foregroundStyle(hdr.fg)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(containerBadgeLabel)
                        .font(.system(size: 9.5, weight: .heavy))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(colors.isDark ? Color(hex: 0x112536) : colors.primaryContainer)
                        .foregroundStyle(colors.isDark ? SiapColors.brandSky : colors.onPrimaryContainer)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(SiapColors.brandSky.opacity(0.45), lineWidth: 0.9)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .padding(.horizontal, isCompact ? 8 : 10)
                .padding(.vertical, isCompact ? 5 : 7)
                .background(hdr.bg)

                VStack(alignment: .leading, spacing: isCompact ? 5 : 8) {
                    // Middle Row: Big PIB No + Date | TPS Box
                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .leading, spacing: isCompact ? 1 : 2) {
                            Text(doc.noPib)
                                .font(.system(size: isCompact ? 16.5 : 19, weight: .heavy, design: .rounded))
                                .foregroundStyle(colors.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)

                            Text(SiapCrypto.formatDisplayDate(doc.tglPib))
                                .font(.system(size: isCompact ? 10.5 : 11.5, weight: .medium))
                                .foregroundStyle(colors.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        if !doc.kodeTps.isEmpty && doc.kodeTps != "-" {
                            VStack(spacing: 1) {
                                Text("TPS")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(colors.textHint)
                                Text(doc.kodeTps)
                                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(colors.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(colors.isDark ? Color(hex: 0x172433) : colors.surfaceElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(colors.cardBorder, lineWidth: 0.8)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }

                    // Importir Name
                    Text(doc.importir == "-" || doc.importir.isEmpty ? "IMPORTIR -" : doc.importir.uppercased())
                        .font(.system(size: isCompact ? 11 : 12, weight: .semibold))
                        .foregroundStyle(colors.textPrimary)
                        .lineLimit(isCompact ? 1 : 2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: isCompact ? 16 : 30, alignment: .topLeading)

                    if doc.hasAtensi {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                            Text("ATENSI")
                                .font(.system(size: 9.5, weight: .heavy))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(colors.warningBoxBg)
                        .foregroundStyle(colors.warningBoxText)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }

                    // Bottom PFPD Row (Amber Initials Circle + PFPD Name)
                    if !doc.namaPfpd.isEmpty && doc.namaPfpd != "-" {
                        HStack(spacing: 6) {
                            Text(pfpdInitials)
                                .font(.system(size: isCompact ? 9 : 10, weight: .heavy))
                                .foregroundStyle(Color(hex: 0x0B131D))
                                .frame(width: isCompact ? 20 : 24, height: isCompact ? 20 : 24)
                                .background(SiapColors.brandAmber)
                                .clipShape(Circle())

                            Text(doc.namaPfpd.uppercased())
                                .font(.system(size: isCompact ? 10 : 11, weight: .medium))
                                .foregroundStyle(colors.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(.top, isCompact ? 1 : 2)
                    }
                }
                .padding(isCompact ? 8 : 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colors.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(colors.cardBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !doc.isReadOnlyActionsHidden {
                Button(role: .destructive) { onBatal() } label: {
                    Label("Batalkan Pemeriksaan PIB", systemImage: "nosign")
                }
                if let onRedist {
                    Button { onRedist() } label: {
                        Label("Redist Dokumen", systemImage: "arrow.left.arrow.right")
                    }
                }
            }
            if !doc.noHpPfpd.isEmpty && doc.noHpPfpd != "-" {
                Button { onWhatsAppPfpd() } label: {
                    Label("WhatsApp PFPD", systemImage: "message.fill")
                }
            }
            if !doc.hpPj.isEmpty && doc.hpPj != "-" {
                Button { onWhatsAppPj() } label: {
                    Label("WhatsApp PJ", systemImage: "message.fill")
                }
            }
        }
    }
}

// MARK: - Full-Screen Drill-Down: HeaderPibFclPanel + PibDocumentBottomActionBar

struct HeaderPibFclPanel: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var offlineStore = OfflinePhotoStore.shared
    let pib: PibDocument
    let colors: SiapColors

    @State private var isLampiranExpanded = false
    @State private var showDokumenDrawer = false
    @State private var showKontakDrawer = false
    @State private var containers: [ContainerItem] = []
    @State private var isLoadingContainers = false
    @State private var dokapLinks: [String: String] = [:]
    @State private var siap3Attachments: [PendokDocumentAttachment] = []
    @State private var bapUrl: String?
    @State private var isLoadingAttachments = false
    @State private var attachmentNote: String?
    @State private var manualContainer = ""
    @State private var showAddContainer = false
    @State private var showTtdSheet = false
    @State private var showSelesaiConfirm = false
    @State private var showBatalConfirm = false
    @State private var isSubmittingAction = false

    private var modeLabel: String { pib.isLclDefault ? "LCL" : "FCL" }

    private let containerGridCols = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    // Compact Atensi Banner if present
                    if pib.hasAtensi {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(colors.warningBoxText)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ATENSI PFPD")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(colors.warningBoxText)
                                Text(pib.atensi)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(colors.warningBoxText)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colors.warningBoxBg)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.warningBoxBorder.opacity(0.6), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                    }

                    // Top BAP Banner (Mutually Exclusive: Published BAP vs Ready to Create BAP)
                    if hasPublishedBap {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(colors.statusSelesaiFg)
                            Text("Dokumen BAP Telah Terbit")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(colors.statusSelesaiFg)
                            Spacer(minLength: 4)
                            Button {
                                if let u = resolveBapUrl() {
                                    openResolvedDoc(title: "BAP • \(pib.noPib)", url: u)
                                } else {
                                    Task { await app.openBapForPib(pib) }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "doc.text.fill").font(.system(size: 11.5, weight: .bold))
                                    Text("Buka BAP").font(.system(size: 12, weight: .bold))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(colors.primary)
                                .foregroundStyle(colors.onPrimary)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(colors.statusSelesaiBg)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.statusSelesaiFg.opacity(0.35), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.horizontal, 12)
                        .padding(.top, pib.hasAtensi ? 0 : 8)
                    } else if isReadyForBap {
                        HStack(spacing: 10) {
                            Image(systemName: "pencil.and.list.clipboard")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(colors.statusPendingFg)
                            Text("Pemeriksaan Selesai")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(colors.statusPendingFg)
                            Spacer(minLength: 4)
                            Button {
                                app.openBapBuilder(for: pib)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "doc.badge.plus").font(.system(size: 11.5, weight: .bold))
                                    Text("Buat BAP").font(.system(size: 12, weight: .bold))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(colors.secondary)
                                .foregroundStyle(colors.onSecondary)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(colors.statusPendingBg)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.statusPendingFg.opacity(0.35), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.horizontal, 12)
                        .padding(.top, pib.hasAtensi ? 0 : 8)
                    }

                    // Aju Barcon & Kendala/Temuan Quick Bar
                    HStack(spacing: 8) {
                        let barconDone = app.isBarconSubmitted(for: pib)
                        SiapFilledButton(
                            barconDone ? "Barcon ✓" : "Aju Barcon",
                            icon: barconDone ? "checkmark.circle.fill" : "shippingbox.fill",
                            bg: barconDone ? colors.successSolid : colors.primary,
                            fg: barconDone ? .white : colors.onPrimary
                        ) {
                            app.openBarconForm(for: pib)
                        }

                        SiapOutlinedButton(
                            "Kendala / Temuan",
                            icon: "exclamationmark.bubble.fill",
                            color: colors.secondary,
                            bg: colors.surface
                        ) {
                            app.openKendalaTemuanForm(for: pib)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, (!pib.hasAtensi && !hasPublishedBap && !isReadyForBap) ? 10 : 0)

                    // Container Grid Section (Roomier v2 2-Column Grid — Opens Dedicated Galeri Terpisah!)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Daftar Kontainer (\(containers.count))")
                                .font(.system(size: 15.5, weight: .bold))
                                .foregroundStyle(colors.ink)
                            Spacer()
                            Button {
                                Task { await loadDetails() }
                            } label: {
                                Group {
                                    if isLoadingContainers {
                                        ProgressView().tint(colors.secondary).scaleEffect(0.75)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(colors.secondary)
                                    }
                                }
                                .frame(width: 34, height: 34)
                                .background(colors.surfaceContainer)
                                .clipShape(Circle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                showAddContainer.toggle()
                            } label: {
                                Text("+ Kontainer")
                                    .font(.system(size: 12, weight: .bold))
                                    .padding(.horizontal, 11)
                                    .frame(height: 34)
                                    .background(pib.isReadOnlyActionsHidden ? colors.surfaceContainer : colors.secondary)
                                    .foregroundStyle(pib.isReadOnlyActionsHidden ? colors.inkMuted : colors.onSecondary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(pib.isReadOnlyActionsHidden)
                        }
                        .padding(.horizontal, 14)

                        if showAddContainer {
                            HStack(spacing: 8) {
                                TextField("Contoh: TCKU1234567 atau LCL", text: $manualContainer)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                    .font(.system(size: 13.5, design: .monospaced))
                                    .foregroundStyle(colors.ink)
                                    .padding(11)
                                    .background(colors.surface)
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.border, lineWidth: 1))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                Button {
                                    let tok = manualContainer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                                    guard !tok.isEmpty else { return }
                                    app.openGallery(
                                        pib: pib,
                                        nokon: tok,
                                        isLcl: tok == "LCL" || pib.isLclDefault,
                                        containerItem: nil,
                                        allContainers: containers
                                    )
                                    manualContainer = ""
                                    showAddContainer = false
                                } label: {
                                    Text("Buka")
                                        .font(.system(size: 13, weight: .bold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 11)
                                        .background(colors.primary)
                                        .foregroundStyle(colors.onPrimary)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 12)
                        }

                        if isLoadingContainers && containers.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView().tint(colors.secondary)
                                Text("Memuat daftar kontainer...")
                                    .font(.system(size: 13))
                                    .foregroundStyle(colors.inkMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                        } else if containers.isEmpty {
                            VStack(spacing: 10) {
                                let offCount = offlineStore.count(forKodeTiket: pib.kodeTiket, nokon: "LCL", isLcl: true)
                                Text("Dokumen \(modeLabel) — ketuk untuk membuka Galeri & Foto Pemeriksaan.")
                                    .font(.system(size: 13))
                                    .foregroundStyle(colors.inkMuted)
                                    .multilineTextAlignment(.center)
                                if offCount > 0 {
                                    V2StatusChip(text: "\(offCount) foto offline", tone: .pending, colors: colors, icon: "icloud.slash")
                                }
                                SiapFilledButton(
                                    "Buka Galeri Pemeriksaan (\(modeLabel))",
                                    icon: "photo.on.rectangle.angled",
                                    bg: colors.primary,
                                    fg: colors.onPrimary
                                ) {
                                    app.openGallery(
                                        pib: pib,
                                        nokon: pib.isLclDefault ? "LCL" : "KONTAINER",
                                        isLcl: pib.isLclDefault,
                                        containerItem: nil,
                                        allContainers: containers
                                    )
                                }
                                .frame(maxWidth: 280)
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity)
                            .background(colors.surface)
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .padding(.horizontal, 12)
                        } else {
                            // V2 2-Column ContainerGridCard Layout
                            LazyVGrid(columns: containerGridCols, spacing: 10) {
                                ForEach(containers) { c in
                                    let onCount = app.onlinePhotoCounts["\(pib.kodeTiket)_\(c.noContainer)"]
                                    let offCount = offlineStore.count(forKodeTiket: pib.kodeTiket, nokon: c.noContainer, isLcl: false)
                                    let pos = app.containerLocations[c.noContainer.uppercased()]
                                    v2ContainerGridCard(container: c, onlineCount: onCount, offlineCount: offCount, tpsPos: pos)
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                    }

                    // Lampiran Dokumen Section (Collapsible, compact by default since Dokumen drawer is in bottom dock)
                    VStack(spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isLampiranExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "paperclip")
                                    .foregroundStyle(colors.secondary)
                                Text("Lampiran Dokumen (\(allLampiranRows.count))")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(colors.ink)
                                Spacer()
                                if isLoadingAttachments {
                                    ProgressView().tint(colors.secondary).scaleEffect(0.75)
                                }
                                Image(systemName: isLampiranExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(colors.inkMuted)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(colors.surface)
                        }
                        .buttonStyle(.plain)

                        if isLampiranExpanded {
                            VStack(spacing: 7) {
                                if allLampiranRows.isEmpty {
                                    Text(isLoadingAttachments ? "Mengambil lampiran dari SIAP 3.0..." : "Belum ada lampiran ditemukan untuk PIB \(pib.noPib).")
                                        .font(.system(size: 12))
                                        .foregroundStyle(colors.inkMuted)
                                        .padding(.vertical, 8)
                                } else {
                                    ForEach(allLampiranRows) { row in
                                        Button {
                                            app.activeDokap = DokapTarget(title: row.title, url: row.url)
                                        } label: {
                                            HStack(spacing: 9) {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(CompactAttachmentTitleHelper.compactTitle(rawNama: row.title, rawJenis: row.subtitle))
                                                        .font(.system(size: 12.5, weight: .bold))
                                                        .foregroundStyle(colors.ink)
                                                        .lineLimit(1)
                                                    if !row.subtitle.isEmpty {
                                                        Text(row.subtitle)
                                                            .font(.system(size: 10.5))
                                                            .foregroundStyle(colors.inkMuted)
                                                            .lineLimit(1)
                                                    }
                                                }
                                                Spacer()
                                                Text("LIHAT")
                                                    .font(.system(size: 11, weight: .bold))
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 6)
                                                    .background(colors.accentContainer)
                                                    .foregroundStyle(colors.onAccentContainer)
                                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            }
                                            .padding(9)
                                            .background(colors.surfaceContainer)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(11)
                            .background(colors.surface)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 12)
                }
                .padding(.bottom, 16)
            }

            // V2 Animated Drawers Directly Above Bottom Action Bar
            if showDokumenDrawer {
                HStack(spacing: 6) {
                    drawerDocBtn("PIB", color: colors.isDark ? Color(hex: 0x60A5FA) : Color(hex: 0x1D4ED8)) {
                        showDokumenDrawer = false
                        openResolvedDoc(title: "Dokumen PIB \(pib.noPib)", url: resolvePibUrl())
                    }
                    drawerDocBtn("INV/PL", color: colors.isDark ? Color(hex: 0x34D399) : Color(hex: 0x0E5A36)) {
                        showDokumenDrawer = false
                        openResolvedDoc(title: "INV / PL • \(pib.noPib)", url: resolvePlUrl())
                    }
                    drawerDocBtn("B/L", color: colors.isDark ? Color(hex: 0xC084FC) : Color(hex: 0x7C3AED)) {
                        showDokumenDrawer = false
                        openResolvedDoc(title: "B/L • \(pib.noPib)", url: resolveBlUrl())
                    }
                    if hasPublishedBap {
                        drawerDocBtn("BAP", color: colors.isDark ? Color(hex: 0xFACC15) : Color(hex: 0xB87A00)) {
                            showDokumenDrawer = false
                            if let u = resolveBapUrl() {
                                openResolvedDoc(title: "BAP • \(pib.noPib)", url: u)
                            } else {
                                Task { await app.openBapForPib(pib) }
                            }
                        }
                    } else if isReadyForBap {
                        drawerDocBtn("Buat BAP", color: colors.secondary) {
                            showDokumenDrawer = false
                            app.openBapBuilder(for: pib)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(colors.surfaceContainer)
                .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if showKontakDrawer {
                HStack(spacing: 8) {
                    contactPillButton(role: "PFPD", name: pib.pfpdCardText, icon: "message.fill") {
                        showKontakDrawer = false
                        app.openWhatsAppForPib(pib, role: .pfpd)
                    } onLongPress: {
                        app.copyPhoneNumber(pib.noHpPfpd, roleLabel: "PFPD")
                    }

                    contactPillButton(role: "PJ", name: pib.cleanedNamaPj, icon: "person.wave.2.fill") {
                        showKontakDrawer = false
                        app.openWhatsAppForPib(pib, role: .pic)
                    } onLongPress: {
                        app.copyPhoneNumber(pib.hpPj, roleLabel: "PJ")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(colors.surfaceContainer)
                .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // V2 5-Button Dock Row (Rincian | Dokumen | Kontak | TTD | Selesai)
            HStack(spacing: 5) {
                compactDockBtn("Rincian", icon: "info.circle.fill", active: app.isHeaderRincianExpanded) {
                    showDokumenDrawer = false
                    showKontakDrawer = false
                    withAnimation(.easeInOut(duration: 0.16)) {
                        app.isHeaderRincianExpanded.toggle()
                    }
                }
                compactDockBtn("Dokumen", icon: showDokumenDrawer ? "chevron.up" : "folder.fill", active: showDokumenDrawer) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showKontakDrawer = false
                        showDokumenDrawer.toggle()
                    }
                }
                compactDockBtn("Kontak", icon: showKontakDrawer ? "chevron.up" : "person.2.fill", active: showKontakDrawer) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showDokumenDrawer = false
                        showKontakDrawer.toggle()
                    }
                }
                compactDockBtn("TTD", icon: "signature", active: false, disabled: pib.isReadOnlyActionsHidden) {
                    showDokumenDrawer = false
                    showKontakDrawer = false
                    showTtdSheet = true
                }
                Button {
                    showDokumenDrawer = false
                    showKontakDrawer = false
                    showSelesaiConfirm = true
                } label: {
                    VStack(spacing: 3) {
                        if isSubmittingAction {
                            ProgressView().tint(.white).scaleEffect(0.75)
                        } else {
                            Image(systemName: "checkmark.seal.fill").font(.system(size: 14, weight: .bold))
                        }
                        Text("Selesai").font(.system(size: 10.5, weight: .bold)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(pib.isReadOnlyActionsHidden ? colors.surfaceContainer : colors.dangerSolid)
                    .foregroundStyle(pib.isReadOnlyActionsHidden ? colors.inkMuted : .white)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(pib.isReadOnlyActionsHidden || isSubmittingAction)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 7)
            .background(colors.surface.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
        }
        .task(id: pib.kodeTiket) {
            await loadDetails()
        }
        .sheet(isPresented: $showTtdSheet) {
            TtdPjModalSheet(pib: pib, colors: colors)
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
        }
        .alert("Konfirmasi Selesai Pemeriksaan", isPresented: $showSelesaiConfirm) {
            Button("Batal", role: .cancel) {}
            Button("Ya, Selesai") {
                Task { await submitSelesai() }
            }
        } message: {
            Text("Apakah pemeriksaan fisik barang untuk PIB No. \(pib.noPib) sudah selesai?")
        }
        .alert("Batalkan Pemeriksaan?", isPresented: $showBatalConfirm) {
            Button("Tidak", role: .cancel) {}
            Button("Ya, Batalkan", role: .destructive) {
                Task { await submitBatal() }
            }
        } message: {
            Text("Batalkan pemeriksaan untuk PIB No. \(pib.noPib)?")
        }
    }

    private func v2ContainerGridCard(container: ContainerItem, onlineCount: Int?, offlineCount: Int, tpsPos: String?) -> some View {
        let instr = SiapV2BerandaFilter.cleanServerField(container.instruksiLorong, default: "Periksa")
        let hasLorong = instr.uppercased().contains("LORONG")

        return Button {
            app.openGallery(
                pib: pib,
                nokon: container.noContainer,
                isLcl: false,
                containerItem: container,
                allContainers: containers
            )
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Text(container.noContainer)
                            .font(.system(size: 13.5, weight: .heavy, design: .monospaced))
                            .foregroundStyle(colors.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 2)
                        if !container.ukuranContainer.isEmpty && container.ukuranContainer != "-" {
                            Text("UK \(container.ukuranContainer)")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(colors.surfaceContainer)
                                .foregroundStyle(colors.ink)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(colors.border, lineWidth: 0.8))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }

                    if offlineCount > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "icloud.slash").font(.system(size: 10.5, weight: .bold))
                            Text("\(offlineCount) foto offline").font(.system(size: 10.5, weight: .bold))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(colors.statusPendingBg)
                        .foregroundStyle(colors.statusPendingFg)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }

                    if let pos = tpsPos, !pos.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "mappin.and.ellipse").font(.system(size: 10)).foregroundStyle(colors.secondary)
                            Text(pos).font(.system(size: 10.5, weight: .medium)).foregroundStyle(colors.inkMuted).lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)

                // Footer strip: PhotoCamera count | Instruksi
                HStack(spacing: 0) {
                    HStack(spacing: 4) {
                        Image(systemName: "camera.fill").font(.system(size: 12)).foregroundStyle(colors.ink)
                        Text(onlineCount.map(String.init) ?? "…")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(colors.ink)
                    }
                    .padding(.horizontal, 9)

                    Rectangle().fill(colors.border).frame(width: 1, height: 22)

                    Text(instr)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(hasLorong ? colors.statusProsesFg : colors.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 5)
                }
                .frame(minHeight: 36)
                .background(colors.surfaceContainer.opacity(0.48))
                .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
            }
            .background(colors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func drawerDocBtn(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(colors.surface)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(color.opacity(0.45), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func contactPillButton(role: String, name: String, icon: String, onTap: @escaping () -> Void, onLongPress: @escaping () -> Void) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(colors.whatsappSolid)
            VStack(alignment: .leading, spacing: 1) {
                Text(role)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(colors.ink)
                Text(name)
                    .font(.system(size: 10.5))
                    .foregroundStyle(colors.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(colors.border, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onLongPressGesture(perform: onLongPress)
    }

    private func compactDockBtn(_ title: String, icon: String, active: Bool, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 14, weight: .bold))
                Text(title).font(.system(size: 10.5, weight: .bold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(active ? colors.accentContainer : colors.surfaceContainer)
            .foregroundStyle(disabled ? colors.inkMuted.opacity(0.55) : (active ? colors.onAccentContainer : colors.ink))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private struct LampiranRowItem: Identifiable {
        var id: String { "\(title)_\(url.absoluteString)" }
        let title: String
        let subtitle: String
        let url: URL
    }

    private var allLampiranRows: [LampiranRowItem] {
        var rows: [LampiranRowItem] = []
        var seen = Set<String>()

        for (k, v) in dokapLinks.sorted(by: { $0.key < $1.key }) {
            let absStr = SiapApiClient.shared.absolutizeSiap3(v)
            if let u = URL(string: absStr), seen.insert(u.absoluteString).inserted {
                rows.append(LampiranRowItem(title: k, subtitle: "SIAP FB Dokap", url: u))
            }
        }
        for att in siap3Attachments {
            if let u = URL(string: att.fileUrl), seen.insert(u.absoluteString).inserted {
                let sub = att.tglUpload.isEmpty ? att.jenisDokumen : "\(att.jenisDokumen) • \(att.tglUpload)"
                rows.append(LampiranRowItem(title: att.namaDokumen, subtitle: sub, url: u))
            }
        }
        if let bap = bapUrl, let u = URL(string: bap), seen.insert(u.absoluteString).inserted {
            rows.append(LampiranRowItem(title: "BAP Pemeriksaan (Cetak BAP)", subtitle: "SIAP 3.0", url: u))
        }
        return rows
    }

    private func loadDetails() async {
        isLoadingContainers = true
        async let cTask: [ContainerItem] = (try? await SiapApiClient.shared.fetchContainers(kodeTiket: pib.kodeTiket)) ?? []
        async let dTask: [String: String] = (try? await SiapApiClient.shared.fetchDokumen(kodeTiket: pib.kodeTiket)) ?? [:]
        containers = await cTask
        dokapLinks = await dTask
        app.selectedPibContainerCount = containers.count
        isLoadingContainers = false

        // Preload online photo counts per container for v2 ContainerGridCard badges
        let tiket = pib.kodeTiket
        for c in containers {
            Task {
                if let imgs = try? await SiapApiClient.shared.fetchImages(kodeTiket: tiket, nokon: c.noContainer) {
                    app.onlinePhotoCounts["\(tiket)_\(c.noContainer)"] = imgs.count
                }
            }
        }

        await loadAttachments()
    }

    private func loadAttachments() async {
        guard let sess = app.session else { return }
        isLoadingAttachments = true
        attachmentNote = nil
        defer { isLoadingAttachments = false }
        do {
            async let attTask = SiapApiClient.shared.fetchAttachmentsForPib(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                noPib: pib.noPib,
                importirHint: pib.importir
            )
            async let bapTask = SiapApiClient.shared.fetchBapUrlForPib(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                noPib: pib.noPib
            )
            siap3Attachments = try await attTask
            bapUrl = try? await bapTask
        } catch {
            attachmentNote = error.localizedDescription
        }
    }

    private func resolvePibUrl() -> URL? {
        if let u = findInDokap(keys: ["pib"]) { return u }
        if let att = siap3Attachments.first(where: { $0.namaDokumen.uppercased().contains("PIB") || $0.jenisDokumen.uppercased().contains("PIB") }),
           let u = URL(string: att.fileUrl) { return u }
        for (k, v) in dokapLinks {
            let ku = k.uppercased()
            if !ku.contains("B/L") && !ku.contains("BILL") && !ku.contains("LADING"),
               let u = URL(string: SiapApiClient.shared.absolutizeSiap3(v)) { return u }
        }
        return nil
    }

    private func resolvePlUrl() -> URL? {
        if let u = findInDokap(keys: ["packing", "pl", "inv", "invoice"]) { return u }
        if let att = siap3Attachments.first(where: {
            let t = ($0.namaDokumen + " " + $0.jenisDokumen).uppercased()
            return t.contains("PACKING") || t.contains("INVOICE") || t.contains("INV") || t.contains("PL")
        }), let u = URL(string: att.fileUrl) { return u }
        return nil
    }

    private func resolveBlUrl() -> URL? {
        if let u = findInDokap(keys: ["b/l", "bill", "lading", "awb", "bl"]) { return u }
        if let att = siap3Attachments.first(where: {
            let t = ($0.namaDokumen + " " + $0.jenisDokumen).uppercased()
            let tokens = t.components(separatedBy: CharacterSet.alphanumerics.inverted)
            return t.contains("B/L") || t.contains("BILL") || t.contains("LADING") || t.contains("AWB") || t.contains("AIRWAY") || tokens.contains("BL")
        }), let u = URL(string: att.fileUrl) { return u }
        return nil
    }

    private var matchedAssignedIp: AssignedIpItem? {
        app.assignedIps.first { SiapBapStatusHelper.matchesAssignedItem(pib: pib, assigned: $0) }
    }

    private var effectiveStatus: String {
        if let m = matchedAssignedIp, !m.status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return m.status
        }
        return pib.status
    }

    private var hasPublishedBap: Bool {
        resolveBapUrl() != nil || pib.isSudahBap || app.hasPublishedBap(for: pib)
    }

    private var isReadyForBap: Bool {
        !hasPublishedBap && (
            pib.canCreateBap
            || (matchedAssignedIp?.canCreateBap == true)
            || SiapBapStatusHelper.isBapBuildableStatus(effectiveStatus)
        )
    }

    private func resolveBapUrl() -> URL? {
        if let u = findInDokap(keys: ["bap", "cetak_bap"]) { return u }
        if let bap = bapUrl, let u = URL(string: bap) { return u }
        if let link = matchedAssignedIp?.linkCetakBap, !link.isEmpty, let u = URL(string: link) { return u }
        return nil
    }

    private func findInDokap(keys: [String]) -> URL? {
        for (k, v) in dokapLinks {
            let kl = k.lowercased()
            if keys.contains(where: { kl.contains($0) }) {
                let absStr = SiapApiClient.shared.absolutizeSiap3(v)
                if let u = URL(string: absStr) { return u }
            }
        }
        return nil
    }

    private func openResolvedDoc(title: String, url: URL?) {
        if let url {
            app.activeDokap = DokapTarget(title: title, url: url)
        } else if isLoadingAttachments {
            app.showToast("Sedang mengambil lampiran dari SIAP 3.0...")
        } else {
            app.showToast("\(title) belum tersedia — cek daftar Lampiran Dokumen di atas")
        }
    }

    private func submitSelesai() async {
        isSubmittingAction = true
        defer { isSubmittingAction = false }
        do {
            try await SiapApiClient.shared.updateSelesaiPeriksa(kodeTiket: pib.kodeTiket)
            app.showToast("PIB \(pib.noPib) ditandai Selesai Periksa")
            async let pibsRefresh: Void = app.loadPibs()
            async let ipRefresh: Void = app.loadAssignedIps(reset: true)
            _ = await (pibsRefresh, ipRefresh)
            app.selectedPib = nil
        } catch {
            app.showToast("Gagal selesai: \(error.localizedDescription)")
        }
    }

    private func submitBatal() async {
        isSubmittingAction = true
        defer { isSubmittingAction = false }
        do {
            try await SiapApiClient.shared.updateBatalPeriksa(kodeTiket: pib.kodeTiket)
            app.showToast("PIB \(pib.noPib) dibatalkan")
            await app.loadPibs()
            app.selectedPib = nil
        } catch {
            app.showToast("Gagal batal: \(error.localizedDescription)")
        }
    }
}

struct SiapMetaRow: View {
    let label: String
    let value: String
    let colors: SiapColors

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(colors.textHint)
                .frame(width: 112, alignment: .leading)
            Text(value.isEmpty ? "-" : value)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(colors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
    }
}

struct ContainerCardRow: View {
    let container: ContainerItem
    let colors: SiapColors
    let onOpenUpload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "shippingbox.fill")
                    .foregroundStyle(colors.primaryAction)
                Text(container.noContainer)
                    .font(.system(size: 15.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(colors.textPrimary)
                if !container.ukuranContainer.isEmpty && container.ukuranContainer != "-" {
                    Text("UK \(container.ukuranContainer)")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(colors.primaryContainer)
                        .foregroundStyle(colors.onPrimaryContainer)
                        .clipShape(Capsule())
                }
                Spacer()
            }

            if !container.instruksiLorong.isEmpty && container.instruksiLorong != "-" {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 11))
                        .foregroundStyle(colors.secondary)
                    Text("Lorong: \(container.instruksiLorong)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(colors.textSecondary)
                }
            }

            if !container.pelaksanaanLorong.isEmpty && container.pelaksanaanLorong != "-" {
                Text("Pelaksanaan: \(container.pelaksanaanLorong)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(colors.textSecondary)
            }

            if !container.teknikPeriksa.isEmpty && container.teknikPeriksa != "-" {
                Text("Teknik: \(container.teknikPeriksa)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(colors.textHint)
            }

            SiapFilledButton(
                "Foto & Upload Pemeriksaan",
                icon: "camera.fill",
                bg: colors.primaryAction,
                fg: colors.onPrimaryAction,
                action: onOpenUpload
            )
        }
        .padding(13)
        .background(colors.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(colors.cardBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct DokapPillButton: View {
    let title: String
    let icon: String
    let available: Bool
    let colors: SiapColors
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
                Text(title).font(.system(size: 11.5, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(available ? colors.primaryContainer : colors.surfaceElevated)
            .foregroundStyle(available ? colors.onPrimaryContainer : colors.textHint)
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(available ? colors.primaryAction.opacity(0.45) : colors.cardBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Full-Screen Drill-Down: UploadFotoPanel (CEISA / SIAP Foto Kontainer UI)

private struct PendingPhotoUpload: Identifiable {
    let id = UUID()
    let step: StepOption
    let image: UIImage
}

private enum UploadPanelSheet: Identifiable {
    case gallery
    case confirm(PendingPhotoUpload)
    case barang
    case fullscreen(OnlineImageItem)

    var id: String {
        switch self {
        case .gallery: return "gallery"
        case .confirm(let d): return "confirm_\(d.id.uuidString)"
        case .barang: return "barang"
        case .fullscreen(let item): return "full_\(item.id)"
        }
    }
}

private enum BarangPanelSheet: Identifiable {
    case gallery
    case confirm(PendingPhotoUpload)
    case fullscreen(OnlineImageItem)

    var id: String {
        switch self {
        case .gallery: return "barang_gallery"
        case .confirm(let d): return "barang_confirm_\(d.id.uuidString)"
        case .fullscreen(let item): return "barang_full_\(item.id)"
        }
    }
}

struct UploadFotoPanel: View {
    @EnvironmentObject var app: AppState
    let pib: PibDocument
    let initialNokon: String
    let allContainers: [ContainerItem]
    let colors: SiapColors

    @StateObject private var locMgr = LocationManager()
    @State private var selectedNokon = ""
    @State private var activeAddStep: StepOption = StepOption.containerPhotoSteps[0]
    @State private var showSourceDialog = false
    @State private var showCameraCover = false
    @State private var activeSheet: UploadPanelSheet?
    @State private var capturedDraftTemp: PendingPhotoUpload?
    @State private var watermarkEnabled = true
    @State private var onlineImages: [OnlineImageItem] = []
    @State private var isLoadingImages = false
    @State private var deleteTarget: OnlineImageItem?

    // Kontainer section state (Perintah Lorong, Ya/Tidak, Waktu Mulai)
    @State private var lorongDilaksanakanYa = true
    @State private var alasanTidakLorong = "-"
    @State private var teknikPeriksa = "-"
    @State private var alasanOptions: [String] = []
    @State private var teknikOptions: [String] = []
    @State private var waktuMulaiText = ""

    private var activeContainer: ContainerItem? {
        allContainers.first(where: { $0.noContainer.caseInsensitiveCompare(selectedNokon) == .orderedSame })
    }

    private var perintahLorongDisplay: String {
        let raw = activeContainer?.instruksiLorong.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (raw.isEmpty || raw == "not found") ? "-" : raw
    }

    private var barangImagesCount: Int {
        onlineImages.filter { item in
            StepOption.barangPhotoSteps.contains(where: { $0.matches(item.ketPraPemeriksaan) })
        }.count
    }

    private var unmatchedContainerImages: [OnlineImageItem] {
        let idCardStep = StepOption(code: "1", label: "ID Card PJ")
        return onlineImages.filter { item in
            !StepOption.containerPhotoSteps.contains(where: { $0.matches(item.ketPraPemeriksaan) })
            && !StepOption.barangPhotoSteps.contains(where: { $0.matches(item.ketPraPemeriksaan) })
            && !idCardStep.matches(item.ketPraPemeriksaan)
        }
    }

    private var sectionHeaderColor: Color {
        colors.isDark ? SiapColors.brandSky : Color(hex: 0x163A63)
    }

    private var navyActionColor: Color {
        colors.isDark ? Color(hex: 0x1E4B8A) : Color(hex: 0x0A2D63)
    }

    private var greenFinishColor: Color {
        Color(hex: 0x4BD367)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Multi-container switcher pills (only shown when > 1 container)
                if allContainers.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(allContainers) { c in
                                let active = selectedNokon == c.noContainer
                                Button {
                                    selectedNokon = c.noContainer
                                    syncContainerFormState()
                                    if let ctx = app.activeUploadContext {
                                        app.activeUploadContext = UploadFotoContext(pib: ctx.pib, nokon: c.noContainer, containers: ctx.containers)
                                    }
                                    Task { await loadContainerData() }
                                } label: {
                                    Text(c.noContainer)
                                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(active ? navyActionColor : colors.surface)
                                        .foregroundStyle(active ? Color.white : colors.textSecondary)
                                        .overlay(
                                            Capsule().stroke(active ? Color.clear : colors.cardBorder, lineWidth: 1)
                                        )
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                    .padding(.top, 10)
                }

                // SECTION 1: Foto Kontainer
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Foto Kontainer")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(sectionHeaderColor)
                        Spacer()
                        if isLoadingImages {
                            ProgressView()
                                .scaleEffect(0.75)
                                .tint(sectionHeaderColor)
                        } else {
                            Button {
                                Task { await loadImages() }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.clockwise")
                                    Text("Muat Ulang")
                                }
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(sectionHeaderColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)

                    // Bounded scrollable card matching the CEISA/SIAP Foto Kontainer layout
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(StepOption.containerPhotoSteps) { step in
                                let stepPhotos = onlineImages.filter { step.matches($0.ketPraPemeriksaan) }
                                FotoCategoryStripRow(
                                    title: step.sectionTitle,
                                    photos: stepPhotos,
                                    colors: colors,
                                    onTapAdd: {
                                        activeAddStep = step
                                        showSourceDialog = true
                                    },
                                    onTapPhoto: { item in
                                        activeSheet = .fullscreen(item)
                                    },
                                    onDeletePhoto: { item in
                                        deleteTarget = item
                                    }
                                )
                            }

                            if !unmatchedContainerImages.isEmpty {
                                FotoCategoryStripRow(
                                    title: "Foto Lainnya",
                                    photos: unmatchedContainerImages,
                                    colors: colors,
                                    onTapAdd: {
                                        activeAddStep = StepOption.containerPhotoSteps[0]
                                        showSourceDialog = true
                                    },
                                    onTapPhoto: { item in
                                        activeSheet = .fullscreen(item)
                                    },
                                    onDeletePhoto: { item in
                                        deleteTarget = item
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                    }
                    .frame(height: 335)
                    .background(colors.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(colors.isDark ? colors.cardBorder : Color.black.opacity(0.05), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: Color.black.opacity(colors.isDark ? 0.28 : 0.08), radius: 8, x: 0, y: 3)
                    .padding(.horizontal, 14)
                }
                .padding(.top, allContainers.count > 1 ? 0 : 10)

                // SECTION 2: Tambah Barang >
                Button {
                    activeSheet = .barang
                } label: {
                    HStack(spacing: 10) {
                        Text("Tambah Barang")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(colors.isDark ? colors.textPrimary : Color(hex: 0x0F2638))
                        Spacer()
                        if barangImagesCount > 0 {
                            Text("\(barangImagesCount) foto")
                                .font(.system(size: 11.5, weight: .bold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(colors.primaryContainer)
                                .foregroundStyle(colors.onPrimaryContainer)
                                .clipShape(Capsule())
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(colors.isDark ? colors.textSecondary : Color(hex: 0x0F2638))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
                    .background(colors.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(colors.isDark ? colors.cardBorder : Color.black.opacity(0.05), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: Color.black.opacity(colors.isDark ? 0.25 : 0.08), radius: 8, x: 0, y: 3)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)

                // SECTION 3: Kontainer (Perintah Lorong, Ya/Tidak, Waktu Mulai, Update & Selesai)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Kontainer")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(sectionHeaderColor)
                        .padding(.horizontal, 16)

                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Perintah Lorong")
                                .font(.system(size: 13.5))
                                .foregroundStyle(colors.textHint)
                            Spacer()
                            Text(perintahLorongDisplay)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(colors.textPrimary)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("Perintah lorong dilaksanakan")
                                .font(.system(size: 13.5))
                                .foregroundStyle(colors.textHint)

                            SiapRadioRow(label: "Ya", selected: lorongDilaksanakanYa, colors: colors) {
                                lorongDilaksanakanYa = true
                            }

                            SiapRadioRow(label: "Tidak", selected: !lorongDilaksanakanYa, colors: colors) {
                                lorongDilaksanakanYa = false
                            }
                        }

                        if !lorongDilaksanakanYa {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Alasan Tidak Lorong")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(colors.textHint)
                                if !alasanOptions.isEmpty {
                                    Menu {
                                        ForEach(alasanOptions, id: \.self) { opt in
                                            Button(opt) { alasanTidakLorong = opt }
                                        }
                                    } label: {
                                        HStack {
                                            Text(alasanTidakLorong == "-" || alasanTidakLorong.isEmpty ? "Pilih alasan tidak lorong..." : alasanTidakLorong)
                                                .font(.system(size: 13))
                                                .foregroundStyle(colors.textPrimary)
                                                .lineLimit(1)
                                            Spacer()
                                            Image(systemName: "chevron.down")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(colors.textHint)
                                        }
                                        .padding(10)
                                        .background(colors.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                } else {
                                    TextField("Alasan tidak dilaksanakan lorong", text: $alasanTidakLorong)
                                        .font(.system(size: 13))
                                        .padding(10)
                                        .background(colors.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }

                                if !teknikOptions.isEmpty {
                                    Text("Teknik Periksa")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(colors.textHint)
                                    Menu {
                                        ForEach(teknikOptions, id: \.self) { opt in
                                            Button(opt) { teknikPeriksa = opt }
                                        }
                                    } label: {
                                        HStack {
                                            Text(teknikPeriksa == "-" || teknikPeriksa.isEmpty ? "Pilih teknik periksa..." : teknikPeriksa)
                                                .font(.system(size: 13))
                                                .foregroundStyle(colors.textPrimary)
                                                .lineLimit(1)
                                            Spacer()
                                            Image(systemName: "chevron.down")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(colors.textHint)
                                        }
                                        .padding(10)
                                        .background(colors.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                }
                            }
                            .padding(.top, 2)
                        }

                        HStack {
                            Text("Waktu Mulai")
                                .font(.system(size: 13.5))
                                .foregroundStyle(colors.textHint)
                            Spacer()
                            Text(waktuMulaiText)
                                .font(.system(size: 13.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(colors.textSecondary)
                        }
                    }
                    .padding(16)
                    .background(colors.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(colors.isDark ? colors.cardBorder : Color.black.opacity(0.05), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: Color.black.opacity(colors.isDark ? 0.28 : 0.08), radius: 8, x: 0, y: 3)
                    .padding(.horizontal, 14)
                }
            }
            .padding(.bottom, 26)
        }
        .onAppear {
            if selectedNokon.isEmpty { selectedNokon = initialNokon }
            if waktuMulaiText.isEmpty {
                let ip = pib.ipCeisa.trimmingCharacters(in: .whitespacesAndNewlines)
                waktuMulaiText = (!ip.isEmpty && ip != "-") ? ip : SiapCrypto.wibFormatter("yyyy-MM-dd HH:mm:ss").string(from: Date())
            }
            syncContainerFormState()
            locMgr.request()
        }
        .onDisappear {
            locMgr.stop()
        }
        .task {
            if selectedNokon.isEmpty { selectedNokon = initialNokon }
            await loadContainerData()
        }
        .confirmationDialog("Tambah Foto \(activeAddStep.sectionTitle)", isPresented: $showSourceDialog, titleVisibility: .visible) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Ambil Foto (Kamera)") {
                    openCameraAfterDialog()
                }
            }
            Button("Pilih dari Galeri") {
                openGalleryAfterDialog()
            }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Kontainer \(selectedNokon) • \(activeAddStep.label)")
        }
        .fullScreenCover(isPresented: $showCameraCover, onDismiss: {
            flushCapturedDraft()
        }) {
            ZStack {
                Color.black.ignoresSafeArea()
                ImagePicker(sourceType: .camera) { img in
                    capturedDraftTemp = PendingPhotoUpload(step: activeAddStep, image: img)
                }
                .ignoresSafeArea()
            }
        }
        .sheet(item: $activeSheet, onDismiss: {
            flushCapturedDraft()
        }) { sheet in
            switch sheet {
            case .gallery:
                ImagePicker(sourceType: .photoLibrary) { img in
                    capturedDraftTemp = PendingPhotoUpload(step: activeAddStep, image: img)
                }
            case .confirm(let draft):
                UploadPhotoConfirmSheet(
                    pib: pib,
                    nokon: selectedNokon,
                    ukuran: activeContainer?.ukuranContainer ?? "",
                    step: draft.step,
                    image: draft.image,
                    existingCount: onlineImages.count,
                    locMgr: locMgr,
                    watermarkEnabled: $watermarkEnabled,
                    pelLorong: lorongDilaksanakanYa ? "1" : "0",
                    alasanLorong: lorongDilaksanakanYa ? "-" : alasanTidakLorong,
                    teknikPeriksa: teknikPeriksa,
                    colors: colors,
                    onOcrContainerDetected: { found in
                        selectedNokon = found
                    },
                    onUploaded: {
                        Task { await loadImages() }
                    }
                )
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .barang:
                FotoBarangSheet(
                    pib: pib,
                    nokon: selectedNokon,
                    ukuran: activeContainer?.ukuranContainer ?? "",
                    onlineImages: onlineImages,
                    locMgr: locMgr,
                    watermarkEnabled: $watermarkEnabled,
                    pelLorong: lorongDilaksanakanYa ? "1" : "0",
                    alasanLorong: lorongDilaksanakanYa ? "-" : alasanTidakLorong,
                    teknikPeriksa: teknikPeriksa,
                    colors: colors,
                    onReloadImages: {
                        await loadImages()
                    },
                    onDeleteImage: { item in
                        deleteTarget = item
                    }
                )
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .fullscreen(let item):
                FotoFullscreenSheet(
                    item: item,
                    onClose: { activeSheet = nil },
                    onRequestDelete: {
                        let target = item
                        activeSheet = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            deleteTarget = target
                        }
                    }
                )
            }
        }
        .alert("Hapus Foto?", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("Batal", role: .cancel) { deleteTarget = nil }
            Button("Hapus", role: .destructive) {
                if let target = deleteTarget {
                    Task {
                        do {
                            try await SiapApiClient.shared.deleteImage(imageId: target.id)
                            app.showToast("Foto berhasil dihapus")
                            await loadImages()
                        } catch {
                            app.showToast("Gagal hapus foto: \(error.localizedDescription)")
                        }
                        deleteTarget = nil
                    }
                }
            }
        } message: {
            Text("Hapus foto ini dari pemeriksaan kontainer \(selectedNokon)?")
        }
    }

    private func openCameraAfterDialog() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            let granted = await CameraPermissionHelper.ensureCameraAccess()
            if granted {
                showCameraCover = true
            } else {
                app.showToast("Izin kamera belum aktif — buka Pengaturan > SIAP NEO > Kamera")
            }
        }
    }

    private func openGalleryAfterDialog() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            activeSheet = .gallery
        }
    }

    private func flushCapturedDraft() {
        guard let draft = capturedDraftTemp else { return }
        capturedDraftTemp = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            activeSheet = .confirm(draft)
        }
    }

    private func syncContainerFormState() {
        if let c = activeContainer {
            let p = c.pelaksanaanLorong.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if p == "1" || p == "ya" || p == "true" {
                lorongDilaksanakanYa = true
            } else if p == "0" || p == "tidak" || p == "false" {
                lorongDilaksanakanYa = (c.alasanLorong.isEmpty || c.alasanLorong == "-") ? true : false
            }
            if !c.alasanLorong.isEmpty && c.alasanLorong != "-" {
                alasanTidakLorong = c.alasanLorong
            }
            if !c.teknikPeriksa.isEmpty && c.teknikPeriksa != "-" {
                teknikPeriksa = c.teknikPeriksa
            }
        }
    }

    private func loadContainerData() async {
        async let imgTask: Void = loadImages()
        async let cekTask = SiapApiClient.shared.cekPelaksanaanLorong(kodeTiket: pib.kodeTiket, nokon: selectedNokon)
        async let alasanTask = SiapApiClient.shared.fetchAlasanTidakLorong()
        async let teknikTask = SiapApiClient.shared.fetchTeknikPeriksa()

        _ = await imgTask
        let cek = await cekTask
        let alasan = await alasanTask
        let teknik = await teknikTask

        if cek == "1" {
            lorongDilaksanakanYa = true
        }
        if !alasan.isEmpty { alasanOptions = alasan }
        if !teknik.isEmpty { teknikOptions = teknik }
    }

    private func loadImages() async {
        isLoadingImages = true
        defer { isLoadingImages = false }
        onlineImages = (try? await SiapApiClient.shared.fetchImages(kodeTiket: pib.kodeTiket, nokon: selectedNokon)) ?? []
    }
}

// MARK: - Reusable Category Strip Row (Dashed "+" Box + Horizontal Uploaded Thumbnails)

private struct FotoCategoryStripRow: View {
    let title: String
    let photos: [OnlineImageItem]
    let colors: SiapColors
    let onTapAdd: () -> Void
    let onTapPhoto: (OnlineImageItem) -> Void
    let onDeletePhoto: (OnlineImageItem) -> Void

    private var tileSize: CGFloat { 96 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(colors.isDark ? colors.textPrimary : Color(hex: 0x0F2638))
                if !photos.isEmpty {
                    Text("(\(photos.count))")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(colors.textHint)
                }
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    // Add Photo "+" Tile with Dashed Inner Frame (Matches Screenshot)
                    Button(action: onTapAdd) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(colors.isDark ? colors.surfaceElevated : Color(hex: 0xF0F1F4))
                                .frame(width: tileSize, height: tileSize)
                                .shadow(color: Color.black.opacity(colors.isDark ? 0.22 : 0.10), radius: 5, x: 0, y: 2)

                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(
                                    colors.isDark ? colors.textHint.opacity(0.85) : Color(hex: 0x3D4F6F),
                                    style: StrokeStyle(lineWidth: 1.4, dash: [4, 3])
                                )
                                .frame(width: tileSize - 18, height: tileSize - 18)

                            Image(systemName: "plus")
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(colors.isDark ? SiapColors.brandAmber : Color.white)
                                .shadow(color: Color.black.opacity(colors.isDark ? 0 : 0.08), radius: 1, y: 1)
                        }
                        .padding(.vertical, 3)
                        .padding(.leading, 2)
                    }
                    .buttonStyle(.plain)

                    // Uploaded Photos in Matching White/Surface Rounded Frames
                    ForEach(photos) { item in
                        ZStack(alignment: .topTrailing) {
                            Button {
                                onTapPhoto(item)
                            } label: {
                                Group {
                                    if let url = item.resolvedURL {
                                        AsyncImage(url: url) { phase in
                                            switch phase {
                                            case .success(let img):
                                                img.resizable().scaledToFill()
                                            case .failure:
                                                ZStack {
                                                    colors.surfaceElevated
                                                    Image(systemName: "photo")
                                                        .foregroundStyle(colors.textHint)
                                                }
                                            default:
                                                ZStack {
                                                    colors.surfaceElevated
                                                    ProgressView().scaleEffect(0.75)
                                                }
                                            }
                                        }
                                    } else {
                                        colors.surfaceElevated
                                    }
                                }
                                .frame(width: tileSize - 8, height: tileSize - 8)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .padding(4)
                                .background(colors.isDark ? colors.surfaceElevated : Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .shadow(color: Color.black.opacity(colors.isDark ? 0.25 : 0.12), radius: 5, x: 0, y: 2)
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)

                            Button {
                                onDeletePhoto(item)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(colors.danger)
                                    .background(Circle().fill(colors.surface).padding(1))
                            }
                            .buttonStyle(.plain)
                            .offset(x: 3, y: -1)
                        }
                    }
                }
                .padding(.trailing, 6)
            }
        }
    }
}

// MARK: - Authentic Radio Button Row (Yellow-Gold Selected Ring)

private struct SiapRadioRow: View {
    let label: String
    let selected: Bool
    let colors: SiapColors
    let action: () -> Void

    private let activeGold = Color(hex: 0xEAB308)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(selected ? activeGold : colors.outline, lineWidth: 2)
                        .frame(width: 21, height: 21)
                    if selected {
                        Circle()
                            .fill(activeGold.opacity(0.22))
                            .frame(width: 17, height: 17)
                        Circle()
                            .fill(activeGold)
                            .frame(width: 9, height: 9)
                    }
                }
                Text(label)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .foregroundStyle(colors.textSecondary)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Foto Barang & Detail Barang Sheet ("Tambah Barang >" — Format CEISA 4.0)

private struct FotoBarangSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let pib: PibDocument
    let nokon: String
    let ukuran: String
    let onlineImages: [OnlineImageItem]
    @ObservedObject var locMgr: LocationManager
    @Binding var watermarkEnabled: Bool
    let pelLorong: String
    let alasanLorong: String
    let teknikPeriksa: String
    let colors: SiapColors
    let onReloadImages: () async -> Void
    let onDeleteImage: (OnlineImageItem) -> Void

    @State private var activeStep: StepOption = StepOption.barangPhotoSteps[0]
    @State private var showSourceDialog = false
    @State private var showCameraCover = false
    @State private var activeSheet: BarangPanelSheet?
    @State private var capturedDraftTemp: PendingPhotoUpload?

    // CEISA 4.0 #detail__Barang form fields
    @State private var seriBarang = "1"
    @State private var uraianBarang = ""
    @State private var jumlahJenisKemasan = ""
    @State private var satuanBarang = "PCE"
    @State private var negaraAsal = ""
    @State private var negaraOptions: [String] = []
    @State private var kondisiBaru = true
    @State private var merk = ""
    @State private var model = ""
    @State private var tipe = ""

    private let quickUnits = ["PCE", "SET", "UNT", "KGM", "CTN", "PK"]

    private var sectionHeaderColor: Color {
        colors.isDark ? SiapColors.brandSky : Color(hex: 0x163A63)
    }

    private var navyActionColor: Color {
        colors.isDark ? Color(hex: 0x1E4B8A) : Color(hex: 0x0A2D63)
    }

    private var composedSpesifikasi: String {
        var parts: [String] = []
        let m = merk.trimmingCharacters(in: .whitespacesAndNewlines)
        let md = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let tp = tipe.trimmingCharacters(in: .whitespacesAndNewlines)
        if !m.isEmpty { parts.append("Merek: \(m)") }
        if !md.isEmpty { parts.append("Model: \(md)") }
        if !tp.isEmpty { parts.append("Tipe: \(tp)") }
        parts.append("Kondisi: \(kondisiBaru ? "BARU" : "BUKAN BARU")")
        return parts.joined(separator: " | ")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // SECTION 1: Foto Barang (CEISA 4.0 dashed '+' card layout)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Foto Barang")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(sectionHeaderColor)
                            .padding(.horizontal, 16)

                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(StepOption.barangPhotoSteps) { step in
                                let stepPhotos = onlineImages.filter { step.matches($0.ketPraPemeriksaan) }
                                FotoCategoryStripRow(
                                    title: step.sectionTitle,
                                    photos: stepPhotos,
                                    colors: colors,
                                    onTapAdd: {
                                        activeStep = step
                                        showSourceDialog = true
                                    },
                                    onTapPhoto: { item in
                                        activeSheet = .fullscreen(item)
                                    },
                                    onDeletePhoto: { item in
                                        onDeleteImage(item)
                                    }
                                )
                            }
                        }
                        .padding(14)
                        .background(colors.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(colors.isDark ? colors.cardBorder : Color.black.opacity(0.05), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: Color.black.opacity(colors.isDark ? 0.25 : 0.08), radius: 8, x: 0, y: 3)
                        .padding(.horizontal, 14)
                    }
                    .padding(.top, 10)

                    // SECTION 2: Detail Barang (Format CEISA 4.0)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Detail Barang (Format CEISA 4.0)")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(sectionHeaderColor)
                            .padding(.horizontal, 16)

                        VStack(alignment: .leading, spacing: 12) {
                            // Seri Barang
                            HStack(spacing: 10) {
                                Text("Seri Barang")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(colors.textHint)
                                Spacer()
                                HStack(spacing: 6) {
                                    Button {
                                        let cur = Int(seriBarang) ?? 1
                                        seriBarang = "\(max(1, cur - 1))"
                                    } label: {
                                        Image(systemName: "minus")
                                            .font(.system(size: 12, weight: .bold))
                                            .frame(width: 30, height: 30)
                                            .background(colors.surfaceElevated)
                                            .foregroundStyle(colors.textPrimary)
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                    .buttonStyle(.plain)

                                    TextField("1", text: $seriBarang)
                                        .keyboardType(.numberPad)
                                        .multilineTextAlignment(.center)
                                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                                        .foregroundStyle(colors.textPrimary)
                                        .frame(width: 52, height: 30)
                                        .background(colors.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                                    Button {
                                        let cur = Int(seriBarang) ?? 0
                                        seriBarang = "\(cur + 1)"
                                    } label: {
                                        Image(systemName: "plus")
                                            .font(.system(size: 12, weight: .bold))
                                            .frame(width: 30, height: 30)
                                            .background(colors.surfaceElevated)
                                            .foregroundStyle(colors.textPrimary)
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            // Uraian Barang (multiline seperti textarea CEISA 4.0)
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Uraian Barang")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(colors.textHint)
                                ZStack(alignment: .topLeading) {
                                    if uraianBarang.isEmpty {
                                        Text("Contoh: Barang berbentuk ..., berbahan menyerupai ..., berwarna ...")
                                            .font(.system(size: 13))
                                            .foregroundStyle(colors.textHint.opacity(0.7))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 10)
                                    }
                                    TextEditor(text: $uraianBarang)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(colors.textPrimary)
                                        .frame(minHeight: 74)
                                        .scrollContentBackground(.hidden)
                                        .padding(6)
                                }
                                .background(colors.surfaceElevated)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(colors.cardBorder, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }

                            // Jumlah & Jenis Kemasan
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Jumlah & Jenis Kemasan")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(colors.textHint)
                                TextField("Contoh: 10 CT - Carton / 5 PK - Package", text: $jumlahJenisKemasan)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(colors.textPrimary)
                                    .padding(10)
                                    .background(colors.surfaceElevated)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .stroke(colors.cardBorder, lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }

                            // Satuan Barang
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Satuan Barang")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(colors.textHint)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(quickUnits, id: \.self) { u in
                                            let active = satuanBarang.uppercased() == u
                                            Button { satuanBarang = u } label: {
                                                Text(u)
                                                    .font(.system(size: 11.5, weight: .bold))
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 5)
                                                    .background(active ? navyActionColor : colors.surfaceElevated)
                                                    .foregroundStyle(active ? .white : colors.textSecondary)
                                                    .clipShape(Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                TextField("Kode satuan (PCE / SET / KGM / UNT)", text: $satuanBarang)
                                    .textInputAutocapitalization(.characters)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(colors.textPrimary)
                                    .padding(10)
                                    .background(colors.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }

                            Divider().overlay(colors.divider)

                            // Unsur Barang: Asal Negara & Kondisi Barang (CEISA 4.0)
                            Text("Unsur Barang")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(colors.textPrimary)

                            VStack(alignment: .leading, spacing: 5) {
                                Text("Asal Negara")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(colors.textHint)
                                if !negaraOptions.isEmpty {
                                    Menu {
                                        Button("Sesuai Dokumen (Kosong)") { negaraAsal = "" }
                                        ForEach(negaraOptions.prefix(80), id: \.self) { neg in
                                            Button(neg) { negaraAsal = neg }
                                        }
                                    } label: {
                                        HStack {
                                            Text(negaraAsal.isEmpty ? "Sesuai Dokumen / Pilih Negara Asal..." : negaraAsal)
                                                .font(.system(size: 13.5))
                                                .foregroundStyle(negaraAsal.isEmpty ? colors.textHint : colors.textPrimary)
                                                .lineLimit(1)
                                            Spacer()
                                            Image(systemName: "chevron.down")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(colors.textHint)
                                        }
                                        .padding(10)
                                        .background(colors.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    }
                                } else {
                                    TextField("Contoh: CHINA (kosongkan bila tidak tertera Made in)", text: $negaraAsal)
                                        .textInputAutocapitalization(.characters)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(colors.textPrimary)
                                        .padding(10)
                                        .background(colors.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                Text("Kondisi Barang")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(colors.textHint)
                                HStack(spacing: 16) {
                                    SiapRadioRow(label: "1 - BARU", selected: kondisiBaru, colors: colors) {
                                        kondisiBaru = true
                                    }
                                    SiapRadioRow(label: "2 - BUKAN BARU", selected: !kondisiBaru, colors: colors) {
                                        kondisiBaru = false
                                    }
                                }
                            }

                            Divider().overlay(colors.divider)

                            // Tabel Spesifikasi (Merek / Model / Tipe — Format CEISA 4.0)
                            Text("Spesifikasi (Merek / Model / Tipe)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(colors.textPrimary)

                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Merek").font(.system(size: 11.5)).foregroundStyle(colors.textHint)
                                    TextField("-", text: $merk)
                                        .font(.system(size: 13))
                                        .padding(9)
                                        .background(colors.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Model").font(.system(size: 11.5)).foregroundStyle(colors.textHint)
                                    TextField("-", text: $model)
                                        .font(.system(size: 13))
                                        .padding(9)
                                        .background(colors.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Tipe").font(.system(size: 11.5)).foregroundStyle(colors.textHint)
                                    TextField("-", text: $tipe)
                                        .font(.system(size: 13))
                                        .padding(9)
                                        .background(colors.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }

                            // Watermark toggle
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Watermark GPS + WIB")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(colors.textPrimary)
                                    Text("GPS: \(locMgr.coordinateText)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(colors.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: $watermarkEnabled)
                                    .labelsHidden()
                                    .tint(navyActionColor)
                            }
                            .padding(.top, 2)

                            // Quick Capture Buttons (directly attaches all CEISA 4.0 fields!)
                            Button {
                                activeStep = StepOption.barangPhotoSteps[0]
                                openCameraDirect()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "camera.fill")
                                    Text("AMBIL FOTO BARANG (KAMERA)")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .tracking(0.3)
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13.5)
                                .background(navyActionColor)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Button {
                                activeStep = StepOption.barangPhotoSteps[0]
                                activeSheet = .gallery
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "photo.on.rectangle.angled")
                                    Text("PILIH FOTO BARANG DARI GALERI")
                                        .font(.system(size: 13, weight: .bold))
                                }
                                .foregroundStyle(navyActionColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(colors.surfaceElevated)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(navyActionColor.opacity(0.4), lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(14)
                        .background(colors.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(colors.isDark ? colors.cardBorder : Color.black.opacity(0.05), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: Color.black.opacity(colors.isDark ? 0.25 : 0.08), radius: 8, x: 0, y: 3)
                        .padding(.horizontal, 14)
                    }
                }
                .padding(.bottom, 24)
            }
            .background(colors.backdrop.ignoresSafeArea())
            .navigationTitle("Tambah Barang : \(nokon)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Tutup") { dismiss() }
                        .font(.system(size: 14, weight: .bold))
                }
            }
        }
        .task {
            let list = await SiapApiClient.shared.fetchNegaraAsal()
            if !list.isEmpty { negaraOptions = list }
        }
        .confirmationDialog("Tambah \(activeStep.label)", isPresented: $showSourceDialog, titleVisibility: .visible) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Ambil Foto (Kamera)") { openCameraAfterDialog() }
            }
            Button("Pilih dari Galeri") { openGalleryAfterDialog() }
            Button("Batal", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showCameraCover, onDismiss: {
            flushCapturedDraft()
        }) {
            ZStack {
                Color.black.ignoresSafeArea()
                ImagePicker(sourceType: .camera) { img in
                    capturedDraftTemp = PendingPhotoUpload(step: activeStep, image: img)
                }
                .ignoresSafeArea()
            }
        }
        .sheet(item: $activeSheet, onDismiss: {
            flushCapturedDraft()
        }) { sheet in
            switch sheet {
            case .gallery:
                ImagePicker(sourceType: .photoLibrary) { img in
                    capturedDraftTemp = PendingPhotoUpload(step: activeStep, image: img)
                }
            case .confirm(let draft):
                UploadPhotoConfirmSheet(
                    pib: pib,
                    nokon: nokon,
                    ukuran: ukuran,
                    step: draft.step,
                    image: draft.image,
                    existingCount: onlineImages.count,
                    locMgr: locMgr,
                    watermarkEnabled: $watermarkEnabled,
                    pelLorong: pelLorong,
                    alasanLorong: alasanLorong,
                    teknikPeriksa: teknikPeriksa,
                    initialSeriBarang: seriBarang,
                    initialUraianBarang: uraianBarang,
                    initialJumlahKemasan: jumlahJenisKemasan,
                    initialSatuanBarang: satuanBarang,
                    initialNegaraAsal: negaraAsal,
                    initialSpesifikasi: composedSpesifikasi,
                    colors: colors,
                    onOcrContainerDetected: { _ in },
                    onUploaded: {
                        Task { await onReloadImages() }
                    }
                )
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .fullscreen(let item):
                FotoFullscreenSheet(
                    item: item,
                    onClose: { activeSheet = nil },
                    onRequestDelete: {
                        let target = item
                        activeSheet = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            onDeleteImage(target)
                        }
                    }
                )
            }
        }
    }

    private func openCameraDirect() {
        Task { @MainActor in
            let granted = await CameraPermissionHelper.ensureCameraAccess()
            if granted {
                showCameraCover = true
            } else {
                app.showToast("Izin kamera belum aktif — buka Pengaturan > SIAP NEO > Kamera")
            }
        }
    }

    private func openCameraAfterDialog() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            let granted = await CameraPermissionHelper.ensureCameraAccess()
            if granted {
                showCameraCover = true
            } else {
                app.showToast("Izin kamera belum aktif — buka Pengaturan > SIAP NEO > Kamera")
            }
        }
    }

    private func openGalleryAfterDialog() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            activeSheet = .gallery
        }
    }

    private func flushCapturedDraft() {
        guard let draft = capturedDraftTemp else { return }
        capturedDraftTemp = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            activeSheet = .confirm(draft)
        }
    }
}

// MARK: - Upload Photo Preview & Confirmation Sheet

private struct UploadPhotoConfirmSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let pib: PibDocument
    let nokon: String
    let ukuran: String
    let step: StepOption
    let image: UIImage
    let existingCount: Int
    @ObservedObject var locMgr: LocationManager
    @Binding var watermarkEnabled: Bool
    let pelLorong: String
    let alasanLorong: String
    let teknikPeriksa: String
    var initialSeriBarang: String = ""
    var initialUraianBarang: String = ""
    var initialJumlahKemasan: String = ""
    var initialSatuanBarang: String = ""
    var initialNegaraAsal: String = ""
    var initialSpesifikasi: String = ""
    let colors: SiapColors
    let onOcrContainerDetected: (String) -> Void
    let onUploaded: () -> Void

    @State private var seriBarang = ""
    @State private var deskripsi = ""
    @State private var jumlahKemasan = ""
    @State private var satuanBarang = ""
    @State private var negaraAsal = ""
    @State private var spesifikasi = ""
    @State private var isUploading = false
    @State private var isOcrRunning = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "camera.viewfinder")
                            .foregroundStyle(colors.primaryAction)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.sectionTitle)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(colors.textPrimary)
                            Text("Kontainer \(nokon) • \(step.label)")
                                .font(.system(size: 12))
                                .foregroundStyle(colors.textHint)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 270)
                        .background(Color.black.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Watermark GPS + WIB")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(colors.textPrimary)
                                Text("GPS: \(locMgr.coordinateText)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(colors.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $watermarkEnabled)
                                .labelsHidden()
                                .tint(colors.primaryAction)
                        }

                        if step.isBarangStep {
                            HStack(spacing: 8) {
                                TextField("Seri barang", text: $seriBarang)
                                    .keyboardType(.numberPad)
                                    .font(.system(size: 13.5))
                                    .padding(10)
                                    .background(colors.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                TextField("Satuan (PCE/SET)", text: $satuanBarang)
                                    .textInputAutocapitalization(.characters)
                                    .font(.system(size: 13.5))
                                    .padding(10)
                                    .background(colors.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }

                            TextField("Jumlah & jenis kemasan (opsional)", text: $jumlahKemasan)
                                .font(.system(size: 13.5))
                                .padding(10)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                            TextField("Asal negara (opsional)", text: $negaraAsal)
                                .textInputAutocapitalization(.characters)
                                .font(.system(size: 13.5))
                                .padding(10)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                            TextField("Spesifikasi (Merek / Model / Tipe / Kondisi)", text: $spesifikasi)
                                .font(.system(size: 13))
                                .padding(10)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }

                        TextField(step.isBarangStep ? "Uraian barang (format CEISA 4.0)" : "Keterangan foto (opsional)", text: $deskripsi)
                            .font(.system(size: 13.5))
                            .foregroundStyle(colors.textPrimary)
                            .padding(11)
                            .background(colors.surfaceElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(colors.cardBorder, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        if !step.isBarangStep {
                            SiapOutlinedButton(
                                isOcrRunning ? "Memindai OCR..." : "OCR Nomor Kontainer",
                                icon: "viewfinder",
                                color: colors.secondary,
                                bg: colors.surfaceElevated
                            ) {
                                Task { await runOcr() }
                            }
                            .disabled(isOcrRunning)
                        }

                        SiapFilledButton(
                            isUploading ? "Mengunggah ke FTP & SIAP..." : "Unggah Foto Sekarang",
                            icon: "icloud.and.arrow.up.fill",
                            bg: Color(hex: 0x4BD367),
                            fg: .white,
                            isLoading: isUploading
                        ) {
                            Task { await performUpload() }
                        }
                        .disabled(isUploading)
                    }
                    .padding(14)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(14)
            }
            .background(colors.backdrop.ignoresSafeArea())
            .navigationTitle("Unggah Foto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Batal") { dismiss() }
                }
            }
            .onAppear {
                if seriBarang.isEmpty { seriBarang = initialSeriBarang }
                if deskripsi.isEmpty { deskripsi = initialUraianBarang }
                if jumlahKemasan.isEmpty { jumlahKemasan = initialJumlahKemasan }
                if satuanBarang.isEmpty { satuanBarang = initialSatuanBarang }
                if negaraAsal.isEmpty { negaraAsal = initialNegaraAsal }
                if spesifikasi.isEmpty { spesifikasi = initialSpesifikasi }
            }
        }
    }

    private func runOcr() async {
        isOcrRunning = true
        defer { isOcrRunning = false }
        if let found = await ContainerOcrScanner.scanContainerNumber(from: image) {
            onOcrContainerDetected(found)
            app.showToast("OCR Kontainer terdeteksi: \(found)")
        } else {
            app.showToast("Nomor kontainer tidak terdeteksi di foto")
        }
    }

    private func performUpload() async {
        isUploading = true
        defer { isUploading = false }
        let monthFolder = SiapCrypto.currentMonthYear()
        let waktu = SiapCrypto.currentExifTimestamp()
        let isLcl = pib.isLclDefault || nokon.uppercased() == "LCL"
        let fileName = SiapCrypto.buildInspectionFileName(
            kodeTiket: pib.kodeTiket,
            isLcl: isLcl,
            nokon: nokon,
            waktuFoto: waktu,
            stepLabel: step.label,
            stepCode: step.code,
            urutanBarang: "\(existingCount + 1)",
            ext: "jpg"
        )
        guard let jpegData = ImageWatermarkProcessor.process(
            image: image,
            watermark: watermarkEnabled,
            noPib: pib.noPib,
            nokon: nokon,
            stepLabel: step.label,
            lokasi: locMgr.coordinateText
        ) else {
            app.showToast("Gagal memproses gambar")
            return
        }
        do {
            _ = try await SiapFtpClient.shared.upload(remoteDir: monthFolder, remoteFilename: fileName, data: jpegData)
            _ = try await SiapApiClient.shared.insertImage(
                isLcl: isLcl,
                kodeTiket: pib.kodeTiket,
                nokon: nokon,
                urlImage: "\(monthFolder)/\(fileName)",
                stepLabel: step.label,
                seriBarang: seriBarang,
                ketSeriBarang: deskripsi,
                lokasi: locMgr.coordinateText,
                ukuran: ukuran,
                waktuFoto: waktu,
                uraianBarang: deskripsi,
                jumlahJenisKemasan: jumlahKemasan,
                pelLorong: pelLorong,
                alasanLorong: alasanLorong,
                teknikPeriksa: teknikPeriksa,
                satuanBarang: satuanBarang,
                negaraAsal: negaraAsal,
                spesifikasi: spesifikasi
            )
            app.showToast("Foto \(step.sectionTitle) berhasil diunggah!")
            onUploaded()
            dismiss()
        } catch {
            app.showToast("Upload gagal: \(error.localizedDescription)")
        }
    }
}

// MARK: - Fullscreen Image Preview Sheet

private struct FotoFullscreenSheet: View {
    let item: OnlineImageItem
    let onClose: () -> Void
    let onRequestDelete: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let url = item.resolvedURL {
                AsyncImage(url: url) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
            }
            VStack {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.ketPraPemeriksaan.isEmpty ? "Foto #\(item.id)" : item.ketPraPemeriksaan)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                        if !item.ketSeriBarang.isEmpty && item.ketSeriBarang != "-" {
                            Text(item.ketSeriBarang)
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    Spacer()
                    Button(action: onRequestDelete) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 14, weight: .bold))
                            .padding(10)
                            .background(Color.red.opacity(0.85))
                            .foregroundStyle(.white)
                            .clipShape(Circle())
                    }
                    Button(action: onClose) {
                        Text("Tutup")
                            .font(.system(size: 14, weight: .bold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.22))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                }
                .padding(16)
                .background(Color.black.opacity(0.45))
                Spacer()
            }
        }
    }
}

// MARK: - Dedicated TTD PJ Modal Sheet (High-Contrast Dark/Light!)

struct TtdPjModalSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let pib: PibDocument
    let colors: SiapColors

    @StateObject private var sigStore = SignatureStrokeStore()
    @State private var namaPj = ""
    @State private var isUploading = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tanda Tangan PJ (PPJK / Importir)")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Text("PIB \(pib.noPib) • \(pib.importir)")
                        .font(.system(size: 12))
                        .foregroundStyle(SiapColors.hintOnNavy)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("Tutup")
                        .font(.system(size: 13, weight: .bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.16))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(colors.headerGradient)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Nama Pengurus (PJ)")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(colors.textSecondary)
                        TextField("Masukkan nama pengurus / PJ", text: $namaPj)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(colors.textPrimary)
                            .padding(12)
                            .background(colors.surfaceElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .stroke(colors.cardBorder, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Goreskan Tanda Tangan di Area Putih")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(colors.textSecondary)

                        SignaturePadView(store: sigStore)
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(colors.primaryAction.opacity(0.6), lineWidth: 1.5)
                            )
                    }

                    HStack(spacing: 10) {
                        SiapOutlinedButton("Hapus", icon: "eraser.fill", color: colors.danger, bg: colors.danger.opacity(0.1)) {
                            sigStore.clear()
                        }
                        .frame(width: 115)

                        SiapFilledButton(
                            isUploading ? "Mengunggah..." : "Upload TTD PJ",
                            icon: "checkmark.circle.fill",
                            bg: colors.primaryAction,
                            fg: colors.onPrimaryAction,
                            isLoading: isUploading
                        ) {
                            Task { await uploadTtd() }
                        }
                        .disabled(isUploading || namaPj.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(16)
            }
            .background(colors.backdrop)
        }
        .onAppear {
            if namaPj.isEmpty && pib.namaPj != "-" {
                namaPj = pib.namaPj
            }
        }
    }

    private func uploadTtd() async {
        let cleanName = namaPj.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            app.showToast("Nama Pengurus wajib diisi")
            return
        }
        guard !sigStore.strokes.isEmpty else {
            app.showToast("Silakan tanda tangan terlebih dahulu")
            return
        }
        isUploading = true
        defer { isUploading = false }
        let monthFolder = SiapCrypto.currentMonthYear()
        let fileName = "ttd_\(SiapCrypto.sanitizeToken(pib.kodeTiket))_\(Int(Date().timeIntervalSince1970)).png"
        guard let pngData = sigStore.renderImage().pngData() else { return }
        do {
            _ = try await SiapFtpClient.shared.upload(remoteDir: monthFolder, remoteFilename: fileName, data: pngData)
            try await SiapApiClient.shared.insertTtdPj(kodeTiket: pib.kodeTiket, namaPj: cleanName, relUrl: "\(monthFolder)/\(fileName)")
            app.showToast("TTD PJ berhasil diunggah!")
            dismiss()
        } catch {
            app.showToast("Gagal upload TTD PJ: \(error.localizedDescription)")
        }
    }
}

// MARK: - Native Authenticated Dokap / Lampiran PDF Viewer (Matches Android DocumentViewerKt)

struct DokapViewerPanel: View {
    private enum DokapSheet: String, Identifiable {
        case share
        case print
        var id: String { rawValue }
    }

    @EnvironmentObject var app: AppState
    let target: DokapTarget
    let colors: SiapColors

    @StateObject private var pdfController = SiapPdfController()
    @State private var isLoading = true
    @State private var errorMsg: String?
    @State private var downloaded: SiapApiClient.DownloadedDocument?
    @State private var rotation = 0
    @State private var activeSheet: DokapSheet?
    @State private var showSearchBar = false
    @State private var searchInput = ""
    @State private var showJumpPageDialog = false
    @State private var jumpPageInput = ""
    @State private var showZoomDialog = false
    @State private var zoomInput = ""

    private let zoomPresets = [100, 125, 150, 200, 300, 400]

    var body: some View {
        VStack(spacing: 0) {
            // Top Secondary Action Strip (Reload, Print, Share)
            HStack(spacing: 7) {
                Button {
                    Task { await loadDocument() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12.5, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(colors.surfaceContainer)
                        .foregroundStyle(colors.ink)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Muat Ulang")

                Spacer()

                if downloaded != nil {
                    Button {
                        activeSheet = .print
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "printer.fill")
                            Text("Cetak")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(colors.successSolid)
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        activeSheet = .share
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up")
                            Text("Bagikan")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(colors.primary)
                        .foregroundStyle(colors.onPrimary)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(colors.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(colors.border).frame(height: 1) }

            // Document Content + Floating v2 Search Card & Capsule Toolbar
            ZStack(alignment: .bottom) {
                colors.canvas.ignoresSafeArea()

                if isLoading {
                    VStack(spacing: 12) {
                        ProgressView().tint(colors.secondary).scaleEffect(1.2)
                        Text("Mengunduh \(target.title)...")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(colors.ink)
                        Text("Menggunakan sesi terautentikasi SIAP 3.0")
                            .font(.system(size: 12))
                            .foregroundStyle(colors.inkMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMsg {
                    VStack(spacing: 14) {
                        Image(systemName: "doc.badge.exclamationmark")
                            .font(.system(size: 40))
                            .foregroundStyle(colors.danger)
                        Text("Gagal Memuat Dokumen")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(colors.ink)
                        Text(errorMsg)
                            .font(.system(size: 13))
                            .foregroundStyle(colors.inkMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        HStack(spacing: 10) {
                            SiapFilledButton("Coba Lagi", icon: "arrow.clockwise", bg: colors.primary, fg: colors.onPrimary) {
                                Task { await loadDocument() }
                            }
                            .frame(width: 140)
                            SiapOutlinedButton("Buka Safari", icon: "safari", color: colors.secondary) {
                                UIApplication.shared.open(target.url)
                            }
                            .frame(width: 140)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let doc = downloaded {
                    if doc.isImage, let img = UIImage(contentsOfFile: doc.localURL.path) {
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .rotationEffect(.degrees(Double(rotation)))
                                .padding()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        SiapPdfKitView(url: doc.localURL, rotationDegrees: rotation, controller: pdfController)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    // V2 Docked Fast Search Card + Floating Bottom Capsule Toolbar
                    VStack(spacing: 8) {
                        if showSearchBar && !(downloaded?.isImage ?? true) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(colors.secondary)
                                    TextField("Cari no kontainer, barang, teks...", text: $searchInput)
                                        .font(.system(size: 13))
                                        .foregroundStyle(colors.ink)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .onChange(of: searchInput) { val in
                                            pdfController.scheduleSearch(val)
                                        }
                                        .onSubmit {
                                            pdfController.nextMatch()
                                        }

                                    if !searchInput.isEmpty {
                                        Button {
                                            searchInput = ""
                                            pdfController.clearSearch()
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundStyle(colors.inkMuted)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    Button {
                                        pdfController.prevMatch()
                                    } label: {
                                        Image(systemName: "chevron.up")
                                            .font(.system(size: 13, weight: .bold))
                                            .frame(width: 30, height: 30)
                                            .background(colors.surfaceContainer)
                                            .foregroundStyle(colors.ink)
                                            .clipShape(RoundedRectangle(cornerRadius: 7))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(pdfController.matchCount == 0)

                                    Button {
                                        pdfController.nextMatch()
                                    } label: {
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 13, weight: .bold))
                                            .frame(width: 30, height: 30)
                                            .background(colors.surfaceContainer)
                                            .foregroundStyle(colors.ink)
                                            .clipShape(RoundedRectangle(cornerRadius: 7))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(pdfController.matchCount == 0)
                                }

                                // Status / Match Counter Line (Matches Android v2 DocumentViewerKt)
                                if pdfController.isSearching {
                                    Text("Mencari teks dalam PDF...")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(colors.inkMuted)
                                } else if pdfController.matchCount > 0 {
                                    Text("\(pdfController.matchCount) temuan (\(pdfController.currentMatchIndex + 1)/\(pdfController.matchCount)) - Hal. \(pdfController.currentMatchPage)")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(Color(hex: 0x15803D))
                                } else if pdfController.isLikelyScanned {
                                    Text("Dokumen hasil scan gambar (tidak memuat teks digital)")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color(hex: 0xEA580C))
                                } else if searchInput.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                                    Text("Tidak ditemukan kata kunci \"\(searchInput)\"")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(colors.inkMuted)
                                }
                            }
                            .padding(10)
                            .background(colors.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.border, lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.24), radius: 10, y: 4)
                            .padding(.horizontal, 12)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        // Floating Dark Bottom Capsule Toolbar (Exact Port of Android v2 DocumentViewerKt)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) {
                                if !(downloaded?.isImage ?? true) {
                                    Button {
                                        jumpPageInput = "\(pdfController.currentPage)"
                                        showJumpPageDialog = true
                                    } label: {
                                        Text("\(pdfController.currentPage)/\(max(1, pdfController.totalPages))")
                                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 10)
                                            .frame(height: 36)
                                            .background(Color.white.opacity(0.14))
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)

                                    Rectangle().fill(Color.white.opacity(0.28)).frame(width: 1, height: 22).padding(.horizontal, 2)

                                    capsuleIconBtn("minus.magnifyingglass", disabled: pdfController.zoomPercent <= 100) {
                                        pdfController.zoomOut()
                                    }
                                    capsuleIconBtn("plus.magnifyingglass", disabled: pdfController.zoomPercent >= 500) {
                                        pdfController.zoomIn()
                                    }
                                    capsuleIconBtn("arrow.up.left.and.arrow.down.right", tint: pdfController.zoomPercent > 105 ? colors.headerOnBrandAccent : .white.opacity(0.4), disabled: pdfController.zoomPercent <= 105) {
                                        pdfController.resetFit()
                                    }

                                    Button {
                                        zoomInput = "\(pdfController.zoomPercent)"
                                        showZoomDialog = true
                                    } label: {
                                        Text("\(pdfController.zoomPercent)%")
                                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 9)
                                            .frame(height: 34)
                                            .background(Color.white.opacity(0.14))
                                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.white.opacity(0.28), lineWidth: 1))
                                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    }
                                    .buttonStyle(.plain)

                                    Rectangle().fill(Color.white.opacity(0.28)).frame(width: 1, height: 22).padding(.horizontal, 2)

                                    capsuleIconBtn(showSearchBar ? "xmark" : "magnifyingglass", tint: showSearchBar ? colors.headerOnBrandAccent : .white) {
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            showSearchBar.toggle()
                                            if !showSearchBar {
                                                searchInput = ""
                                                pdfController.clearSearch()
                                            }
                                        }
                                    }
                                }

                                capsuleIconBtn("rotate.right") {
                                    rotation = (rotation + 90) % 360
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                        }
                        .background(Color(hex: 0x0B1622).opacity(0.94))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.35), radius: 10, y: 4)
                        .padding(.horizontal, 12)
                    }
                    .padding(.bottom, 14)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: target.id) {
            await loadDocument()
        }
        .alert("Loncat ke Halaman", isPresented: $showJumpPageDialog) {
            TextField("1 - \(max(1, pdfController.totalPages))", text: $jumpPageInput)
                .keyboardType(.numberPad)
            Button("Batal", role: .cancel) {}
            Button("Buka") {
                if let p = Int(jumpPageInput.trimmingCharacters(in: .whitespaces)) {
                    pdfController.jumpToPage(p)
                }
            }
        } message: {
            Text("Masukkan nomor halaman (1 - \(max(1, pdfController.totalPages))):")
        }
        .sheet(isPresented: $showZoomDialog) {
            VStack(spacing: 14) {
                Text("Atur Persentase Zoom")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(colors.ink)
                Text("Masukkan skala pembesaran layar (100% - 500%) atau pilih preset:")
                    .font(.system(size: 12.5))
                    .foregroundStyle(colors.inkMuted)
                    .multilineTextAlignment(.center)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(zoomPresets, id: \.self) { pct in
                        let active = pdfController.zoomPercent == pct
                        Button {
                            pdfController.setZoomPercent(pct)
                            showZoomDialog = false
                        } label: {
                            Text("\(pct)%")
                                .font(.system(size: 13, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(active ? colors.primary : colors.surfaceContainer)
                                .foregroundStyle(active ? colors.onPrimary : colors.ink)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    TextField("100 - 500", text: $zoomInput)
                        .keyboardType(.numberPad)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .padding(10)
                        .background(colors.surfaceContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    Text("%").font(.system(size: 14, weight: .bold)).foregroundStyle(colors.inkMuted)
                }

                HStack(spacing: 10) {
                    SiapOutlinedButton("Batal", color: colors.ink, bg: colors.surfaceContainer) {
                        showZoomDialog = false
                    }
                    SiapFilledButton("Terapkan", bg: colors.primary, fg: colors.onPrimary) {
                        if let v = Int(zoomInput.trimmingCharacters(in: .whitespaces)) {
                            pdfController.setZoomPercent(v)
                        }
                        showZoomDialog = false
                    }
                }
            }
            .padding(18)
            .background(colors.surface)
            .presentationDetents([.height(310)])
        }
        .sheet(item: $activeSheet) { sheet in
            if let doc = downloaded {
                switch sheet {
                case .share:
                    SiapShareSheet(items: [doc.localURL])
                case .print:
                    BapPrintSheet(
                        title: target.title,
                        fileURL: doc.localURL,
                        isImage: doc.isImage,
                        colors: colors
                    )
                    .environmentObject(app)
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
                }
            }
        }
    }

    private func capsuleIconBtn(_ icon: String, tint: Color = .white, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(disabled ? Color.white.opacity(0.28) : tint)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func loadDocument() async {
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }
        let user = app.session?.username ?? ""
        let pass = app.session?.password ?? ""
        let email = app.session?.usernameEmail ?? ""
        do {
            downloaded = try await SiapApiClient.shared.downloadDocumentFile(
                urlStr: target.url.absoluteString,
                username: user,
                password: pass,
                fallbackEmail: email
            )
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}

// MARK: - Manual PIB Modal Sheet

struct ManualPibSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let colors: SiapColors

    @State private var noPib = ""
    @State private var tglDate = Date()
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Tambah Dokumen PIB Manual")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("Tutup")
                        .font(.system(size: 13, weight: .bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.16))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(colors.headerGradient)

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nomor PIB (6 digit)")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textSecondary)
                    TextField("Masukkan Nomor PIB...", text: $noPib)
                        .keyboardType(.numberPad)
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundStyle(colors.textPrimary)
                        .padding(12)
                        .background(colors.surfaceElevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(colors.cardBorder, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Tanggal PIB")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textSecondary)
                    DatePicker("Tanggal PIB", selection: $tglDate, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .tint(colors.primaryAction)
                        .padding(10)
                        .background(colors.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                SiapFilledButton(
                    isSaving ? "Menyimpan..." : "Simpan Dokumen Manual",
                    icon: "checkmark.circle.fill",
                    bg: colors.primaryAction,
                    fg: colors.onPrimaryAction,
                    isLoading: isSaving
                ) {
                    Task { await saveManual() }
                }
                .disabled(isSaving || noPib.trimmingCharacters(in: .whitespaces).isEmpty)

                Spacer()
            }
            .padding(16)
            .background(colors.backdrop)
        }
    }

    private func saveManual() async {
        guard let nip = app.session?.nip else { return }
        isSaving = true
        defer { isSaving = false }
        let df = SiapCrypto.wibFormatter("yyyy-MM-dd")
        do {
            try await SiapApiClient.shared.insertDokManual(
                nip: nip,
                noPib: noPib.trimmingCharacters(in: .whitespacesAndNewlines),
                tglPib: df.string(from: tglDate)
            )
            app.showToast("Dokumen PIB manual ditambahkan!")
            await app.loadPibs()
            dismiss()
        } catch {
            app.showToast("Gagal simpan: \(error.localizedDescription)")
        }
    }
}

// MARK: - Tab 2: Instruksi Pemeriksaan (Daftar IP Sudah Diperiksa + Aju Barcon + Instruksi Lorong)

struct LorongTabView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var uiPrefs = SiapV2UiPrefs.shared
    let colors: SiapColors

    @State private var subMode = 0 // 0 = Daftar IP (SIAP 3.0), 1 = Instruksi Lorong
    @State private var ipQuery = ""
    @State private var statusFilter = "Semua" // Semua | Belum periksa | Sedang periksa | Selesai periksa | BAP terbit
    @State private var tpsFilter = "Semua TPS"
    @State private var contFilter = "Semua" // Semua | FCL | LCL
    @State private var oldestFirst = false
    @State private var lorongQuery = ""

    private var tpsOptions: [String] {
        let unique = Set(app.assignedIps.map { SiapV2BerandaFilter.cleanServerField($0.tps, default: "") }.filter { !$0.isEmpty })
        return ["Semua TPS"] + unique.sorted()
    }

    private var isFilterActive: Bool {
        statusFilter != "Semua" || tpsFilter != "Semua TPS" || contFilter != "Semua" || oldestFirst
    }

    private var filteredIps: [AssignedIpItem] {
        let q = ipQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = app.assignedIps.filter { item in
            let stUp = item.status.uppercased()
            switch statusFilter {
            case "Belum periksa":
                if !(stUp.contains("BELUM") || stUp == "IP" || stUp.contains("SIAP")) { return false }
            case "Sedang periksa":
                if !(stUp.contains("SEDANG") || stUp.contains("PROSES")) { return false }
            case "Selesai periksa":
                if !(!item.isSudahBap && (stUp.contains("SELESAI") || stUp.contains("BELUM BAP"))) { return false }
            case "BAP terbit":
                if !item.isSudahBap { return false }
            default:
                break
            }
            if tpsFilter != "Semua TPS" && item.tps.trimmingCharacters(in: .whitespacesAndNewlines) != tpsFilter {
                return false
            }
            if contFilter == "FCL" && !item.jenisKontainer.uppercased().contains("FCL") { return false }
            if contFilter == "LCL" && !item.jenisKontainer.uppercased().contains("LCL") { return false }
            if q.isEmpty { return true }
            return item.noPib.lowercased().contains(q)
                || item.importir.lowercased().contains(q)
                || item.tps.lowercased().contains(q)
                || item.kodeTiket.lowercased().contains(q)
                || item.status.lowercased().contains(q)
        }
        return oldestFirst ? list.reversed() : list
    }

    private var filteredLorong: [InstruksiLorongItem] {
        let q = lorongQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return app.lorongItems }
        return app.lorongItems.filter {
            $0.noContainer.lowercased().contains(q)
                || $0.noPib.lowercased().contains(q)
                || $0.instruksiLorong.lowercased().contains(q)
                || $0.status.lowercased().contains(q)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 9) {
                // V2 Top Dark Command Bar (Matches Android BrowsePibContent)
                VStack(spacing: 7) {
                    HStack(spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(colors.searchFieldPlaceholder)
                            TextField(
                                "",
                                text: subMode == 0 ? $ipQuery : $lorongQuery,
                                prompt: Text(subMode == 0 ? "Cari No PIB / Importir" : "Cari Kontainer / PIB")
                                    .foregroundColor(colors.searchFieldPlaceholder)
                            )
                            .font(.system(size: 13))
                            .foregroundStyle(colors.searchFieldText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit {
                                if subMode == 0 {
                                    Task { await app.loadAssignedIps(query: ipQuery, reset: true) }
                                }
                            }
                            let curQ = subMode == 0 ? ipQuery : lorongQuery
                            if !curQ.isEmpty {
                                Button {
                                    if subMode == 0 {
                                        ipQuery = ""
                                        Task { await app.loadAssignedIps(query: "", reset: true) }
                                    } else {
                                        lorongQuery = ""
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(colors.searchFieldPlaceholder)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(colors.searchFieldBg)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.searchFieldBorder, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        // Density Segmented Toggle (Luas vs Sempit — Matches Android v2)
                        if subMode == 0 {
                            HStack(spacing: 2) {
                                Button {
                                    uiPrefs.assignedIpCompactDensity = false
                                } label: {
                                    Image(systemName: "rectangle.grid.1x2.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .frame(width: 28, height: 28)
                                        .background(!uiPrefs.assignedIpCompactDensity ? colors.headerOnBrand : Color.clear)
                                        .foregroundStyle(!uiPrefs.assignedIpCompactDensity ? colors.commandBarBg : colors.headerOnBrandMuted)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    uiPrefs.assignedIpCompactDensity = true
                                } label: {
                                    Image(systemName: "list.bullet")
                                        .font(.system(size: 12, weight: .bold))
                                        .frame(width: 28, height: 28)
                                        .background(uiPrefs.assignedIpCompactDensity ? colors.headerOnBrand : Color.clear)
                                        .foregroundStyle(uiPrefs.assignedIpCompactDensity ? colors.commandBarBg : colors.headerOnBrandMuted)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(3)
                            .background(colors.searchActionBg)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        // Refresh
                        Button {
                            Task {
                                if subMode == 0 {
                                    await app.loadAssignedIps(query: ipQuery, reset: true)
                                } else {
                                    await app.loadLorong()
                                }
                            }
                        } label: {
                            Group {
                                if app.isLoadingAssignedIps || app.isLoadingLorong {
                                    ProgressView().tint(colors.headerOnBrandAccent).scaleEffect(0.75)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 36, height: 36)
                            .background(colors.searchActionBg)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(app.isLoadingAssignedIps || app.isLoadingLorong)
                    }

                    // Row 2: Count + SubMode switcher
                    HStack(spacing: 8) {
                        Text(subMode == 0 ? "\(filteredIps.count) IP" : "\(filteredLorong.count) Kontainer")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(colors.headerOnBrand)
                        Spacer()
                        HStack(spacing: 4) {
                            commandMiniTab("Daftar IP", active: subMode == 0) {
                                subMode = 0
                                if app.assignedIps.isEmpty { Task { await app.loadAssignedIps(query: ipQuery, reset: true) } }
                            }
                            commandMiniTab("Lorong", active: subMode == 1) {
                                subMode = 1
                                if app.lorongItems.isEmpty { Task { await app.loadLorong() } }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(colors.commandBarBg)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.isDark ? colors.commandBarBorder : Color.clear, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.top, 8)

                if subMode == 0 {
                    // V2 BrowseFilterBar (Status | TPS | FCL/LCL | Terbaru/Terlama | Reset)
                    TpsFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                        filterMenuPill(
                            label: statusFilter == "Semua" ? "Status" : statusFilter,
                            active: statusFilter != "Semua",
                            options: ["Semua", "Belum periksa", "Sedang periksa", "Selesai periksa", "BAP terbit"],
                            selection: $statusFilter
                        )
                        filterMenuPill(
                            label: tpsFilter == "Semua TPS" ? "TPS" : tpsFilter,
                            active: tpsFilter != "Semua TPS",
                            options: tpsOptions,
                            selection: $tpsFilter
                        )
                        filterMenuPill(
                            label: contFilter == "Semua" ? "FCL/LCL" : contFilter,
                            active: contFilter != "Semua",
                            options: ["Semua", "FCL", "LCL"],
                            selection: $contFilter
                        )
                        Button {
                            oldestFirst.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.arrow.down").font(.system(size: 10, weight: .bold))
                                Text(oldestFirst ? "Terlama" : "Terbaru").font(.system(size: 11, weight: .bold))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(oldestFirst ? colors.accentContainer : colors.surface)
                            .foregroundStyle(oldestFirst ? colors.onAccentContainer : colors.inkMuted)
                            .overlay(Capsule().stroke(oldestFirst ? colors.secondary : colors.border, lineWidth: 1))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        if isFilterActive {
                            Button {
                                statusFilter = "Semua"
                                tpsFilter = "Semua TPS"
                                contFilter = "Semua"
                                oldestFirst = false
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold))
                                    Text("Reset").font(.system(size: 11, weight: .bold))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(colors.statusSiapBg)
                                .foregroundStyle(colors.statusSiapFg)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)

                    if let err = app.assignedIpError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text(err).font(.system(size: 12))
                        }
                        .foregroundStyle(colors.statusSiapFg)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colors.statusSiapBg)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.horizontal, 12)
                    }

                    if app.isLoadingAssignedIps && app.assignedIps.isEmpty {
                        VStack(spacing: 10) {
                            ProgressView().tint(colors.secondary).scaleEffect(1.1)
                            Text("Memuat Daftar IP Terbaru dari SIAP 3.0...")
                                .font(.system(size: 13))
                                .foregroundStyle(colors.inkMuted)
                        }
                        .padding(.vertical, 42)
                    } else if filteredIps.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.system(size: 36))
                                .foregroundStyle(colors.inkMuted)
                            Text("Belum ada Daftar IP ditemukan")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(colors.ink)
                            if ipQuery.trimmingCharacters(in: .whitespaces).count >= 3 {
                                SiapFilledButton("Cari '\(ipQuery)' di server", icon: "magnifyingglass", bg: colors.primary, fg: colors.onPrimary) {
                                    Task { await app.loadAssignedIps(query: ipQuery, reset: true) }
                                }
                                .frame(maxWidth: 240)
                            }
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .background(colors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 12)
                    } else {
                        ForEach(filteredIps) { item in
                            if uiPrefs.assignedIpCompactDensity {
                                AssignedIpCompactCardView(item: item, colors: colors)
                                    .padding(.horizontal, 12)
                            } else {
                                AssignedIpCardView(item: item, colors: colors)
                                    .padding(.horizontal, 12)
                            }
                        }

                        if app.assignedIpHasMore && app.assignedIps.count < 75 {
                            Button {
                                Task { await app.loadAssignedIps(query: ipQuery, reset: false) }
                            } label: {
                                Text(app.isLoadingAssignedIps ? "Memuat..." : "Tampilkan lebih banyak")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(colors.isDark ? Color(hex: 0x38BDF8) : Color(hex: 0x0284C7))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 42)
                                    .background(colors.isDark ? Color(hex: 0x1E293B) : Color(hex: 0xF1F5F9))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(colors.isDark ? Color(hex: 0x0284C7) : Color(hex: 0x38BDF8), lineWidth: 1))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(app.isLoadingAssignedIps)
                            .padding(.horizontal, 12)
                        }

                        if ipQuery.trimmingCharacters(in: .whitespaces).count >= 3 {
                            SiapFilledButton("Cari '\(ipQuery)' di server", icon: "magnifyingglass", bg: colors.primary, fg: colors.onPrimary) {
                                Task { await app.loadAssignedIps(query: ipQuery, reset: true) }
                            }
                            .padding(.horizontal, 12)
                        }
                    }
                } else {
                    if app.isLoadingLorong && app.lorongItems.isEmpty {
                        ProgressView("Memuat Instruksi Lorong...").tint(colors.secondary).padding(.top, 40)
                    } else if filteredLorong.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "shippingbox").font(.system(size: 36)).foregroundStyle(colors.inkMuted)
                            Text("Belum ada Instruksi Lorong").font(.system(size: 15, weight: .bold)).foregroundStyle(colors.ink)
                        }
                        .padding(32)
                        .frame(maxWidth: .infinity)
                        .background(colors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 12)
                    } else {
                        ForEach(filteredLorong) { item in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(item.noContainer)
                                        .font(.system(size: 15, weight: .heavy, design: .monospaced))
                                        .foregroundStyle(colors.ink)
                                    if !item.ukuranContainer.isEmpty && item.ukuranContainer != "-" {
                                        Text("UK \(item.ukuranContainer)")
                                            .font(.system(size: 10.5, weight: .bold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(colors.accentContainer)
                                            .foregroundStyle(colors.onAccentContainer)
                                            .clipShape(Capsule())
                                    }
                                    Spacer()
                                    SiapStatusChip(text: item.status, colors: colors)
                                }

                                HStack(spacing: 8) {
                                    Text("PIB \(item.noPib) • \(SiapCrypto.formatDisplayDate(item.tglPib))")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(colors.inkMuted)
                                    Spacer()
                                    Button {
                                        UIPasteboard.general.string = item.noContainer
                                        app.showToast("Disalin: \(item.noContainer)")
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                            .font(.system(size: 12.5, weight: .bold))
                                            .foregroundStyle(colors.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }

                                if !item.instruksiLorong.isEmpty && item.instruksiLorong != "-" {
                                    SiapMetaRow(label: "Instruksi", value: item.instruksiLorong, colors: colors)
                                }
                                if !item.pelaksanaanLorong.isEmpty && item.pelaksanaanLorong != "-" {
                                    SiapMetaRow(label: "Pelaksanaan", value: item.pelaksanaanLorong, colors: colors)
                                }
                                if !item.alasanLorong.isEmpty && item.alasanLorong != "-" {
                                    SiapMetaRow(label: "Alasan", value: item.alasanLorong, colors: colors)
                                }
                            }
                            .padding(12)
                            .background(colors.surface)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(.horizontal, 12)
                        }
                    }
                }
            }
            .padding(.bottom, 18)
        }
        .refreshable {
            if subMode == 0 {
                await app.loadAssignedIps(query: ipQuery, reset: true)
            } else {
                await app.loadLorong()
            }
        }
        .task {
            if app.assignedIps.isEmpty && app.session != nil {
                await app.loadAssignedIps(query: ipQuery, reset: true)
            }
        }
    }

    private func commandMiniTab(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(active ? colors.headerOnBrand : colors.searchActionBg)
                .foregroundStyle(active ? colors.commandBarBg : colors.headerOnBrandMuted)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func filterMenuPill(label: String, active: Bool, options: [String], selection: Binding<String>) -> some View {
        Menu {
            ForEach(options, id: \.self) { opt in
                Button {
                    selection.wrappedValue = opt
                } label: {
                    HStack {
                        Text(opt)
                        if selection.wrappedValue == opt { Image(systemName: "checkmark") }
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(label).font(.system(size: 11, weight: .bold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(active ? colors.accentContainer : colors.surface)
            .foregroundStyle(active ? colors.onAccentContainer : colors.inkMuted)
            .overlay(Capsule().stroke(active ? colors.secondary : colors.border, lineWidth: 1))
            .clipShape(Capsule())
        }
    }
}

struct IpFilterChip: View {
    let title: String
    let active: Bool
    let colors: SiapColors
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(active ? colors.primary : colors.surface)
                .foregroundStyle(active ? colors.onPrimary : colors.inkMuted)
                .overlay(Capsule().stroke(active ? Color.clear : colors.border, lineWidth: 1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - V2 Daftar IP Leading Swipe-Right Action Drawer (Kendala/Temuan + Barcon)

struct AssignedIpSwipeDrawerView: View {
    let compact: Bool
    let hasKendala: Bool
    let hasTemuan: Bool
    let barconSubmitted: Bool
    let colors: SiapColors
    let onKendala: () -> Void
    let onBarcon: () -> Void

    private var kendalaLabel: String {
        if compact {
            if hasKendala && hasTemuan { return "K&T ✓" }
            if hasKendala { return "Kendala ✓" }
            if hasTemuan { return "Temuan ✓" }
            return "Kendala"
        } else {
            if hasKendala && hasTemuan { return "K&T ✓\nLapor" }
            if hasKendala { return "Kendala ✓" }
            if hasTemuan { return "Temuan ✓" }
            return "Kendala /\nTemuan"
        }
    }

    private var barconLabel: String {
        if compact {
            return barconSubmitted ? "Barcon ✓" : "Barcon"
        } else {
            return barconSubmitted ? "Barcon ✓" : "Aju Barcon"
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            Button(action: onKendala) {
                VStack(spacing: 2) {
                    Image(systemName: (hasKendala || hasTemuan) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: compact ? 12 : 14, weight: .bold))
                    Text(kendalaLabel)
                        .font(.system(size: compact ? 10 : 10.5, weight: .bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 4)
                .background((hasKendala || hasTemuan) ? Color(hex: 0xB45309) : colors.dangerSolid)
                .clipShape(RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous))
            }
            .buttonStyle(.plain)

            Button(action: onBarcon) {
                VStack(spacing: 2) {
                    Image(systemName: barconSubmitted ? "checkmark.seal.fill" : "flask.fill")
                        .font(.system(size: compact ? 12 : 14, weight: .bold))
                    Text(barconLabel)
                        .font(.system(size: compact ? 10 : 10.5, weight: .bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 4)
                .background(barconSubmitted ? Color(hex: 0x059669) : colors.secondary)
                .clipShape(RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .frame(width: compact ? 84 : 96)
    }
}

// MARK: - V2 Daftar IP Compact 3-Column Card (Exact Port of Android AssignedIpCompactCard)

struct AssignedIpCompactCardView: View {
    @EnvironmentObject var app: AppState
    let item: AssignedIpItem
    let colors: SiapColors

    @State private var drawerOpen = false

    var body: some View {
        let pibDoc = item.toPibDocument()
        let st = colors.statusBadgeStyle(for: item.status)
        let barconDone = app.isBarconSubmitted(for: pibDoc)
        let hasKendala = app.isKendalaSubmitted(for: pibDoc)
        let hasTemuan = app.isTemuanSubmitted(for: pibDoc)

        HStack(spacing: drawerOpen ? 6 : 0) {
            if drawerOpen {
                AssignedIpSwipeDrawerView(
                    compact: true,
                    hasKendala: hasKendala,
                    hasTemuan: hasTemuan,
                    barconSubmitted: barconDone,
                    colors: colors,
                    onKendala: { drawerOpen = false; app.openKendalaTemuanForm(for: pibDoc) },
                    onBarcon: { drawerOpen = false; app.openBarconForm(for: pibDoc) }
                )
                .transition(.move(edge: .leading).combined(with: .opacity))
            }

            // 3-Column Card
            HStack(spacing: 0) {
                // Left 26pt: More (⋮) / Close (✕) Toggle
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { drawerOpen.toggle() }
                } label: {
                    Image(systemName: drawerOpen ? "xmark" : "ellipsis")
                        .rotationEffect(.degrees(drawerOpen ? 0 : 90))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(drawerOpen ? colors.secondary : colors.inkMuted)
                        .frame(width: 26)
                        .frame(maxHeight: .infinity)
                }
                .buttonStyle(.plain)

                Rectangle().fill(colors.border).frame(width: 1)

                // Center Column
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(item.status.isEmpty ? "IP" : item.status.uppercased())
                            .font(.system(size: 9.5, weight: .heavy))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(st.bg)
                            .foregroundStyle(st.fg)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        Text("· \(item.jenisKontainer)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(colors.inkMuted)
                        Spacer(minLength: 2)
                        if !item.tps.isEmpty && item.tps != "-" {
                            Text(item.tps)
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(colors.accentContainer)
                                .foregroundStyle(colors.onAccentContainer)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .lineLimit(1)
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(item.noPib)
                            .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(colors.ink)
                        Text(SiapCrypto.formatDisplayDate(item.tglPib))
                            .font(.system(size: 10))
                            .foregroundStyle(colors.inkMuted)
                        Spacer()
                        if !item.waktuIp.isEmpty && item.waktuIp != "-" {
                            Text(item.waktuIp)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(colors.inkMuted)
                                .lineLimit(1)
                        }
                    }

                    Text(item.importir)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(colors.ink)
                        .lineLimit(1)

                    // Inline Report Status Chips
                    if hasKendala || hasTemuan || barconDone {
                        HStack(spacing: 4) {
                            if hasKendala && hasTemuan {
                                V2StatusChip(text: "✓ K&T", tone: .proses, colors: colors)
                            } else if hasTemuan {
                                V2StatusChip(text: "✓ TEMUAN", tone: .proses, colors: colors)
                            } else if hasKendala {
                                V2StatusChip(text: "✓ KENDALA", tone: .pending, colors: colors)
                            }
                            if barconDone {
                                V2StatusChip(text: "✓ BARCON", tone: .proses, colors: colors)
                            }
                        }
                    }

                    // Contact mini row
                    HStack(spacing: 8) {
                        if !item.namaPfpd.isEmpty && item.namaPfpd != "-" {
                            Button {
                                if item.hpPfpd.filter(\.isNumber).count >= 8 {
                                    app.openWhatsAppForPib(pibDoc, role: .pfpd)
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text("PFPD \(item.namaPfpd)").font(.system(size: 10)).foregroundStyle(colors.inkMuted).lineLimit(1)
                                    if item.hpPfpd.filter(\.isNumber).count >= 8 {
                                        Circle().fill(colors.whatsappSolid).frame(width: 6, height: 6)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        if !item.namaPj.isEmpty && item.namaPj != "-" {
                            Button {
                                if item.hpPj.filter(\.isNumber).count >= 8 {
                                    app.openWhatsAppForPib(pibDoc, role: .pic)
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text("PJ \(item.namaPj)").font(.system(size: 10)).foregroundStyle(colors.inkMuted).lineLimit(1)
                                    if item.hpPj.filter(\.isNumber).count >= 8 {
                                        Circle().fill(colors.whatsappSolid).frame(width: 6, height: 6)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)

                Rectangle().fill(colors.border).frame(width: 1)

                // Right 78pt Column: BAP + (Rincian | Browse)
                VStack(spacing: 5) {
                    bapCompactButton(pibDoc: pibDoc)

                    HStack(spacing: 4) {
                        Button {
                            openRincian(pibDoc: pibDoc)
                        } label: {
                            Text("Rincian")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(colors.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 24)
                                .background(colors.surfaceContainer)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            app.searchPibInBrowse(query: item.noPib, fromTps: false, origin: .daftarIp)
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(colors.onAccentContainer)
                                .frame(width: 24, height: 24)
                                .background(colors.accentContainer)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(5)
                .frame(width: 82)
            }
            .background(colors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.border, lineWidth: 1))
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { val in
                    guard abs(val.translation.width) > abs(val.translation.height) * 1.3 else { return }
                    if val.translation.width > 48 {
                        withAnimation(.easeInOut(duration: 0.18)) { drawerOpen = true }
                    } else if val.translation.width < -48 {
                        withAnimation(.easeInOut(duration: 0.18)) { drawerOpen = false }
                    }
                }
        )
    }

    @ViewBuilder
    private func bapCompactButton(pibDoc: PibDocument) -> some View {
        if item.isSudahBap {
            Button {
                if let u = URL(string: item.linkCetakBap), !item.linkCetakBap.isEmpty {
                    app.activeDokap = DokapTarget(title: "BAP • PIB \(item.noPib)", url: u)
                } else {
                    Task { await app.openBapForPib(pibDoc) }
                }
            } label: {
                Text("BAP")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(colors.statusProsesFg)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(colors.statusProsesBg)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
        } else if item.canCreateBap {
            Button {
                app.openBapBuilder(item: item)
            } label: {
                Text("Buat BAP")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(colors.onSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(colors.secondary)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
        } else {
            Button {
                app.showToast("Selesaikan pemeriksaan fisik terlebih dahulu untuk membuat BAP")
            } label: {
                Text("Terkunci")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(colors.inkMuted)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(colors.surfaceContainer)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func openRincian(pibDoc: PibDocument) {
        if let existing = app.pibs.first(where: { $0.noPib.filter(\.isNumber) == item.noPib.filter(\.isNumber) }) {
            app.openPib(existing)
        } else {
            app.openPib(pibDoc)
        }
    }
}

// MARK: - V2 Daftar IP Wide Card with Leading Swipe-Right Drawer & Status Chips (Exact Port of Android AssignedIpCard)

struct AssignedIpCardView: View {
    @EnvironmentObject var app: AppState
    let item: AssignedIpItem
    let colors: SiapColors

    @State private var drawerOpen = false

    var body: some View {
        let pibDoc = item.toPibDocument()
        let st = colors.statusBadgeStyle(for: item.status)
        let barconDone = app.isBarconSubmitted(for: pibDoc)
        let hasKendala = app.isKendalaSubmitted(for: pibDoc)
        let hasTemuan = app.isTemuanSubmitted(for: pibDoc)

        HStack(spacing: drawerOpen ? 7 : 0) {
            if drawerOpen {
                AssignedIpSwipeDrawerView(
                    compact: false,
                    hasKendala: hasKendala,
                    hasTemuan: hasTemuan,
                    barconSubmitted: barconDone,
                    colors: colors,
                    onKendala: { drawerOpen = false; app.openKendalaTemuanForm(for: pibDoc) },
                    onBarcon: { drawerOpen = false; app.openBarconForm(for: pibDoc) }
                )
                .transition(.move(edge: .leading).combined(with: .opacity))
            }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Rectangle().fill(st.accent).frame(width: 4)

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("PIB \(item.noPib)")
                                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                                        .foregroundStyle(colors.ink)
                                    Text(item.jenisKontainer)
                                        .font(.system(size: 10, weight: .heavy))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(colors.accentContainer)
                                        .foregroundStyle(colors.onAccentContainer)
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                }
                                Text(SiapCrypto.formatDisplayDate(item.tglPib))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(colors.inkMuted)
                            }
                            Spacer(minLength: 4)
                            SiapStatusChip(text: item.status, colors: colors)
                        }

                        Text(item.importir)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(colors.ink)
                            .lineLimit(2)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                if !item.tps.isEmpty && item.tps != "-" {
                                    SiapMetaTag(icon: "building.2.fill", text: "TPS \(item.tps)", bg: colors.surfaceContainer, fg: colors.ink)
                                }
                                if !item.jumlahKontainer.isEmpty && item.jumlahKontainer != "-" {
                                    SiapMetaTag(icon: "shippingbox", text: item.jumlahKontainer, bg: colors.surfaceContainer, fg: colors.secondary)
                                }
                                if !item.waktuIp.isEmpty && item.waktuIp != "-" {
                                    SiapMetaTag(icon: "clock.fill", text: item.waktuIp, bg: colors.surfaceContainer, fg: colors.inkMuted)
                                }
                            }
                        }

                        // Inline Report Status Chips
                        if hasKendala || hasTemuan || barconDone {
                            HStack(spacing: 5) {
                                if hasKendala && hasTemuan {
                                    Button { app.openKendalaTemuanForm(for: pibDoc) } label: {
                                        V2StatusChip(text: "✓ K&T", tone: .proses, colors: colors)
                                    }.buttonStyle(.plain)
                                } else if hasTemuan {
                                    Button { app.openKendalaTemuanForm(for: pibDoc) } label: {
                                        V2StatusChip(text: "✓ TEMUAN", tone: .proses, colors: colors)
                                    }.buttonStyle(.plain)
                                } else if hasKendala {
                                    Button { app.openKendalaTemuanForm(for: pibDoc) } label: {
                                        V2StatusChip(text: "✓ KENDALA", tone: .pending, colors: colors)
                                    }.buttonStyle(.plain)
                                }
                                if barconDone {
                                    Button { app.openBarconForm(for: pibDoc) } label: {
                                        V2StatusChip(text: "✓ BARCON", tone: .proses, colors: colors)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Rectangle().fill(colors.border).frame(height: 1)

                // V2 Bottom Action Bar: [⋮/✕] | [Search Browse] | [Rincian] | [BAP / Buat BAP / BAP Terkunci]
                HStack(spacing: 0) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { drawerOpen.toggle() }
                    } label: {
                        Image(systemName: drawerOpen ? "xmark" : "ellipsis")
                            .rotationEffect(.degrees(drawerOpen ? 0 : 90))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(drawerOpen ? colors.secondary : colors.inkMuted)
                            .frame(width: 40, height: 38)
                    }
                    .buttonStyle(.plain)

                    Rectangle().fill(colors.border).frame(width: 1, height: 38)

                    Button {
                        app.searchPibInBrowse(query: item.noPib, fromTps: false, origin: .daftarIp)
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(colors.secondary)
                            .frame(width: 40, height: 38)
                    }
                    .buttonStyle(.plain)

                    Rectangle().fill(colors.border).frame(width: 1, height: 38)

                    Button {
                        if let existing = app.pibs.first(where: { $0.noPib.filter(\.isNumber) == item.noPib.filter(\.isNumber) }) {
                            app.openPib(existing)
                        } else {
                            app.openPib(pibDoc)
                        }
                    } label: {
                        Text("Rincian")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(colors.ink)
                            .frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.plain)

                    Rectangle().fill(colors.border).frame(width: 1, height: 38)

                    if item.isSudahBap {
                        Button {
                            if let u = URL(string: item.linkCetakBap), !item.linkCetakBap.isEmpty {
                                app.activeDokap = DokapTarget(title: "BAP • PIB \(item.noPib)", url: u)
                            } else {
                                Task { await app.openBapForPib(pibDoc) }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.richtext.fill").font(.system(size: 11.5, weight: .bold))
                                Text("BAP").font(.system(size: 12, weight: .bold))
                            }
                            .foregroundStyle(colors.statusProsesFg)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(colors.statusProsesBg.opacity(0.65))
                        }
                        .buttonStyle(.plain)
                    } else if item.canCreateBap {
                        Button {
                            app.openBapBuilder(item: item)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "square.and.pencil").font(.system(size: 11.5, weight: .bold))
                                Text("Buat BAP").font(.system(size: 12, weight: .bold))
                            }
                            .foregroundStyle(colors.onSecondary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(colors.secondary)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            app.showToast("Selesaikan pemeriksaan fisik terlebih dahulu untuk membuat BAP")
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "lock.fill").font(.system(size: 11, weight: .bold))
                                Text("BAP Terkunci").font(.system(size: 11, weight: .bold)).lineLimit(1)
                            }
                            .foregroundStyle(colors.inkMuted)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(colors.surfaceContainer.opacity(0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .background(colors.surface)
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(colors.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { val in
                    guard abs(val.translation.width) > abs(val.translation.height) * 1.3 else { return }
                    if val.translation.width > 48 {
                        withAnimation(.easeInOut(duration: 0.18)) { drawerOpen = true }
                    } else if val.translation.width < -48 {
                        withAnimation(.easeInOut(duration: 0.18)) { drawerOpen = false }
                    }
                }
        )
    }
}

// MARK: - Tab 3: Browse Pendok MK (Lampiran Dokumen) & Browse PIB

struct BrowseTabView: View {
    @EnvironmentObject var app: AppState
    let colors: SiapColors

    @State private var query = ""
    @State private var isLoading = false
    @State private var errorMsg: String?
    @State private var pendokResults: [PendokBrowseItem] = []

    // V2 Modal Bottom Sheets (Rincian Browse, Riwayat 3-Col Timeline, Lampiran 1-Line)
    @State private var detailTarget: PendokBrowseItem?
    @State private var historyTarget: PendokBrowseItem?
    @State private var historyEntries: [PendokHistoryEntry] = []
    @State private var isLoadingHistory = false
    @State private var attachmentTarget: PendokBrowseItem?
    @State private var attachmentsByKode: [String: [PendokDocumentAttachment]] = [:]
    @State private var isLoadingAttachments = false
    @State private var searchDebounceTask: Task<Void, Never>?

    private var quickPibChips: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for p in app.pibs {
            let num = SiapV2BerandaFilter.cleanServerField(p.noPib, default: "")
            if !num.isEmpty && seen.insert(num).inserted {
                out.append(num)
                if out.count >= 8 { break }
            }
        }
        return out
    }

    private var originLabel: String {
        switch app.browseOriginTab {
        case .daftarIp: return "Daftar IP"
        case .graha: return "Graha"
        case .npct: return "NPCT"
        case .tpsl: return "TPSL"
        default: return "Sebelumnya"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 9) {
                // V2 Top Dark Command Bar (Moved from bottom to TOP in v2.0.0!)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(colors.searchFieldPlaceholder)
                            TextField(
                                "",
                                text: $query,
                                prompt: Text("Cari No. PIB, Tiket, Importir...").foregroundColor(colors.searchFieldPlaceholder)
                            )
                            .font(.system(size: 13))
                            .foregroundStyle(colors.searchFieldText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { Task { await search() } }
                            .onChange(of: query) { newVal in
                                searchDebounceTask?.cancel()
                                let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard trimmed.count >= 3 else { return }
                                searchDebounceTask = Task {
                                    try? await Task.sleep(nanoseconds: 450_000_000)
                                    guard !Task.isCancelled else { return }
                                    await search()
                                }
                            }
                            if !query.isEmpty && !isLoading {
                                Button {
                                    query = ""
                                    pendokResults = []
                                    errorMsg = nil
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(colors.searchFieldPlaceholder)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 38)
                        .background(colors.searchFieldBg)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.searchFieldBorder, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        Button {
                            Task { await search() }
                        } label: {
                            Group {
                                if isLoading {
                                    ProgressView().tint(colors.headerOnBrandAccent).scaleEffect(0.75)
                                } else {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(query.trimmingCharacters(in: .whitespaces).count >= 3 ? .white : colors.searchActionDisabledFg)
                                }
                            }
                            .frame(width: 38, height: 38)
                            .background(colors.searchActionBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading || query.trimmingCharacters(in: .whitespaces).count < 3)
                    }

                    // Contextual Strip inside Command Bar
                    if app.browseReturnToTps || !pendokResults.isEmpty {
                        HStack(spacing: 8) {
                            if app.browseReturnToTps {
                                Button {
                                    let dest = app.browseOriginTab ?? .graha
                                    app.browseReturnToTps = false
                                    app.browseOriginTab = nil
                                    app.selectRootTab(dest)
                                } label: {
                                    Text("‹ Kembali ke \(originLabel)")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(colors.headerOnBrandAccent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.white.opacity(0.12))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                            if !pendokResults.isEmpty {
                                Text("\(pendokResults.count) dokumen")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(colors.headerOnBrandMuted)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(colors.commandBarBg)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.isDark ? colors.commandBarBorder : Color.clear, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.top, 8)

                // Quick PIB Chips Row (NEW in v2 — up to 8 active Beranda PIBs)
                if !quickPibChips.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(quickPibChips, id: \.self) { num in
                                let active = query.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(num) == .orderedSame
                                Button {
                                    query = num
                                    Task { await search() }
                                } label: {
                                    Text("PIB \(num)")
                                        .font(.system(size: 11.5, weight: active ? .bold : .medium))
                                        .padding(.horizontal, 10)
                                        .frame(minHeight: 28)
                                        .background(active ? colors.accentContainer : Color.clear)
                                        .foregroundStyle(active ? colors.onAccentContainer : colors.inkMuted)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .stroke(active ? colors.secondary : colors.border, lineWidth: 1)
                                        )
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                }

                if let errorMsg {
                    VStack(spacing: 8) {
                        Text(errorMsg)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(colors.danger)
                            .multilineTextAlignment(.center)
                        SiapOutlinedButton("Coba Lagi", icon: "arrow.clockwise", color: colors.secondary) {
                            Task { await search() }
                        }
                        .frame(maxWidth: 160)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.border, lineWidth: 1))
                    .padding(.horizontal, 12)
                }

                if isLoading {
                    ProgressView("Memuat Pendok MK SIAP 3.0...")
                        .tint(colors.secondary)
                        .padding(.top, 36)
                } else if query.trimmingCharacters(in: .whitespaces).count < 3 && pendokResults.isEmpty {
                    // V2 Empty Guide State (Matches Android PendokBrowseScreenKt)
                    VStack(spacing: 12) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(colors.secondary)
                            .frame(width: 52, height: 52)
                            .background(colors.accentContainer)
                            .clipShape(Circle())

                        Text("Browse Dokumen Pendok MK")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(colors.ink)

                        Text(query.trimmingCharacters(in: .whitespaces).isEmpty
                             ? "Ketik di kolom pencarian atas atau pilih chip PIB cepat untuk melihat status & dokumen real-time dari SIAP 3.0"
                             : "Ketik minimal 3 karakter untuk memulai pencarian real-time")
                            .font(.system(size: 12.5))
                            .foregroundStyle(colors.inkMuted)
                            .multilineTextAlignment(.center)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Format yang Didukung")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(colors.ink)
                            Text("• No. PIB: 6 digit angka (contoh: 012345)\n• Nama Importir: nama lengkap atau potongan nama perusahaan")
                                .font(.system(size: 11.5))
                                .foregroundStyle(colors.inkMuted)
                            Divider().background(colors.border)
                            Text("Integrasi Pencarian Monitoring TPS")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(colors.ink)
                            Text("Pada menu TPS (Graha, NPCT, TPSL) atau Daftar IP, ketuk ikon cari untuk membuka status dokumen secara otomatis di sini.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(colors.inkMuted)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.border, lineWidth: 1))
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                } else if pendokResults.isEmpty {
                    Text("Tidak ditemukan dokumen dengan kata kunci \"\(query)\"")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(colors.inkMuted)
                        .padding(.top, 36)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(pendokResults) { item in
                            PendokBrowseCardView(
                                item: item,
                                matchedPib: matchedLocalPib(for: item),
                                colors: colors,
                                onTapCard: { detailTarget = item },
                                onTapHistory: { openHistory(for: item) },
                                onTapDocs: { openAttachments(for: item) }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            .padding(.bottom, 18)
        }
        .task {
            if let pending = app.pendingBrowseQuery, !pending.isEmpty {
                let autoExpand = app.pendingBrowseAutoExpand
                app.pendingBrowseQuery = nil
                app.pendingBrowseAutoExpand = false
                query = pending
                await search(autoOpenFirstAttachments: autoExpand)
            }
        }
        .onChange(of: app.pendingBrowseQuery) { newVal in
            guard let pending = newVal, !pending.isEmpty else { return }
            let autoExpand = app.pendingBrowseAutoExpand
            app.pendingBrowseQuery = nil
            app.pendingBrowseAutoExpand = false
            query = pending
            Task { await search(autoOpenFirstAttachments: autoExpand) }
        }
        .sheet(item: $detailTarget) { item in
            PendokDetailBottomSheet(
                item: item,
                matchedPib: matchedLocalPib(for: item),
                colors: colors,
                onOpenHistory: {
                    detailTarget = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { openHistory(for: item) }
                },
                onOpenDocs: {
                    detailTarget = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { openAttachments(for: item) }
                }
            )
            .environmentObject(app)
            .preferredColorScheme(app.themeMode.preferredColorScheme)
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $historyTarget) { item in
            PendokHistoryBottomSheet(
                item: item,
                entries: historyEntries,
                isLoading: isLoadingHistory,
                colors: colors
            )
            .preferredColorScheme(app.themeMode.preferredColorScheme)
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $attachmentTarget) { item in
            PendokAttachmentsBottomSheet(
                item: item,
                attachments: attachmentsByKode[item.actionId] ?? [],
                isLoading: isLoadingAttachments,
                colors: colors
            ) { att in
                attachmentTarget = nil
                if let u = URL(string: att.fileUrl) {
                    app.activeDokap = DokapTarget(title: "\(att.namaDokumen) • PIB \(item.noPib)", url: u)
                }
            }
            .preferredColorScheme(app.themeMode.preferredColorScheme)
            .presentationDetents([.medium, .large])
        }
    }

    private func matchedLocalPib(for item: PendokBrowseItem) -> PibDocument? {
        let key = SiapV2BerandaFilter.normalizeBerandaPibKey(item.noPib)
        guard !key.isEmpty else { return nil }
        return app.pibs.first { SiapV2BerandaFilter.normalizeBerandaPibKey($0.noPib) == key }
    }

    private func search(autoOpenFirstAttachments: Bool = false) async {
        guard let sess = app.session else { return }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3 else { return }
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }
        do {
            let results = try await SiapApiClient.shared.browsePendok(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                query: q,
                start: 0,
                length: 15
            )
            pendokResults = results
            if autoOpenFirstAttachments, let first = results.first {
                detailTarget = first
            }
        } catch {
            errorMsg = error.localizedDescription
        }
    }

    private func openHistory(for item: PendokBrowseItem) {
        historyTarget = item
        historyEntries = []
        isLoadingHistory = true
        Task {
            defer { isLoadingHistory = false }
            guard let sess = app.session else { return }
            if let list = try? await SiapApiClient.shared.fetchPendokHistory(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                kodePelayanan: item.actionId
            ) {
                historyEntries = list
            }
        }
    }

    private func openAttachments(for item: PendokBrowseItem) {
        attachmentTarget = item
        if attachmentsByKode[item.actionId] != nil { return }
        isLoadingAttachments = true
        Task {
            defer { isLoadingAttachments = false }
            guard let sess = app.session else { return }
            if let list = try? await SiapApiClient.shared.fetchPendokAttachments(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                kodePelayanan: item.actionId
            ) {
                attachmentsByKode[item.actionId] = list
            }
        }
    }
}

/// V2 Compact Swiss Browse Result Card (Tap row -> Rincian Sheet; trailing Riwayat & DOK icons)
struct PendokBrowseCardView: View {
    @EnvironmentObject var app: AppState
    let item: PendokBrowseItem
    let matchedPib: PibDocument?
    let colors: SiapColors
    let onTapCard: () -> Void
    let onTapHistory: () -> Void
    let onTapDocs: () -> Void

    var body: some View {
        let jalur = colors.jalurBadgeStyle(for: item.jalur)
        let st = colors.statusBadgeStyle(for: item.isDitolak ? "DITOLAK" : item.status)

        VStack(alignment: .leading, spacing: 7) {
            // Top Header: Jalur + PIB + Date | Status
            HStack(spacing: 6) {
                if !item.jalur.isEmpty && item.jalur != "-" {
                    Text(item.jalur.uppercased())
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(jalur.bg)
                        .foregroundStyle(jalur.fg)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(jalur.border, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                Text(item.noPib)
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(colors.ink)
                if !item.tglPib.isEmpty {
                    Text(SiapCrypto.formatDisplayDate(item.tglPib))
                        .font(.system(size: 11))
                        .foregroundStyle(colors.inkMuted)
                }
                Spacer(minLength: 4)
                Text((item.isDitolak ? "DITOLAK" : item.status).uppercased())
                    .font(.system(size: 10, weight: .heavy))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(st.bg)
                    .foregroundStyle(st.fg)
                    .clipShape(Capsule())
            }

            Text(item.namaImportir.isEmpty ? "-" : item.namaImportir)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(colors.ink)
                .lineLimit(2)

            if item.isDitolak && !item.alasanPenolakan.isEmpty {
                HStack(spacing: 4) {
                    Text("ALASAN")
                        .font(.system(size: 9.5, weight: .heavy))
                    Text(item.alasanPenolakan)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(2)
                }
                .foregroundStyle(colors.statusSiapFg)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.statusSiapBg)
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }

            // Footer: PJ + WA dot | Riwayat + DOK icon buttons
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Text("PJ")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(colors.inkMuted)
                    Text(matchedPib?.cleanedNamaPj ?? (item.pfpd.isEmpty ? "-" : item.pfpd))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(colors.inkMuted)
                        .lineLimit(1)
                    if let p = matchedPib, p.hasPhonePj {
                        Image(systemName: "message.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(colors.whatsappSolid)
                            .clipShape(Circle())
                            .onTapGesture {
                                app.openWhatsAppForPib(p, role: .pic)
                            }
                            .onLongPressGesture {
                                app.copyPhoneNumber(p.hpPj, roleLabel: "PJ")
                            }
                    }
                }
                Spacer()
                Button(action: onTapHistory) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(colors.ink)
                        .frame(width: 34, height: 32)
                        .background(colors.surfaceContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)

                Button(action: onTapDocs) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(colors.onAccentContainer)
                        .frame(width: 34, height: 32)
                        .background(colors.accentContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(item.isDitolak ? colors.dangerSolid : colors.border, lineWidth: item.isDitolak ? 1.2 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onTapCard)
    }
}

/// Exact Port of Android v2 PendokDetailBottomSheet (Copy Nomor Tiket, Salin No. PIB, PJ WhatsApp, Riwayat & Dokumen)
struct PendokDetailBottomSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let item: PendokBrowseItem
    let matchedPib: PibDocument?
    let colors: SiapColors
    let onOpenHistory: () -> Void
    let onOpenDocs: () -> Void

    private var resolvedTicket: String {
        for cand in [matchedPib?.kodeTiket ?? "", item.noAju, item.rowId, item.actionId] {
            let c = SiapV2BerandaFilter.cleanServerField(cand, default: "")
            if !c.isEmpty && c != item.noPib { return c }
        }
        return ""
    }

    var body: some View {
        let jalur = colors.jalurBadgeStyle(for: item.jalur)
        let st = colors.statusBadgeStyle(for: item.isDitolak ? "DITOLAK" : item.status)

        VStack(alignment: .leading, spacing: 12) {
            Capsule()
                .fill(colors.border)
                .frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

            // 1. Header FlowRow
            TpsFlowLayout(horizontalSpacing: 6, verticalSpacing: 4) {
                Text("PIB \(item.noPib)")
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(colors.ink)
                if !item.jalur.isEmpty && item.jalur != "-" {
                    Text(item.jalur.uppercased())
                        .font(.system(size: 10.5, weight: .bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(jalur.bg)
                        .foregroundStyle(jalur.fg)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(jalur.border, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                Text((item.isDitolak ? "DITOLAK" : item.status).uppercased())
                    .font(.system(size: 10.5, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(st.bg)
                    .foregroundStyle(st.fg)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            // 2. Copyable Nomor Tiket Card
            if !resolvedTicket.isEmpty {
                V2CopyableMetadataRow(label: "Nomor Tiket", value: resolvedTicket, colors: colors) {
                    UIPasteboard.general.string = resolvedTicket
                    app.showToast("Nomor Tiket disalin: \(resolvedTicket)")
                }
            }

            // 3. Metadata Card
            VStack(alignment: .leading, spacing: 7) {
                Text(item.namaImportir.isEmpty ? "-" : item.namaImportir)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(colors.ink)
                    .textSelection(.enabled)

                HStack {
                    Text("Tanggal PIB: \(item.tglPib.isEmpty ? "-" : SiapCrypto.formatDisplayDate(item.tglPib))")
                        .font(.system(size: 12))
                        .foregroundStyle(colors.inkMuted)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = item.noPib
                        app.showToast("No. PIB \(item.noPib) disalin")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc").font(.system(size: 11, weight: .bold))
                            Text("Salin No. PIB").font(.system(size: 11.5, weight: .bold))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(colors.accentContainer)
                        .foregroundStyle(colors.onAccentContainer)
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(colors.secondary.opacity(0.45), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                }

                if !item.pfpd.isEmpty && item.pfpd != "-" {
                    Text("PFPD: \(item.pfpd)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(colors.ink)
                        .textSelection(.enabled)
                }

                HStack {
                    let pjVal: String = {
                        guard let p = matchedPib else { return "Tidak tersedia" }
                        let nm = p.cleanedNamaPj
                        if p.hasPhonePj { return "\(nm) (\(p.hpPj))" }
                        return nm == "-" ? "Tidak tersedia" : nm
                    }()
                    Text("Pengguna Jasa: \(pjVal)")
                        .font(.system(size: 12))
                        .foregroundStyle(colors.inkMuted)
                    Spacer()
                    if let p = matchedPib, p.hasPhonePj {
                        Image(systemName: "message.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(colors.whatsappSolid)
                            .clipShape(Circle())
                            .onTapGesture {
                                dismiss()
                                app.openWhatsAppForPib(p, role: .pic)
                            }
                            .onLongPressGesture {
                                app.copyPhoneNumber(p.hpPj, roleLabel: "PJ")
                            }
                    }
                }
            }
            .padding(12)
            .background(colors.surfaceContainer)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.border, lineWidth: 1))

            if item.isDitolak && !item.alasanPenolakan.isEmpty {
                Text("Alasan Penolakan: \(item.alasanPenolakan)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(colors.statusSiapFg)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.statusSiapBg)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Spacer(minLength: 4)

            // 5. Bottom Action Row (Riwayat | Dokumen)
            HStack(spacing: 10) {
                SiapFilledButton("Riwayat", icon: "clock.arrow.circlepath", bg: colors.primary, fg: colors.onPrimary, action: onOpenHistory)
                SiapOutlinedButton("Dokumen", icon: "doc.text.fill", color: colors.primary, bg: colors.surface, action: onOpenDocs)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .background(colors.surface.ignoresSafeArea())
    }
}

/// Exact Port of Android v2 PendokHistoryDialog (3-Column Timeline Bottom Sheet)
struct PendokHistoryBottomSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: PendokBrowseItem
    let entries: [PendokHistoryEntry]
    let isLoading: Bool
    let colors: SiapColors

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Riwayat Dokumen",
                subtitle: "PIB \(item.noPib) • \(item.namaImportir)",
                colors: colors,
                onBack: { dismiss() },
                backIcon: "xmark"
            ) {
                if !isLoading && !entries.isEmpty {
                    Text("\(entries.count) tahap")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(colors.inkMuted)
                }
            }

            if isLoading {
                Spacer()
                ProgressView("Mengambil riwayat dokumen...")
                    .tint(colors.secondary)
                Spacer()
            } else if entries.isEmpty {
                Spacer()
                Text("Belum ada riwayat dokumen yang tercatat.")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(colors.inkMuted)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                            let isLast = idx == entries.count - 1
                            let isRejected = entry.status.uppercased().contains("TOLAK") || entry.status.uppercased().contains("REJECT")
                            let parts = splitDateTime(entry.waktu)

                            HStack(alignment: .top, spacing: 0) {
                                // Left 74pt: Date / Time
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(parts.date)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(colors.ink)
                                    if !parts.time.isEmpty {
                                        Text(parts.time)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(colors.inkMuted)
                                    }
                                }
                                .frame(width: 74, alignment: .trailing)

                                // Middle 28pt: Vertical connector + Node
                                VStack(spacing: 0) {
                                    ZStack {
                                        if isLast {
                                            Circle()
                                                .fill(isRejected ? colors.statusSiapBg : colors.accentContainer)
                                                .frame(width: 18, height: 18)
                                        }
                                        Circle()
                                            .fill(isRejected ? colors.dangerSolid : colors.secondary)
                                            .frame(width: 10, height: 10)
                                    }
                                    .frame(height: 18)
                                    if !isLast {
                                        Rectangle()
                                            .fill(colors.border)
                                            .frame(width: 1.2)
                                            .frame(maxHeight: .infinity)
                                    }
                                }
                                .frame(width: 28)

                                // Right: Status, Actor, Keterangan
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.status)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(isRejected ? colors.statusSiapFg : colors.ink)
                                    if !entry.petugas.isEmpty && entry.petugas != "-" {
                                        HStack(spacing: 4) {
                                            Text("OLEH").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(colors.outline)
                                            Text(entry.petugas).font(.system(size: 11.5)).foregroundStyle(colors.inkMuted)
                                        }
                                    }
                                    if !entry.keterangan.isEmpty && entry.keterangan != "-" && entry.keterangan != entry.status {
                                        Text(entry.keterangan)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(isRejected ? colors.statusSiapFg : colors.inkMuted)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(isRejected ? colors.statusSiapBg : colors.surfaceContainer)
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                }
                                .padding(.bottom, 16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
        .background(colors.surface.ignoresSafeArea())
    }

    private func splitDateTime(_ raw: String) -> (date: String, time: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ").map(String.init)
        if parts.count >= 2 {
            let time = parts[1].prefix(5).replacingOccurrences(of: ":", with: ".")
            return (parts[0], time)
        }
        return (trimmed.isEmpty ? "-" : trimmed, "")
    }
}

/// Exact Port of Android v2 PendokAttachmentsDialog (Smart 1-Line Compact Titles + LIHAT)
struct PendokAttachmentsBottomSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: PendokBrowseItem
    let attachments: [PendokDocumentAttachment]
    let isLoading: Bool
    let colors: SiapColors
    let onOpen: (PendokDocumentAttachment) -> Void

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Lampiran Dokumen",
                subtitle: "PIB \(item.noPib) • \(item.namaImportir)",
                colors: colors,
                onBack: { dismiss() },
                backIcon: "xmark"
            ) {
                if !isLoading && !attachments.isEmpty {
                    Text("\(attachments.count) berkas")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(colors.inkMuted)
                }
            }

            if isLoading {
                Spacer()
                ProgressView("Mengambil berkas lampiran...")
                    .tint(colors.secondary)
                Spacer()
            } else if attachments.isEmpty {
                Spacer()
                Text("Tidak ada berkas dokumen lampiran.")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(colors.inkMuted)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(attachments) { att in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(CompactAttachmentTitleHelper.compactTitle(rawNama: att.namaDokumen, rawJenis: att.jenisDokumen))
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(colors.ink)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.78)
                                    if !att.tglUpload.isEmpty {
                                        HStack(spacing: 4) {
                                            Text("DIUNGGAH").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(colors.outline)
                                            Text(att.tglUpload).font(.system(size: 11)).foregroundStyle(colors.inkMuted)
                                        }
                                    }
                                }
                                Spacer()
                                Button {
                                    onOpen(att)
                                } label: {
                                    Text("LIHAT")
                                        .font(.system(size: 11.5, weight: .heavy))
                                        .frame(width: 58, height: 38)
                                        .background(colors.accentContainer)
                                        .foregroundStyle(colors.onAccentContainer)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(11)
                            .background(colors.surfaceContainer)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                    }
                    .padding(14)
                }
            }
        }
        .background(colors.surface.ignoresSafeArea())
    }
}

struct BrowseSegmentPill: View {
    let title: String
    let active: Bool
    let colors: SiapColors
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(active ? colors.primaryAction : colors.surface)
                .foregroundStyle(active ? colors.onPrimaryAction : colors.textSecondary)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(active ? Color.clear : colors.cardBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 4: TPS Monitoring Hub (Implemented in TpsMonitoringView.swift)

// MARK: - In-Place Lampiran & Detail Sheet for Any TPS Monitoring Document

struct TpsDocumentLampiranSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let item: TpsLampiranTarget
    let colors: SiapColors

    @State private var isLoading = true
    @State private var errorMsg: String?
    @State private var pendokMatches: [PendokBrowseItem] = []
    @State private var selectedPendokIdx = 0
    @State private var attachments: [PendokDocumentAttachment] = []
    @State private var siapFbDokap: [(String, URL)] = []
    @State private var bapUrl: String?
    @State private var isSwitchingMatch = false

    private var totalAttachmentCount: Int {
        attachments.count + siapFbDokap.count + (bapUrl != nil ? 1 : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.pib.isEmpty ? item.container : "Dokumen PIB \(item.pib)")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Text("\(item.source) • \(item.container)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(SiapColors.hintOnNavy)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("Tutup")
                        .font(.system(size: 13, weight: .bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.16))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(colors.headerGradient)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if isLoading {
                        VStack(spacing: 12) {
                            ProgressView().tint(colors.primaryAction).scaleEffect(1.1)
                            Text("Mengambil data Pendok MK, SIAP FB & Lampiran PDF untuk PIB \(item.pib)...")
                                .font(.system(size: 13))
                                .foregroundStyle(colors.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else {
                        if let errorMsg {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                Text(errorMsg).font(.system(size: 12.5))
                            }
                            .foregroundStyle(colors.danger)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(colors.danger.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }

                        // Multi-match selector if SIAP 3.0 returned more than 1 Pendok row
                        if pendokMatches.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(Array(pendokMatches.prefix(6).enumerated()), id: \.offset) { idx, m in
                                        let active = idx == selectedPendokIdx
                                        Button {
                                            selectedPendokIdx = idx
                                            Task { await loadAttachmentsForMatch(m) }
                                        } label: {
                                            Text("PIB \(m.noPib) (\(m.tglPib.isEmpty ? m.actionId : m.tglPib))")
                                                .font(.system(size: 11.5, weight: .bold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(active ? colors.primaryAction : colors.surface)
                                                .foregroundStyle(active ? colors.onPrimaryAction : colors.textSecondary)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        if selectedPendokIdx < pendokMatches.count {
                            let info = pendokMatches[selectedPendokIdx]
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text("Info Pendok MK (SIAP 3.0)")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(colors.textPrimary)
                                    Spacer()
                                    SiapStatusChip(text: info.status, colors: colors)
                                }
                                SiapMetaRow(label: "No. / Tgl PIB", value: "\(info.noPib) / \(info.tglPib)", colors: colors)
                                SiapMetaRow(label: "Importir", value: info.namaImportir, colors: colors)
                                if !info.pfpd.isEmpty {
                                    SiapMetaRow(label: "PFPD", value: info.pfpd, colors: colors)
                                }
                                if !info.jalur.isEmpty {
                                    SiapMetaRow(label: "Jalur", value: info.jalur, colors: colors)
                                }
                                if !info.actionId.isEmpty {
                                    SiapMetaRow(label: "Kode Layanan", value: info.actionId, colors: colors)
                                }
                            }
                            .padding(13)
                            .background(colors.surface)
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }

                        // Lampiran Dokumen List (SIAP 3.0 + SIAP FB Dokap + BAP)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Lampiran Dokumen (\(totalAttachmentCount))")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(colors.textPrimary)
                                Spacer()
                                if isSwitchingMatch {
                                    ProgressView().tint(colors.primaryAction).scaleEffect(0.8)
                                }
                            }

                            if totalAttachmentCount == 0 {
                                VStack(spacing: 8) {
                                    Text("Belum ada file lampiran PDF ditemukan untuk PIB \(item.pib).")
                                        .font(.system(size: 13))
                                        .foregroundStyle(colors.textHint)
                                        .multilineTextAlignment(.center)
                                    Text("Pastikan akun SIAP 3.0 di tab Akun sudah aktif atau coba cari manual di tab Browse.")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(colors.textSecondary)
                                        .multilineTextAlignment(.center)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity)
                                .background(colors.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            } else {
                                ForEach(attachments) { att in
                                    Button {
                                        if let u = URL(string: att.fileUrl) {
                                            dismiss()
                                            app.activeDokap = DokapTarget(title: "\(att.namaDokumen) • PIB \(item.pib)", url: u)
                                        }
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "doc.richtext.fill")
                                                .font(.system(size: 18))
                                                .foregroundStyle(colors.primaryAction)
                                                .frame(width: 34, height: 34)
                                                .background(colors.primaryContainer)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(att.namaDokumen)
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(colors.textPrimary)
                                                    .lineLimit(2)
                                                Text(att.tglUpload.isEmpty ? att.jenisDokumen : "\(att.jenisDokumen) • \(att.tglUpload)")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(colors.textHint)
                                            }
                                            Spacer()
                                            Text("Buka PDF")
                                                .font(.system(size: 11.5, weight: .bold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(colors.primaryAction)
                                                .foregroundStyle(colors.onPrimaryAction)
                                                .clipShape(Capsule())
                                        }
                                        .padding(11)
                                        .background(colors.surface)
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }

                                ForEach(siapFbDokap, id: \.1.absoluteString) { label, url in
                                    Button {
                                        dismiss()
                                        app.activeDokap = DokapTarget(title: "\(label) • PIB \(item.pib)", url: url)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "doc.fill")
                                                .font(.system(size: 18))
                                                .foregroundStyle(colors.secondary)
                                                .frame(width: 34, height: 34)
                                                .background(colors.surfaceElevated)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(label)
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(colors.textPrimary)
                                                Text("Lampiran SIAP FB")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(colors.textHint)
                                            }
                                            Spacer()
                                            Text("Buka PDF")
                                                .font(.system(size: 11.5, weight: .bold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(colors.secondary)
                                                .foregroundStyle(colors.onSecondary)
                                                .clipShape(Capsule())
                                        }
                                        .padding(11)
                                        .background(colors.surface)
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }

                                if let bap = bapUrl, let u = URL(string: bap) {
                                    Button {
                                        dismiss()
                                        app.activeDokap = DokapTarget(title: "BAP • PIB \(item.pib)", url: u)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "checkmark.seal.fill")
                                                .font(.system(size: 18))
                                                .foregroundStyle(colors.success)
                                                .frame(width: 34, height: 34)
                                                .background(colors.success.opacity(0.16))
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("Berita Acara Pemeriksaan (BAP)")
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(colors.textPrimary)
                                                Text("Cetak BAP SIAP 3.0")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(colors.textHint)
                                            }
                                            Spacer()
                                            Text("Buka PDF")
                                                .font(.system(size: 11.5, weight: .bold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(colors.success)
                                                .foregroundStyle(colors.isDark ? Color(hex: 0x052E16) : .white)
                                                .clipShape(Capsule())
                                        }
                                        .padding(11)
                                        .background(colors.surface)
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        SiapOutlinedButton("Buka Lengkap di Tab Browse", icon: "doc.text.magnifyingglass", color: colors.secondary, bg: colors.surface) {
                            dismiss()
                            app.searchPibInBrowse(query: item.pib.isEmpty ? item.importir : item.pib, fromTps: true)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(14)
            }
            .background(colors.backdrop)
        }
        .task {
            await loadLampiran()
        }
    }

    private func loadAttachmentsForMatch(_ match: PendokBrowseItem) async {
        guard let sess = app.session, !match.actionId.isEmpty else { return }
        isSwitchingMatch = true
        defer { isSwitchingMatch = false }
        if let list = try? await SiapApiClient.shared.fetchPendokAttachments(
            username: sess.username,
            password: sess.password,
            fallbackEmail: sess.usernameEmail,
            kodePelayanan: match.actionId
        ) {
            attachments = list
        }
    }

    private func loadLampiran() async {
        guard let sess = app.session else { return }
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }

        // 1. Query SIAP 3.0 Pendok MK with flexible PIB variants + Importir fallback
        do {
            let found = try await SiapApiClient.shared.searchPendokFlexible(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                noPib: item.pib,
                importirHint: item.importir
            )
            pendokMatches = found
            selectedPendokIdx = 0
            if let first = found.first, !first.actionId.isEmpty {
                attachments = try await SiapApiClient.shared.fetchPendokAttachments(
                    username: sess.username,
                    password: sess.password,
                    fallbackEmail: sess.usernameEmail,
                    kodePelayanan: first.actionId
                )
            }
        } catch {
            errorMsg = error.localizedDescription
        }

        // 2. Also merge SIAP FB Dokap (browse_data -> get_dokumen) so documents missing from Pendok MK still appear!
        let digits = item.pib.filter(\.isNumber)
        if !digits.isEmpty {
            if let fbDocs = try? await SiapApiClient.shared.browsePibData(nip: sess.nip, noPib: digits),
               let firstFb = fbDocs.first, !firstFb.kodeTiket.isEmpty,
               let dokMap = try? await SiapApiClient.shared.fetchDokumen(kodeTiket: firstFb.kodeTiket) {
                let existingUrls = Set(attachments.map(\.fileUrl))
                var extra: [(String, URL)] = []
                for (k, v) in dokMap.sorted(by: { $0.key < $1.key }) {
                    let absStr = SiapApiClient.shared.absolutizeSiap3(v)
                    if !existingUrls.contains(absStr), let u = URL(string: absStr) {
                        extra.append((k, u))
                    }
                }
                siapFbDokap = extra
            }
            // 3. Also check BAP cetak_bap URL
            bapUrl = try? await SiapApiClient.shared.fetchBapUrlForPib(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                noPib: item.pib
            )
        }
    }
}

// MARK: - Authentic Android Aju Barcon & Kendala/Temuan Sheet (Auto-Prefill + Masked Google Form)

struct AjuBarconFormSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let target: BarconFormTarget
    let colors: SiapColors

    @State private var webStatus: BarconWebStatus = .loading
    @State private var activeUrl: URL
    @State private var reloadTrigger = 0
    @State private var showQuickCopy = false

    init(target: BarconFormTarget, colors: SiapColors) {
        self.target = target
        self.colors = colors
        self._activeUrl = State(initialValue: target.formUrl)
    }

    var body: some View {
        let barconDone = app.isBarconSubmitted(for: target.pib)
        let kendalaDone = app.isKendalaSubmitted(for: target.pib)
        let temuanDone = app.isTemuanSubmitted(for: target.pib)
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: target.title,
                subtitle: "PIB \(target.pib.noPib)",
                colors: colors,
                onBack: { dismiss() },
                trailing: {
                    HStack(spacing: 6) {
                        Button {
                            reloadTrigger += 1
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(colors.textPrimary)
                                .frame(width: 32, height: 32)
                                .background(colors.surfaceElevated)
                                .overlay(Circle().stroke(colors.cardBorder, lineWidth: 1))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Muat ulang dan isi otomatis")

                        Button {
                            UIApplication.shared.open(activeUrl)
                        } label: {
                            Image(systemName: "safari.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(colors.primaryAction)
                                .frame(width: 32, height: 32)
                                .background(colors.primaryContainer)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Buka formulir terisi di Safari")
                    }
                }
            )

            // V2 Dark PIB Hero Strip
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("PIB \(target.pib.noPib)")
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                        if !target.pib.tglPib.isEmpty {
                            Text("· \(PibDateFormat.displayPibDate(target.pib.tglPib))")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.72))
                        }
                    }
                    Text(target.pib.importir.isEmpty ? "-" : target.pib.importir)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.86))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if !target.pib.kodeTps.isEmpty && target.pib.kodeTps != "-" {
                    Text(target.pib.kodeTps)
                        .font(.system(size: 10.5, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.14))
                        .foregroundStyle(SiapColors.brandAmber)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(colors.commandBarBg)

            // Live Auto-Prefill Status Bar
            statusBanner

            // Optional 1-Tap Quick Copy Helper Chips (Collapsed by default since fields auto-fill)
            if showQuickCopy {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        QuickCopyChip(label: "PIB: \(target.pib.noPib)", value: target.pib.noPib, colors: colors, app: app)
                        QuickCopyChip(label: "Tgl: \(SiapCrypto.formatDisplayDate(target.pib.tglPib))", value: SiapCrypto.formatDisplayDate(target.pib.tglPib), colors: colors, app: app)
                        QuickCopyChip(label: "TPS: \(target.pib.kodeTps)", value: target.pib.kodeTps, colors: colors, app: app)
                        QuickCopyChip(label: "Importir", value: target.pib.importir, colors: colors, app: app)
                        if let sess = app.session {
                            QuickCopyChip(label: "NIP", value: sess.nip, colors: colors, app: app)
                            QuickCopyChip(label: "Nama", value: sess.displayName, colors: colors, app: app)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .background(colors.surface)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(colors.divider).frame(height: 0.75)
                }
            }

            ZStack {
                BarconGoogleFormWebView(
                    formId: target.formId,
                    pib: target.pib,
                    session: app.session,
                    isKendalaTemuan: target.isKendalaTemuan,
                    isDark: colors.isDark,
                    reloadTrigger: reloadTrigger,
                    status: $webStatus,
                    activeUrl: $activeUrl
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if webStatus == .applyingPrefill {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(colors.primaryAction)
                            .scaleEffect(1.1)
                        Text("Mengisi kolom formulir otomatis...")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(colors.textPrimary)
                        Text("Sesuai format SIAP NEO v2")
                            .font(.system(size: 11.5))
                            .foregroundStyle(colors.textSecondary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .background(colors.surface.opacity(0.96))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(colors.cardBorder, lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.2), radius: 12, y: 4)
                }
            }

            if !target.isKendalaTemuan {
                HStack(spacing: 10) {
                    SiapFilledButton(
                        barconDone ? "✓ Sudah Diajukan (Tap untuk Batal)" : "Tandai Aju Barcon Selesai",
                        icon: barconDone ? "checkmark.seal.fill" : "checkmark.circle",
                        bg: barconDone ? colors.success : colors.primaryAction,
                        fg: barconDone ? (colors.isDark ? Color(hex: 0x052E16) : .white) : colors.onPrimaryAction
                    ) {
                        app.toggleBarconSubmitted(for: target.pib)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(colors.surface)
                .overlay(alignment: .top) {
                    Rectangle().fill(colors.divider).frame(height: 0.75)
                }
            } else {
                HStack(spacing: 8) {
                    SiapOutlinedButton(
                        kendalaDone ? "✓ Kendala Tercatat" : "Tandai Kendala",
                        icon: kendalaDone ? "checkmark.circle.fill" : "exclamationmark.triangle",
                        color: kendalaDone ? colors.warning : colors.textSecondary
                    ) {
                        app.markKendalaTemuanSubmitted(for: target.pib, isTemuan: false)
                        app.showToast("Status Kendala PIB \(target.pib.noPib) ditandai")
                    }
                    SiapOutlinedButton(
                        temuanDone ? "✓ Temuan Tercatat" : "Tandai Temuan",
                        icon: temuanDone ? "checkmark.seal.fill" : "flag.fill",
                        color: temuanDone ? colors.success : colors.secondary
                    ) {
                        app.markKendalaTemuanSubmitted(for: target.pib, isTemuan: true)
                        app.showToast("Status Temuan PIB \(target.pib.noPib) ditandai")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(colors.surface)
                .overlay(alignment: .top) {
                    Rectangle().fill(colors.divider).frame(height: 0.75)
                }
            }
        }
        .onChange(of: webStatus) { newStatus in
            if newStatus == .submitted {
                if target.isKendalaTemuan {
                    app.markKendalaTemuanSubmitted(for: target.pib, isTemuan: false)
                    app.showToast("Laporan Kendala/Temuan berhasil dikirim ke Google Form!")
                } else {
                    app.markBarconSubmitted(for: target.pib)
                }
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        HStack(spacing: 8) {
            switch webStatus {
            case .loading, .applyingPrefill:
                ProgressView()
                    .controlSize(.small)
                    .tint(colors.primaryAction)
                Text(webStatus == .applyingPrefill ? "Mengisi kolom otomatis..." : "Memuat formulir Google...")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(colors.textSecondary)
                    .lineLimit(1)
            case .needsGoogleLogin:
                Image(systemName: "person.badge.key.fill")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(colors.warning)
                Text("Login Gmail sekali — kolom Barcon terisi otomatis setelah masuk")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(colors.textPrimary)
                    .lineLimit(2)
            case .prefilled(let fields, let userEmail):
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(colors.success)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Otomatis terisi: \(fields.joined(separator: ", "))")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                        .lineLimit(1)
                    let hint = target.isKendalaTemuan
                        ? "Tinggal pilih jenis laporan & lengkapi detail"
                        : "Tinggal cek lokasi & upload foto, lalu Kirim"
                    Text(userEmail.isEmpty ? hint : "\(hint) • \(userEmail)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(colors.textSecondary)
                        .lineLimit(1)
                }
            case .readyNoPrefill:
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(colors.secondary)
                Text("Formulir siap — gunakan tombol Salin jika perlu")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(colors.textSecondary)
                    .lineLimit(1)
            case .submitted:
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(colors.success)
                Text("Terkirim! Jawaban Anda telah direkam Google Form.")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(colors.success)
                    .lineLimit(1)
            case .closed(let msg):
                Image(systemName: "lock.fill")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(colors.danger)
                Text(msg)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(colors.danger)
                    .lineLimit(2)
            case .error(let msg):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(colors.danger)
                Text(msg)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(colors.danger)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showQuickCopy.toggle()
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: showQuickCopy ? "chevron.up" : "doc.on.doc")
                        .font(.system(size: 10, weight: .bold))
                    Text(showQuickCopy ? "Sembunyi" : "Salin")
                        .font(.system(size: 10.5, weight: .bold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(colors.primaryContainer)
                .foregroundStyle(colors.onPrimaryContainer)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(colors.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(colors.divider).frame(height: 0.75)
        }
    }
}

struct QuickCopyChip: View {
    let label: String
    let value: String
    let colors: SiapColors
    let app: AppState

    var body: some View {
        Button {
            UIPasteboard.general.string = value
            app.showToast("Disalin: \(value)")
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10, weight: .bold))
                Text(label)
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(colors.primaryContainer)
            .foregroundStyle(colors.onPrimaryContainer)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - V2 Pengaturan Akun FullScreen (1:1 Port of Android v2 UserScreenKt)

struct UserTabView: View {
    private enum UserSheet: String, Identifiable {
        case printer
        case ttdPpf
        case waTemplates
        case permissions
        case storage
        case about
        case whatsNew
        var id: String { rawValue }
    }

    @EnvironmentObject var app: AppState
    @EnvironmentObject var notifManager: SiapNotificationManager
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var uiPrefs = SiapV2UiPrefs.shared
    @ObservedObject private var offlineStore = OfflinePhotoStore.shared
    let colors: SiapColors

    @State private var isTestingDiag = false
    @State private var isCheckingNewDocs = false
    @State private var isSendingTestNotif = false
    @State private var diagResults: [(String, Bool, String)] = []
    @State private var showLogoutConfirm = false
    @State private var siap3User = UserDefaults.standard.string(forKey: "siapneo_siap3_user") ?? ""
    @State private var siap3Pass = UserDefaults.standard.string(forKey: "siapneo_siap3_pass") ?? ""
    @State private var showSiap3Fields = false
    @State private var isTestingSiap3 = false
    @State private var isTestingPrinter = false
    @State private var printerStatusText: String?
    @State private var printerStatusOk: Bool = false
    @State private var activeUserSheet: UserSheet?
    @State private var printerConfig = PrinterConnectionConfig.load()
    @State private var ttdCacheBust = UUID().uuidString

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Pengaturan Akun",
                subtitle: "SIAP NEO v\(app.currentAppVersion)",
                colors: colors,
                onBack: { dismiss() },
                trailing: {
                    Button {
                        activeUserSheet = .about
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 11.5, weight: .bold))
                            Text("Tentang")
                                .font(.system(size: 11.5, weight: .bold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(colors.primaryContainer)
                        .foregroundStyle(colors.onPrimaryContainer)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Compact Profile Hero Card
                    HStack(spacing: 13) {
                        SiapUserAvatarBadge(session: app.session, size: 58)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.session?.displayName ?? "-")
                                .font(.system(size: 16, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            Text("NIP \(app.session?.nip ?? "-")")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(SiapColors.brandAmber)
                            if let jab = app.session?.jabatan, !jab.isEmpty {
                                Text(jab)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(SiapColors.hintOnNavy)
                                    .lineLimit(1)
                            }
                            if let email = app.session?.usernameEmail, !email.isEmpty {
                                Text(email)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.white.opacity(0.76))
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(colors.cardGradient)
                    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .padding(.top, 10)

                    // 2. TAMPILAN
                    v2SectionHeader("TAMPILAN")
                    VStack(alignment: .leading, spacing: 11) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Mode Tema").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(colors.textSecondary)
                            HStack(spacing: 7) {
                                ForEach(SiapThemeMode.allCases) { mode in
                                    let active = app.themeMode == mode
                                    Button {
                                        app.themeMode = mode
                                    } label: {
                                        Text(mode.label)
                                            .font(.system(size: 12, weight: .bold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8.5)
                                            .background(active ? colors.primaryAction : colors.surfaceElevated)
                                            .foregroundStyle(active ? colors.onPrimaryAction : colors.textPrimary)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                    .stroke(active ? colors.primaryAction : colors.cardBorder, lineWidth: 1)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Kepadatan Kartu").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(colors.textSecondary)
                            HStack(spacing: 7) {
                                ForEach(SiapUiDensity.allCases) { d in
                                    let active = app.uiDensity == d
                                    Button {
                                        app.uiDensity = d
                                    } label: {
                                        Text(d.label)
                                            .font(.system(size: 12, weight: .bold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8.5)
                                            .background(active ? colors.primaryAction : colors.surfaceElevated)
                                            .foregroundStyle(active ? colors.onPrimaryAction : colors.textPrimary)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                    .stroke(active ? colors.primaryAction : colors.cardBorder, lineWidth: 1)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(13)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // 3. LAYANAN (Template WA, TTD PPF, SIAP 3.0)
                    v2SectionHeader("LAYANAN")
                    VStack(spacing: 0) {
                        v2MenuRow(
                            icon: "text.bubble.fill",
                            iconColor: Color(hex: 0x16A34A),
                            title: "Template WhatsApp",
                            subtitle: "Atur format pesan PJ & PFPD + {Nama} pengirim",
                            badge: nil
                        ) {
                            activeUserSheet = .waTemplates
                        }

                        Divider().overlay(colors.divider).padding(.leading, 48)

                        // TTD PPF compact inline row + preview
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 10) {
                                Image(systemName: "signature")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(colors.primaryAction)
                                    .frame(width: 30, height: 30)
                                    .background(colors.primaryContainer)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text("Tanda Tangan Pemeriksa (TTD PPF)")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(colors.textPrimary)
                                    Text("Digunakan otomatis pada dokumen BAP")
                                        .font(.system(size: 11))
                                        .foregroundStyle(colors.textSecondary)
                                }
                                Spacer()
                                Button {
                                    activeUserSheet = .ttdPpf
                                } label: {
                                    Text("Ubah")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(colors.primaryAction)
                                        .foregroundStyle(colors.onPrimaryAction)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white)
                                    .frame(height: 92)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(colors.cardBorder, lineWidth: 1)
                                    )

                                if let nip = app.session?.nip, !nip.isEmpty,
                                   let url = URL(string: "\(SiapCrypto.ttdPpfAssetsBase)/\(SiapCrypto.sanitizeToken(nip)).png?v=\(ttdCacheBust)") {
                                    AsyncImage(url: url) { phase in
                                        switch phase {
                                        case .success(let img):
                                            img.resizable().scaledToFit()
                                                .frame(maxHeight: 74)
                                                .padding(8)
                                        case .empty:
                                            ProgressView().tint(SiapColors.brandNavy)
                                        case .failure:
                                            Text("Belum ada tanda tangan tersimpan")
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundStyle(Color.gray)
                                        @unknown default:
                                            EmptyView()
                                        }
                                    }
                                    .id(ttdCacheBust)
                                } else {
                                    Text("Belum ada tanda tangan tersimpan")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(Color.gray)
                                }
                            }
                        }
                        .padding(13)

                        Divider().overlay(colors.divider).padding(.leading, 48)

                        // Collapsible Kredensial SIAP 3.0
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { showSiap3Fields.toggle() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "key.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(colors.secondary)
                                    .frame(width: 30, height: 30)
                                    .background(colors.secondary.opacity(0.14))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text("Kredensial SIAP 3.0 (Lampiran & BAP)")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(colors.textPrimary)
                                    Text(siap3User.isEmpty ? "Otomatis mengikuti akun login SIAP NEO" : "Akun kustom: \(siap3User)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(colors.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: showSiap3Fields ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(colors.textHint)
                            }
                            .padding(13)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showSiap3Fields {
                            VStack(alignment: .leading, spacing: 9) {
                                Text("Kosongkan jika sama dengan akun login SIAP NEO. Isi manual hanya jika akun web SIAP 3.0 berbeda.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(colors.textHint)

                                TextField("Username / NIP SIAP 3.0 (opsional)", text: $siap3User)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.system(size: 13))
                                    .foregroundStyle(colors.textPrimary)
                                    .padding(10)
                                    .background(colors.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                                SecureField("Password SIAP 3.0 (opsional)", text: $siap3Pass)
                                    .font(.system(size: 13))
                                    .foregroundStyle(colors.textPrimary)
                                    .padding(10)
                                    .background(colors.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                                HStack(spacing: 8) {
                                    SiapOutlinedButton("Simpan", icon: "checkmark", color: colors.secondary) {
                                        UserDefaults.standard.set(siap3User.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "siapneo_siap3_user")
                                        UserDefaults.standard.set(siap3Pass, forKey: "siapneo_siap3_pass")
                                        SiapApiClient.shared.invalidateSiap3Session()
                                        app.showToast("Kredensial SIAP 3.0 disimpan")
                                    }
                                    SiapFilledButton(
                                        isTestingSiap3 ? "Menguji..." : "Tes Login",
                                        icon: "key.fill",
                                        bg: colors.primaryAction,
                                        fg: colors.onPrimaryAction,
                                        isLoading: isTestingSiap3
                                    ) {
                                        UserDefaults.standard.set(siap3User.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "siapneo_siap3_user")
                                        UserDefaults.standard.set(siap3Pass, forKey: "siapneo_siap3_pass")
                                        Task {
                                            isTestingSiap3 = true
                                            defer { isTestingSiap3 = false }
                                            do {
                                                try await SiapApiClient.shared.ensureSiap3Login(
                                                    username: app.session?.username ?? "",
                                                    password: app.session?.password ?? "",
                                                    fallbackEmail: app.session?.usernameEmail ?? "",
                                                    force: true
                                                )
                                                app.showToast("Login SIAP 3.0 Berhasil! Lampiran siap dibuka.")
                                            } catch {
                                                app.showToast("SIAP 3.0 gagal: \(error.localizedDescription)")
                                            }
                                        }
                                    }
                                    .disabled(isTestingSiap3)
                                }
                            }
                            .padding(.horizontal, 13)
                            .padding(.bottom, 13)
                        }
                    }
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // 4. PRINTER SMART CARD (V2 Inline Clipboard Parser + Quick Test)
                    v2SectionHeader("PRINTER KANTOR (SIAP PRINT)")
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            HStack(spacing: 8) {
                                Image(systemName: "printer.filled.and.paper")
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundStyle(SiapColors.brandAmber)
                                Text("Server SIAP Print")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(colors.textPrimary)
                            }
                            Spacer()
                            V2StatusChip(
                                text: printerConfig.isConfigured ? "TERKONFIGURASI" : "BELUM DIATUR",
                                tone: printerConfig.isConfigured ? .proses : .pending,
                                colors: colors
                            )
                        }

                        if printerConfig.isConfigured {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Mode: \(printerConfig.mode.label)")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(colors.textSecondary)
                                if let first = printerConfig.candidateBaseUrls().first {
                                    Text(first.url)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(colors.textPrimary)
                                        .lineLimit(1)
                                }
                                if !printerConfig.printerName.isEmpty {
                                    Text("Printer: \(printerConfig.printerName)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(colors.textHint)
                                }
                            }
                        } else {
                            Text("Salin alamat Funnel, Tailscale, atau IP LAN dari PC SIAP Print lalu ketuk Tempel Alamat di bawah.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(colors.textHint)
                        }

                        if let statusTxt = printerStatusText {
                            HStack(spacing: 6) {
                                Image(systemName: printerStatusOk ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(printerStatusOk ? colors.success : colors.danger)
                                Text(statusTxt)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(printerStatusOk ? colors.success : colors.danger)
                                    .lineLimit(2)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background((printerStatusOk ? colors.success : colors.danger).opacity(0.11))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        HStack(spacing: 8) {
                            SiapOutlinedButton("Tempel Alamat", icon: "doc.on.clipboard", color: colors.secondary) {
                                pasteSmartPrinterAddress()
                            }
                            if printerConfig.isConfigured {
                                SiapOutlinedButton(isTestingPrinter ? "Uji..." : "Tes Koneksi", icon: "bolt.horizontal.circle", color: SiapColors.brandAmber) {
                                    Task { await quickTestPrinter() }
                                }
                                .disabled(isTestingPrinter)
                            }
                        }

                        SiapFilledButton(
                            "Pengaturan Lengkap Printer",
                            icon: "printer.fill",
                            bg: colors.primaryAction,
                            fg: colors.onPrimaryAction
                        ) {
                            activeUserSheet = .printer
                        }
                    }
                    .padding(13)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // 5. PERANGKAT (Izin & Notifikasi + Diagnostik)
                    v2SectionHeader("PERANGKAT")
                    VStack(spacing: 0) {
                        v2MenuRow(
                            icon: notifManager.isNotificationEnabled ? "bell.badge.fill" : "bell.slash.fill",
                            iconColor: notifManager.isNotificationEnabled && notifManager.isSystemPermissionGranted ? SiapColors.brandAmber : colors.textHint,
                            title: "Notifikasi & Izin Perangkat",
                            subtitle: notifManager.isNotificationEnabled
                                ? "Aktif • Kamera, Lokasi, Galeri & Latar"
                                : "Notifikasi dibisukan • Kelola 5 izin perangkat",
                            badge: notifManager.permissionBadgeLabel
                        ) {
                            activeUserSheet = .permissions
                        }

                        HStack(spacing: 8) {
                            SiapOutlinedButton(
                                isCheckingNewDocs ? "Memeriksa..." : "Cek Dokumen",
                                icon: "arrow.triangle.2.circlepath",
                                color: colors.secondary
                            ) {
                                Task {
                                    isCheckingNewDocs = true
                                    defer { isCheckingNewDocs = false }
                                    _ = await app.checkNewDocsOnce(manual: true)
                                }
                            }
                            .disabled(isCheckingNewDocs)

                            SiapFilledButton(
                                isSendingTestNotif ? "Mengirim..." : "Tes Notifikasi",
                                icon: "bell.badge",
                                bg: colors.primaryAction,
                                fg: colors.onPrimaryAction,
                                isLoading: isSendingTestNotif
                            ) {
                                Task {
                                    isSendingTestNotif = true
                                    defer { isSendingTestNotif = false }
                                    let sent = await notifManager.sendTestNotification(samplePib: app.pibs.first)
                                    if sent {
                                        app.showToast("Notifikasi tes dikirim! Tahan banner untuk aksi Buka PIB / Hubungi PJ.")
                                    } else {
                                        app.showToast("Izin notifikasi belum diizinkan — buka Pengaturan iPhone")
                                        notifManager.openSystemNotificationSettings()
                                    }
                                }
                            }
                            .disabled(isSendingTestNotif)
                        }
                        .padding(.horizontal, 13)
                        .padding(.bottom, 12)

                        Divider().overlay(colors.divider).padding(.leading, 48)

                        // Diagnostik Koneksi
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                HStack(spacing: 10) {
                                    Image(systemName: "network")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(colors.primaryAction)
                                        .frame(width: 30, height: 30)
                                        .background(colors.primaryContainer)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    Text("Diagnostik Koneksi Server")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(colors.textPrimary)
                                }
                                Spacer()
                                Button {
                                    Task { await runDiagnostics() }
                                } label: {
                                    Text(isTestingDiag ? "Menguji..." : "Uji Server")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(colors.primaryContainer)
                                        .foregroundStyle(colors.onPrimaryContainer)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(isTestingDiag)
                            }

                            if !diagResults.isEmpty {
                                ForEach(diagResults, id: \.0) { name, ok, detail in
                                    HStack {
                                        Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                            .foregroundStyle(ok ? colors.success : colors.danger)
                                        Text(name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(colors.textPrimary)
                                        Spacer()
                                        Text(detail)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(colors.textSecondary)
                                    }
                                }
                            }
                        }
                        .padding(13)
                    }
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .task {
                        await notifManager.refreshSystemStatus()
                    }

                    // 6. LAINNYA (Versi & Update OTA, Yang Baru, Panduan, Cache, Tab Manual PIB)
                    v2SectionHeader("LAINNYA")
                    VStack(spacing: 0) {
                        v2MenuRow(
                            icon: "sparkles",
                            iconColor: SiapColors.brandAmber,
                            title: "Yang Baru di v2.0.0",
                            subtitle: "Daftar lengkap pembaruan antarmuka & fitur v2",
                            badge: "v2.0"
                        ) {
                            activeUserSheet = .whatsNew
                        }

                        Divider().overlay(colors.divider).padding(.leading, 48)

                        v2MenuRow(
                            icon: "book.pages.fill",
                            iconColor: colors.primaryAction,
                            title: "Panduan Awal SIAP NEO v2",
                            subtitle: "Putar ulang 8 slide pengenalan fitur v2.0",
                            badge: nil
                        ) {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                CoachMarkStore.shared.replayMigrationStory()
                            }
                        }

                        Divider().overlay(colors.divider).padding(.leading, 48)

                        v2MenuRow(
                            icon: "arrow.counterclockwise.circle.fill",
                            iconColor: colors.secondary,
                            title: "Ulangi Panduan Tab",
                            subtitle: "Tampilkan kembali petunjuk interaktif di tiap tab",
                            badge: nil
                        ) {
                            CoachMarkStore.shared.resetAllTabs()
                            app.showToast("Panduan tab direset — akan tampil saat berpindah tab")
                        }

                        Divider().overlay(colors.divider).padding(.leading, 48)

                        v2MenuRow(
                            icon: "externaldrive.fill",
                            iconColor: colors.primaryAction,
                            title: "Penyimpanan & Cache",
                            subtitle: offlineStore.items.isEmpty
                                ? "Kelola cache PDF dokumen & foto sementara"
                                : "\(offlineStore.items.count) foto offline tersimpan di perangkat",
                            badge: offlineStore.items.isEmpty ? nil : "\(offlineStore.items.count) Offline"
                        ) {
                            activeUserSheet = .storage
                        }

                        Divider().overlay(colors.divider).padding(.leading, 48)

                        Toggle(isOn: $uiPrefs.showManualPibTab) {
                            HStack(spacing: 10) {
                                Image(systemName: "doc.text.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(colors.textSecondary)
                                    .frame(width: 30, height: 30)
                                    .background(colors.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text("Tab Manual PIB")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(colors.textPrimary)
                                    Text("Tampilkan tab input PIB manual di bilah bawah")
                                        .font(.system(size: 11))
                                        .foregroundStyle(colors.textSecondary)
                                }
                            }
                        }
                        .tint(colors.primaryAction)
                        .padding(13)
                    }
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // 7. PEMBARUAN OTOMATIS (TrollStore 1-Tap OTA — iOS Native Exclusive)
                    v2SectionHeader("PEMBARUAN OTOMATIS (TROLLSTORE)")
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Versi Terpasang")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(colors.textPrimary)
                            Spacer()
                            Text("v\(app.currentAppVersion) (Build \(app.currentAppBuild))")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(colors.secondary)
                        }

                        HStack(spacing: 6) {
                            Image(systemName: app.isTrollStoreUrlSchemeReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(app.isTrollStoreUrlSchemeReady ? colors.success : colors.warningBoxText)
                            Text(app.isTrollStoreUrlSchemeReady
                                 ? "TrollStore 1-Tap Siap (URL Scheme Aktif)"
                                 : "Aktifkan URL Scheme di TrollStore → Settings untuk 1-Tap Update")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(app.isTrollStoreUrlSchemeReady ? colors.success : colors.warningBoxText)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(app.isTrollStoreUrlSchemeReady ? colors.success.opacity(0.14) : colors.warningBoxBg)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        Toggle(isOn: $app.autoCheckUpdates) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Cek Update Otomatis")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(colors.textPrimary)
                                Text(app.lastUpdateCheckText.isEmpty
                                     ? "Otomatis cek server update setiap buka aplikasi"
                                     : "Server update aktif • \(app.lastUpdateCheckText)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(colors.textHint)
                            }
                        }
                        .tint(colors.secondary)

                        HStack(spacing: 8) {
                            SiapOutlinedButton(
                                app.isCheckingUpdate ? "Memeriksa..." : "Cek Sekarang",
                                icon: "arrow.triangle.2.circlepath",
                                color: colors.secondary
                            ) {
                                Task { await app.checkForAppUpdate(silent: false, force: true) }
                            }
                            .disabled(app.isCheckingUpdate)

                            SiapFilledButton(
                                app.availableUpdate != nil ? "Update v\(app.availableUpdate!.remoteVersion)" : "Install Latest",
                                icon: "arrow.down.circle.fill",
                                bg: colors.primaryAction,
                                fg: colors.onPrimaryAction
                            ) {
                                if app.availableUpdate != nil {
                                    app.showUpdatePromptSheet = true
                                } else {
                                    let info = AppUpdateInfo(
                                        remoteVersion: app.currentAppVersion,
                                        remoteBuild: app.currentAppBuild,
                                        ipaDownloadUrl: "https://github.com/rianpermana7io/SiapNEO/releases/download/latest/SIAPNeo-iOS.ipa",
                                        ipaSizeBytes: 0,
                                        publishedAt: "",
                                        notes: "",
                                        mandatory: false
                                    )
                                    app.triggerTrollStoreUpdate(info)
                                }
                            }
                        }
                    }
                    .padding(13)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // Logout Button
                    SiapOutlinedButton(
                        "Keluar Akun SIAP NEO",
                        icon: "rectangle.portrait.and.arrow.right",
                        color: colors.danger,
                        bg: colors.danger.opacity(0.08)
                    ) {
                        showLogoutConfirm = true
                    }

                    Text("SIAP NEO v\(app.currentAppVersion) (Build \(app.currentAppBuild)) • KPU BC Tipe A Tanjung Priok")
                        .font(.system(size: 11))
                        .foregroundStyle(colors.textHint)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.bottom, 18)
                }
                .padding(.horizontal, 12)
            }
        }
        .background(colors.backdrop.ignoresSafeArea())
        .sheet(item: $activeUserSheet, onDismiss: {
            printerConfig = PrinterConnectionConfig.load()
        }) { sheet in
            switch sheet {
            case .printer:
                PrinterSettingsSheet(colors: colors)
                    .environmentObject(app)
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .ttdPpf:
                TtdPpfModalSheet(colors: colors) {
                    ttdCacheBust = UUID().uuidString
                }
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .waTemplates:
                WaTemplateEditorSheet(colors: colors)
                    .environmentObject(app)
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .permissions:
                SetupPhonePermissionsSheet(colors: colors)
                    .environmentObject(app)
                    .environmentObject(notifManager)
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .storage:
                StorageAndBackupSheet(colors: colors)
                    .environmentObject(app)
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .about:
                AboutSiapNeoV2Sheet(colors: colors)
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .whatsNew:
                WhatsNewV2Sheet(colors: colors)
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            }
        }
        .alert("Keluar Akun?", isPresented: $showLogoutConfirm) {
            Button("Batal", role: .cancel) {}
            Button("Keluar", role: .destructive) {
                dismiss()
                app.logout()
            }
        } message: {
            Text("Anda yakin ingin keluar dari akun SIAP NEO?")
        }
    }

    private func v2SectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .heavy))
            .tracking(0.8)
            .foregroundStyle(colors.textHint)
            .padding(.leading, 4)
            .padding(.top, 2)
    }

    private func v2MenuRow(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        badge: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(iconColor)
                    .frame(width: 30, height: 30)
                    .background(iconColor.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(colors.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(colors.primaryContainer)
                        .foregroundStyle(colors.onPrimaryContainer)
                        .clipShape(Capsule())
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(colors.textHint)
            }
            .padding(13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func pasteSmartPrinterAddress() {
        let clip = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clip.isEmpty else {
            app.showToast("Clipboard kosong — salin alamat SIAP Print dari PC terlebih dahulu")
            return
        }
        guard let parsed = PrinterConnectionConfig.parseSmartUrl(clip) else {
            app.showToast("Format alamat tidak dikenali: \(clip)")
            return
        }
        var updated = printerConfig
        switch parsed.mode {
        case .funnel:
            updated.funnelUrl = parsed.hostOrUrl
            updated.mode = .funnel
        case .tailscale:
            updated.tailscaleIp = parsed.hostOrUrl
            updated.port = parsed.port
            updated.mode = .tailscale
        case .lan:
            updated.lanIp = parsed.hostOrUrl
            updated.port = parsed.port
            updated.mode = .lan
        case .auto:
            break
        }
        updated.save()
        printerConfig = updated
        printerStatusText = "Alamat \(parsed.mode.label) terpasang: \(parsed.hostOrUrl)"
        printerStatusOk = true
        app.showToast("Alamat printer (\(parsed.mode.label)) tersimpan!")
        Task { await quickTestPrinter() }
    }

    private func quickTestPrinter() async {
        isTestingPrinter = true
        defer { isTestingPrinter = false }
        let candidates = printerConfig.candidateBaseUrls()
        guard !candidates.isEmpty else {
            printerStatusOk = false
            printerStatusText = "Alamat server printer belum diatur"
            return
        }
        for c in candidates {
            let probe = await SiapPrinterApiClient.shared.probeWithLatency(baseUrl: c.url)
            if probe.ok {
                printerStatusOk = true
                printerStatusText = "Terhubung via \(c.label) • \(probe.message)"
                return
            }
        }
        printerStatusOk = false
        printerStatusText = "Tidak dapat menjangkau server printer — periksa jaringan/PC"
    }

    private func runDiagnostics() async {
        isTestingDiag = true
        defer { isTestingDiag = false }
        let targets: [(String, String)] = [
            ("SIAP FB API", "https://bcpriok.net/siap/siapfb/"),
            ("SIAP 3.0", "https://bcpriok.net/siap3.0/auth/login"),
            ("TPS Graha", "http://103.130.242.88/tpft/MON_SIAP_PERIKSA/"),
            ("TPS NPCT1", "https://bos.multiterminal.co.id/tpk_ipc/cgis/application.php/display/list_antrian")
        ]
        var res: [(String, Bool, String)] = []
        for (name, url) in targets {
            let (ok, detail) = await SiapApiClient.shared.pingEndpoint(url)
            res.append((name, ok, detail))
        }
        diagResults = res
    }
}

// MARK: - TTD Pemeriksa (PPF) Modal Sheet (Matches Android UserScreenKt $showTtdModal)

struct TtdPpfModalSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let colors: SiapColors
    let onSaved: () -> Void

    @StateObject private var ttdStore = SignatureStrokeStore()
    @State private var isUploading = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("Goreskan tanda tangan pemeriksa di area putih di bawah ini:")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(colors.textSecondary)

                SignaturePadView(store: ttdStore)
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(colors.primaryAction.opacity(0.6), lineWidth: 1.5)
                    )

                HStack(spacing: 10) {
                    SiapOutlinedButton("Hapus", icon: "eraser.fill", color: colors.danger, bg: colors.danger.opacity(0.08)) {
                        ttdStore.clear()
                    }
                    .frame(width: 115)

                    SiapFilledButton(
                        isUploading ? "Mengunggah..." : "Simpan TTD PPF",
                        icon: "checkmark.circle.fill",
                        bg: colors.primaryAction,
                        fg: colors.onPrimaryAction,
                        isLoading: isUploading
                    ) {
                        Task { await uploadTtdPpf() }
                    }
                    .disabled(isUploading)
                }

                Spacer()
            }
            .padding(16)
            .background(colors.backdrop.ignoresSafeArea())
            .navigationTitle("Tanda Tangan Pemeriksa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }

    private func uploadTtdPpf() async {
        guard let nip = app.session?.nip, !nip.isEmpty else { return }
        guard !ttdStore.strokes.isEmpty else {
            app.showToast("Silakan tanda tangan terlebih dahulu")
            return
        }
        isUploading = true
        defer { isUploading = false }
        let fileName = "\(SiapCrypto.sanitizeToken(nip)).png"
        guard let pngData = ttdStore.renderImage().pngData() else { return }
        do {
            _ = try await SiapFtpClient.shared.upload(remoteDir: "ttd_ppf", remoteFilename: fileName, data: pngData)
            try await SiapApiClient.shared.insertTtdPpf(nip: nip)
            app.showToast("TTD Pemeriksa berhasil disimpan!")
            onSaved()
            dismiss()
        } catch {
            app.showToast("Gagal simpan TTD PPF: \(error.localizedDescription)")
        }
    }
}

// MARK: - Android-Style Auto-Update Prompt Sheet

struct UpdatePromptSheet: View {
    @EnvironmentObject var app: AppState
    let info: AppUpdateInfo
    let colors: SiapColors

    private var cleanChangelogLines: [String] {
        let raw = info.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            return ["Perbaikan performa, stabilitas, dan pembaruan fitur SIAP NEO iOS."]
        }
        return raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("VERSION=") }
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Header Hero Card
                    VStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(SiapColors.brandAmber.opacity(0.18))
                                .frame(width: 68, height: 68)
                            Image("SiapLogo")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 48, height: 48)
                        }

                        Text(info.mandatory ? "Pembaruan Wajib Tersedia" : "Pembaruan SIAP NEO Tersedia")
                            .font(.system(size: 18, weight: .heavy))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)

                        HStack(spacing: 8) {
                            Text("v\(app.currentAppVersion)")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.14))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())

                            Image(systemName: "arrow.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(SiapColors.brandAmber)

                            Text("v\(info.remoteVersion) (Build \(info.remoteBuild))")
                                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(SiapColors.brandAmber)
                                .foregroundStyle(Color(hex: 0x0B131D))
                                .clipShape(Capsule())
                        }

                        if !info.formattedSize.isEmpty {
                            Text("Ukuran paket IPA: \(info.formattedSize)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(SiapColors.hintOnNavy)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .padding(.horizontal, 16)
                    .background(SiapColors.light.headerGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    // TrollStore Status Pill
                    HStack(spacing: 8) {
                        Image(systemName: app.isTrollStoreUrlSchemeReady ? "bolt.shield.fill" : "info.circle.fill")
                            .foregroundStyle(app.isTrollStoreUrlSchemeReady ? colors.success : colors.warningBoxText)
                        Text(app.isTrollStoreUrlSchemeReady
                             ? "TrollStore URL Scheme aktif — ketuk tombol di bawah untuk unduh & pasang otomatis 1-tap."
                             : "Tips: Nyalakan TrollStore → Settings → URL Scheme Enabled agar update bisa langsung 1-tap tanpa Safari.")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(app.isTrollStoreUrlSchemeReady ? colors.success : colors.warningBoxText)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(app.isTrollStoreUrlSchemeReady ? colors.success.opacity(0.14) : colors.warningBoxBg)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // Apa yang Baru / Changelog
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Apa yang Baru")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(colors.textPrimary)

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(cleanChangelogLines.enumerated()), id: \.offset) { _, line in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(colors.secondary)
                                        .frame(width: 6, height: 6)
                                        .padding(.top, 6)
                                    Text(line.hasPrefix("- ") || line.hasPrefix("• ") ? String(line.dropFirst(2)) : line)
                                        .font(.system(size: 13))
                                        .foregroundStyle(colors.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // Action Buttons
                    VStack(spacing: 10) {
                        Button {
                            app.triggerTrollStoreUpdate(info)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.down.circle.fill")
                                Text("Perbarui Otomatis via TrollStore")
                            }
                            .font(.system(size: 14.5, weight: .heavy))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(SiapColors.brandAmber)
                            .foregroundStyle(Color(hex: 0x0B131D))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 10) {
                            SiapOutlinedButton("Unduh via Safari", icon: "safari", color: colors.secondary) {
                                app.openDirectIpaDownload(info)
                            }
                            if !info.mandatory {
                                SiapOutlinedButton("Nanti Saja", icon: "clock", color: colors.textHint) {
                                    app.dismissUpdatePrompt(snoozeBuild: true)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(colors.backdrop.ignoresSafeArea())
            .navigationTitle("Pembaruan SIAP NEO")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !info.mandatory {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Tutup") {
                            app.dismissUpdatePrompt(snoozeBuild: true)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - V2 Redist Sheet (Daftar Redist + Pinned Aju Dock + Preselection)

struct RedistSheetView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let colors: SiapColors

    @State private var showForm = false
    @State private var isLoading = false
    @State private var errorMsg: String?

    // Form state
    @State private var schema = RedistHoldFormSchema(
        clusters: RedistHoldFormSchema.defaultClusters,
        alasanOptions: RedistHoldFormSchema.defaultRedistAlasan
    )
    @State private var kodeTiket = ""
    @State private var selectedCluster = "GSRA"
    @State private var selectedAlasan = "Off"
    @State private var keterangan = ""
    @State private var pickedImage: UIImage?
    @State private var showCameraPicker = false
    @State private var showGalleryPicker = false
    @State private var isSubmitting = false
    @State private var formError: String?

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: showForm ? "Aju Permohonan Redist" : "Daftar Redistribusi",
                subtitle: showForm ? "Lengkapi detail permohonan" : "\(app.redistHistory.count) riwayat permohonan",
                colors: colors,
                onBack: {
                    if showForm {
                        withAnimation(.easeInOut(duration: 0.18)) { showForm = false }
                    } else {
                        dismiss()
                    }
                },
                trailing: {
                    if !showForm {
                        Button {
                            Task { await loadHistory() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(colors.textPrimary)
                                .frame(width: 32, height: 32)
                                .background(colors.surfaceElevated)
                                .overlay(Circle().stroke(colors.cardBorder, lineWidth: 1))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading)
                    }
                }
            )

            if showForm {
                redistFormContent
            } else {
                redistHistoryContent

                // V2 Pinned Bottom Action Dock
                VStack(spacing: 0) {
                    Divider().overlay(colors.divider)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { showForm = true }
                        Task { await loadSchema() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 15, weight: .bold))
                            Text("Aju Permohonan Redist")
                                .font(.system(size: 14, weight: .heavy))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(colors.primaryAction)
                        .foregroundStyle(colors.onPrimaryAction)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(colors.surface)
                }
            }
        }
        .background(colors.backdrop.ignoresSafeArea())
        .fullScreenCover(isPresented: $showCameraPicker) {
            ZStack {
                Color.black.ignoresSafeArea()
                ImagePicker(sourceType: .camera) { img in pickedImage = img }
                    .ignoresSafeArea()
            }
        }
        .sheet(isPresented: $showGalleryPicker) {
            ImagePicker(sourceType: .photoLibrary) { img in pickedImage = img }
        }
        .task {
            if let pre = app.preselectedRedistPib {
                kodeTiket = pre.kodeTiket
                showForm = true
                app.preselectedRedistPib = nil
            }
            if app.redistHistory.isEmpty {
                await loadHistory()
            }
            await loadSchema()
        }
    }

    private var redistHistoryContent: some View {
        ScrollView {
            LazyVStack(spacing: 9) {
                if isLoading {
                    ProgressView("Memuat riwayat Redist...")
                        .padding(.top, 40)
                } else if let err = errorMsg {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(colors.warning)
                        Text(err)
                            .font(.system(size: 13))
                            .foregroundStyle(colors.textSecondary)
                            .multilineTextAlignment(.center)
                        SiapFilledButton("Coba Lagi", icon: "arrow.clockwise", bg: colors.primaryAction, fg: colors.onPrimaryAction) {
                            Task { await loadHistory() }
                        }
                    }
                    .padding(24)
                } else if app.redistHistory.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.left.arrow.right.circle")
                            .font(.system(size: 36))
                            .foregroundStyle(colors.textHint)
                        Text("Belum ada riwayat permohonan Redist")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(colors.textSecondary)
                    }
                    .padding(.top, 56)
                } else {
                    ForEach(app.redistHistory) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .center) {
                                Text("PIB \(item.noPib.isEmpty ? "-" : item.noPib)")
                                    .font(.system(size: 14.5, weight: .heavy, design: .rounded))
                                    .foregroundStyle(colors.textPrimary)
                                Spacer()
                                redistStatusPill(item.status)
                            }
                            if !item.importir.isEmpty && item.importir != "-" {
                                Text(item.importir)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(colors.textSecondary)
                                    .lineLimit(2)
                            }
                            // V2 Compact TPS → Cluster Route Strip
                            if (!item.tps.isEmpty && item.tps != "-") || !item.cluster.isEmpty {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.triangle.swap")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(colors.secondary)
                                    Text(item.tps.isEmpty ? "-" : item.tps)
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(colors.textPrimary)
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(colors.textHint)
                                    Text(item.cluster.isEmpty ? "-" : item.cluster)
                                        .font(.system(size: 11.5, weight: .heavy))
                                        .foregroundStyle(colors.primaryAction)
                                    Spacer(minLength: 0)
                                    if !item.kodeTiket.isEmpty {
                                        Text(item.kodeTiket)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(colors.textHint)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            if !item.alasan.isEmpty {
                                Text("Alasan: \(item.alasan)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(colors.textPrimary)
                            }
                            if !item.tanggalPengajuan.isEmpty {
                                Text("Diajukan: \(item.tanggalPengajuan)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(colors.textHint)
                            }
                        }
                        .padding(12)
                        .background(colors.surface)
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                }
            }
            .padding(12)
        }
    }

    private var redistFormContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !app.pibs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pilih Cepat dari Daftar PIB Beranda")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(colors.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(app.pibs) { doc in
                                    let selected = kodeTiket == doc.kodeTiket
                                    Button {
                                        kodeTiket = doc.kodeTiket
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("PIB \(doc.noPib)")
                                                .font(.system(size: 12, weight: .bold))
                                            Text(doc.kodeTiket)
                                                .font(.system(size: 10, design: .monospaced))
                                                .opacity(0.8)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(selected ? SiapColors.brandAmber : colors.surfaceElevated)
                                        .foregroundStyle(selected ? Color(hex: 0x0B131D) : colors.textPrimary)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Kode Tiket *")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                    TextField("Masukkan Kode Tiket PIB", text: $kodeTiket)
                        .font(.system(size: 14, design: .monospaced))
                        .padding(11)
                        .background(colors.surface)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .autocorrectionDisabled()
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Cluster *")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                    Picker("Cluster", selection: $selectedCluster) {
                        ForEach(schema.clusters) { opt in
                            Text(opt.label).tag(opt.value)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Alasan Redist *")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                    Picker("Alasan", selection: $selectedAlasan) {
                        ForEach(schema.alasanOptions) { opt in
                            Text(opt.label).tag(opt.value)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Keterangan")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                    TextEditor(text: $keterangan)
                        .frame(minHeight: 80)
                        .padding(6)
                        .background(colors.surface)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Lampiran Foto Permohonan * (Wajib, maks 10 MB)")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)

                    if let img = pickedImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    HStack(spacing: 10) {
                        SiapOutlinedButton("Kamera", icon: "camera.fill", color: colors.secondary) {
                            Task { @MainActor in
                                if await CameraPermissionHelper.ensureCameraAccess() {
                                    showCameraPicker = true
                                } else {
                                    app.showToast("Izin kamera belum aktif — buka Pengaturan > SIAP NEO > Kamera")
                                }
                            }
                        }
                        SiapOutlinedButton("Galeri", icon: "photo.on.rectangle", color: SiapColors.brandAmber) {
                            showGalleryPicker = true
                        }
                    }
                }

                if let ferr = formError {
                    Text(ferr)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(colors.danger)
                }

                Button {
                    Task { await submitForm() }
                } label: {
                    HStack(spacing: 8) {
                        if isSubmitting { ProgressView().tint(Color(hex: 0x0B131D)) }
                        Text(isSubmitting ? "Mengirim..." : "Kirim Permohonan Redist")
                    }
                    .font(.system(size: 14.5, weight: .heavy))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(SiapColors.brandAmber)
                    .foregroundStyle(Color(hex: 0x0B131D))
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isSubmitting)
            }
            .padding(14)
        }
    }

    private func redistStatusPill(_ status: String) -> some View {
        let low = status.lowercased()
        let tint: Color = (low.contains("setuju") || low.contains("approve") || low.contains("selesai"))
            ? colors.success
            : ((low.contains("tolak") || low.contains("reject")) ? colors.danger : SiapColors.brandAmber)
        return Text(status.isEmpty ? "PROSES" : status.uppercased())
            .font(.system(size: 10.5, weight: .bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.16))
            .foregroundStyle(tint)
            .clipShape(Capsule())
    }

    private func loadHistory() async {
        guard let sess = app.session else { return }
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }
        do {
            app.redistHistory = try await SiapApiClient.shared.fetchRedistHistory(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail
            )
        } catch {
            errorMsg = error.localizedDescription
        }
    }

    private func loadSchema() async {
        guard let sess = app.session else { return }
        let loaded = await SiapApiClient.shared.loadRedistFormSchema(
            username: sess.username,
            password: sess.password,
            fallbackEmail: sess.usernameEmail
        )
        schema = loaded
        if !loaded.clusters.contains(where: { $0.value == selectedCluster }), let first = loaded.clusters.first {
            selectedCluster = first.value
        }
        if !loaded.alasanOptions.contains(where: { $0.value == selectedAlasan }), let first = loaded.alasanOptions.first {
            selectedAlasan = first.value
        }
        if kodeTiket.isEmpty, let firstPib = app.pibs.first {
            kodeTiket = firstPib.kodeTiket
        }
    }

    private func submitForm() async {
        guard let sess = app.session else { return }
        let tiket = kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tiket.isEmpty else {
            formError = "Kode Tiket wajib diisi."
            return
        }
        guard let img = pickedImage, let jpgData = img.jpegData(compressionQuality: 0.82) else {
            formError = "Lampiran foto permohonan Redist wajib dipilih."
            return
        }
        isSubmitting = true
        formError = nil
        defer { isSubmitting = false }
        do {
            let msg = try await SiapApiClient.shared.submitRedist(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                kodeTiket: tiket,
                cluster: selectedCluster,
                alasan: selectedAlasan,
                keterangan: keterangan,
                imageData: jpgData,
                filename: "redist_\(SiapCrypto.sanitizeToken(tiket)).jpg"
            )
            app.showToast(msg)
            pickedImage = nil
            keterangan = ""
            showForm = false
            await loadHistory()
        } catch {
            formError = error.localizedDescription
        }
    }
}

// MARK: - V2 Hold Sheet (Daftar Hold + Pinned Aju Dock + Expandable Keterangan)

struct HoldSheetView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let colors: SiapColors

    @State private var showForm = false
    @State private var isLoading = false
    @State private var errorMsg: String?

    // Form state
    @State private var schema = RedistHoldFormSchema(
        clusters: RedistHoldFormSchema.defaultClusters,
        alasanOptions: RedistHoldFormSchema.defaultHoldAlasan
    )
    @State private var selectedCluster = "GSRA"
    @State private var selectedAlasan = "Off"
    @State private var tanggalDate = Date()
    @State private var waktuMulaiDate: Date = {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = 8
        comps.minute = 0
        return Calendar.current.date(from: comps) ?? Date()
    }()
    @State private var waktuSelesaiDate: Date = {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = 17
        comps.minute = 0
        return Calendar.current.date(from: comps) ?? Date()
    }()
    @State private var keterangan = ""
    @State private var isKeteranganExpanded = false
    @State private var isSubmitting = false
    @State private var formError: String?

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: showForm ? "Aju Permohonan Hold" : "Daftar Hold / Izin",
                subtitle: showForm ? "Lengkapi jadwal & keterangan hold" : "\(app.holdHistory.count) riwayat permohonan",
                colors: colors,
                onBack: {
                    if showForm {
                        withAnimation(.easeInOut(duration: 0.18)) { showForm = false }
                    } else {
                        dismiss()
                    }
                },
                trailing: {
                    if !showForm {
                        Button {
                            Task { await loadHistory() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(colors.textPrimary)
                                .frame(width: 32, height: 32)
                                .background(colors.surfaceElevated)
                                .overlay(Circle().stroke(colors.cardBorder, lineWidth: 1))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading)
                    }
                }
            )

            if showForm {
                holdFormContent
            } else {
                holdHistoryContent

                // V2 Pinned Bottom Action Dock
                VStack(spacing: 0) {
                    Divider().overlay(colors.divider)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { showForm = true }
                        Task { await loadSchema() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 15, weight: .bold))
                            Text("Aju Permohonan Hold")
                                .font(.system(size: 14, weight: .heavy))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(SiapColors.brandAmber)
                        .foregroundStyle(Color(hex: 0x0B131D))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(colors.surface)
                }
            }
        }
        .background(colors.backdrop.ignoresSafeArea())
        .task {
            if app.holdHistory.isEmpty {
                await loadHistory()
            }
            await loadSchema()
        }
    }

    private var holdHistoryContent: some View {
        ScrollView {
            LazyVStack(spacing: 9) {
                if isLoading {
                    ProgressView("Memuat riwayat Hold...")
                        .padding(.top, 40)
                } else if let err = errorMsg {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(colors.warning)
                        Text(err)
                            .font(.system(size: 13))
                            .foregroundStyle(colors.textSecondary)
                            .multilineTextAlignment(.center)
                        SiapFilledButton("Coba Lagi", icon: "arrow.clockwise", bg: colors.primaryAction, fg: colors.onPrimaryAction) {
                            Task { await loadHistory() }
                        }
                    }
                    .padding(24)
                } else if app.holdHistory.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "pause.circle")
                            .font(.system(size: 36))
                            .foregroundStyle(colors.textHint)
                        Text("Belum ada riwayat permohonan Hold")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(colors.textSecondary)
                    }
                    .padding(.top, 56)
                } else {
                    ForEach(app.holdHistory) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.alasan.isEmpty ? "Permohonan Hold" : item.alasan)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(colors.textPrimary)
                                    .lineLimit(2)
                                Spacer()
                                holdStatusPill(item.status)
                            }
                            HStack(spacing: 8) {
                                if !item.cluster.isEmpty {
                                    Text("Cluster \(item.cluster)")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(colors.primaryAction)
                                }
                                if !item.tanggalPengajuan.isEmpty {
                                    Text("• \(item.tanggalPengajuan)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(colors.textHint)
                                }
                            }
                            HStack(spacing: 6) {
                                Image(systemName: "clock.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(colors.secondary)
                                Text("\(item.waktuMulai) — \(item.waktuSelesai)")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(colors.textSecondary)
                            }
                        }
                        .padding(12)
                        .background(colors.surface)
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                }
            }
            .padding(12)
        }
    }

    private var holdFormContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Cluster *")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                    Picker("Cluster", selection: $selectedCluster) {
                        ForEach(schema.clusters) { opt in
                            Text(opt.label).tag(opt.value)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Alasan Hold *")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                    Picker("Alasan", selection: $selectedAlasan) {
                        ForEach(schema.alasanOptions) { opt in
                            Text(opt.label).tag(opt.value)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 10) {
                    DatePicker("Tanggal Hold", selection: $tanggalDate, displayedComponents: .date)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(colors.textPrimary)

                    HStack(spacing: 12) {
                        DatePicker("Mulai", selection: $waktuMulaiDate, displayedComponents: .hourAndMinute)
                            .font(.system(size: 13, weight: .semibold))
                        DatePicker("Selesai", selection: $waktuSelesaiDate, displayedComponents: .hourAndMinute)
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .padding(12)
                .background(colors.surface)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                if !app.pibs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sisipkan PIB Tanggungan ke Keterangan (Opsional)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(colors.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(app.pibs) { doc in
                                    Button {
                                        let snippet = "PIB \(doc.noPib) (\(doc.kodeTps))"
                                        if keterangan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                            keterangan = snippet
                                        } else if !keterangan.contains(doc.noPib) {
                                            keterangan += ", \(snippet)"
                                        }
                                    } label: {
                                        Text("+ PIB \(doc.noPib)")
                                            .font(.system(size: 11.5, weight: .bold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(colors.primaryContainer)
                                            .foregroundStyle(colors.onPrimaryContainer)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Keterangan *")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(colors.textPrimary)
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                isKeteranganExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isKeteranganExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .bold))
                                Text(isKeteranganExpanded ? "Tinggi Standar" : "Perluas Kotak")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(colors.primaryContainer)
                            .foregroundStyle(colors.onPrimaryContainer)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    TextEditor(text: $keterangan)
                        .frame(minHeight: isKeteranganExpanded ? 210 : 90)
                        .padding(6)
                        .background(colors.surface)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let ferr = formError {
                    Text(ferr)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(colors.danger)
                }

                Button {
                    Task { await submitForm() }
                } label: {
                    HStack(spacing: 8) {
                        if isSubmitting { ProgressView().tint(Color(hex: 0x0B131D)) }
                        Text(isSubmitting ? "Mengirim..." : "Kirim Permohonan Hold")
                    }
                    .font(.system(size: 14.5, weight: .heavy))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(SiapColors.brandSky)
                    .foregroundStyle(Color(hex: 0x0B131D))
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isSubmitting)
            }
            .padding(14)
        }
    }

    private func holdStatusPill(_ status: String) -> some View {
        let low = status.lowercased()
        let tint: Color = (low.contains("setuju") || low.contains("approve") || low.contains("selesai"))
            ? colors.success
            : ((low.contains("tolak") || low.contains("reject")) ? colors.danger : SiapColors.brandSky)
        return Text(status.isEmpty ? "PROSES" : status.uppercased())
            .font(.system(size: 10.5, weight: .bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.16))
            .foregroundStyle(tint)
            .clipShape(Capsule())
    }

    private func loadHistory() async {
        guard let sess = app.session else { return }
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }
        do {
            app.holdHistory = try await SiapApiClient.shared.fetchHoldHistory(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail
            )
        } catch {
            errorMsg = error.localizedDescription
        }
    }

    private func loadSchema() async {
        guard let sess = app.session else { return }
        let loaded = await SiapApiClient.shared.loadHoldFormSchema(
            username: sess.username,
            password: sess.password,
            fallbackEmail: sess.usernameEmail
        )
        schema = loaded
        if !loaded.clusters.contains(where: { $0.value == selectedCluster }), let first = loaded.clusters.first {
            selectedCluster = first.value
        }
        if !loaded.alasanOptions.contains(where: { $0.value == selectedAlasan }), let first = loaded.alasanOptions.first {
            selectedAlasan = first.value
        }
    }

    private func submitForm() async {
        guard let sess = app.session else { return }
        let ket = keterangan.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ket.isEmpty else {
            formError = "Keterangan permohonan Hold wajib diisi."
            return
        }
        let tglStr = SiapCrypto.wibFormatter("yyyy-MM-dd").string(from: tanggalDate)
        let mulaiStr = SiapCrypto.wibFormatter("HH:mm").string(from: waktuMulaiDate)
        let selesaiStr = SiapCrypto.wibFormatter("HH:mm").string(from: waktuSelesaiDate)
        isSubmitting = true
        formError = nil
        defer { isSubmitting = false }
        do {
            let msg = try await SiapApiClient.shared.submitHold(
                username: sess.username,
                password: sess.password,
                fallbackEmail: sess.usernameEmail,
                cluster: selectedCluster,
                alasan: selectedAlasan,
                keterangan: ket,
                tanggal: tglStr,
                wkMulai: mulaiStr,
                wkSelesai: selesaiStr
            )
            app.showToast(msg)
            keterangan = ""
            showForm = false
            await loadHistory()
        } catch {
            formError = error.localizedDescription
        }
    }
}
