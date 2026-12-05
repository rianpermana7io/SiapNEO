import SwiftUI
import UIKit
import UserNotifications

final class SiapAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = SiapNotificationManager.shared
        SiapFontRegistry.registerAllBundledFontsIfNeeded()
        SiapNotificationManager.shared.registerCategories()
        SiapNotificationManager.shared.registerBackgroundTasks()
        application.setMinimumBackgroundFetchInterval(UIApplication.backgroundFetchIntervalMinimum)
        return true
    }

    func application(
        _ application: UIApplication,
        performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            let result = await SiapNotificationManager.shared.performBackgroundCheck()
            if !result.success {
                completionHandler(.failed)
            } else if result.foundNew > 0 {
                completionHandler(.newData)
            } else {
                completionHandler(.noData)
            }
        }
    }
}

/// Exact 6-destination v2.0.0 bottom navigation (Matches Android V2NavDestination)
enum SiapBottomTab: String, CaseIterable, Identifiable {
    case beranda = "Beranda"
    case daftarIp = "Daftar IP"
    case browse = "Browse"
    case graha = "Graha"
    case npct = "NPCT"
    case tpsl = "TPSL"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .beranda: return "house.fill"
        case .daftarIp: return "list.bullet.rectangle.fill"
        case .browse: return "magnifyingglass"
        case .graha: return "ferry.fill"
        case .npct: return "building.2.fill"
        case .tpsl: return "mappin.and.ellipse"
        }
    }

    var topBarTitle: String {
        switch self {
        case .beranda: return "Beranda"
        case .daftarIp: return "Daftar IP"
        case .browse: return "Browse"
        case .graha: return "Monitoring Graha"
        case .npct: return "Monitoring NPCT"
        case .tpsl: return "Monitoring TPSL"
        }
    }
}

struct DokapTarget: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let url: URL
}

struct GalleryContext: Equatable {
    let pib: PibDocument
    let nokon: String
    let isLcl: Bool
    let containerItem: ContainerItem?
    let allContainers: [ContainerItem]
}

@main
struct SIAPNeoApp: App {
    @UIApplicationDelegateAdaptor(SiapAppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()
    @StateObject private var notifManager = SiapNotificationManager.shared
    @ObservedObject private var fontStore = SiapFontStore.shared

    var body: some Scene {
        WindowGroup {
            SiapRootContainer()
                .environmentObject(appState)
                .environmentObject(notifManager)
                .preferredColorScheme(appState.themeMode.preferredColorScheme)
                .applySiapFontSettings(fontStore.settings)
        }
    }
}

struct SiapRootContainer: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var notifManager: SiapNotificationManager
    @ObservedObject private var coachStore = CoachMarkStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var showSplash = true

    private var colors: SiapColors { SiapColors.forScheme(colorScheme) }

    var body: some View {
        ZStack(alignment: .top) {
            colors.canvas.ignoresSafeArea()

            if showSplash {
                SplashGateView(colors: colors)
                    .transition(.opacity)
                    .zIndex(250)
            } else if app.session != nil {
                SiapMainShell(colors: colors)
            } else {
                LoginView(colors: colors)
            }

            if !showSplash && app.session != nil && coachStore.activeTour != nil {
                V2CoachMarkOverlay(store: coachStore, colors: colors)
                    .zIndex(180)
            }

            if let loadingMsg = app.globalLoadingMessage {
                ZStack {
                    Color.black.opacity(0.42).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(colors.headerOnBrandAccent)
                            .scaleEffect(1.15)
                        Text(loadingMsg)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 18)
                    .background(colors.headerBrandStart.opacity(0.96))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(colors.headerOnBrandAccent.opacity(0.45), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .shadow(color: Color.black.opacity(0.35), radius: 14, y: 6)
                    .padding(.horizontal, 36)
                }
                .zIndex(190)
            }

            if let msg = app.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(colors.headerOnBrandAccent)
                    Text(msg)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(colors.headerBrandStart.opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(colors.headerOnBrandAccent.opacity(0.45), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: Color.black.opacity(0.35), radius: 10, y: 5)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(220)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: app.toastMessage)
        .animation(.easeInOut(duration: 0.25), value: showSplash)
        .fullScreenCover(isPresented: $coachStore.showMigrationStory) {
            MigrationStoryView(colors: colors) {
                coachStore.markMigrationStoryShown()
                if app.session != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        coachStore.startTourIfUnseen(.beranda)
                    }
                }
            }
        }
        .sheet(isPresented: $app.showUpdatePromptSheet) {
            if let upd = app.availableUpdate {
                UpdatePromptSheet(info: upd, colors: colors)
                    .environmentObject(app)
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            }
        }
        .task {
            app.locationManager.request()
            try? await Task.sleep(nanoseconds: 650_000_000)
            withAnimation { showSplash = false }

            await notifManager.refreshSystemStatus()
            await notifManager.clearBadge()
            if app.session != nil {
                coachStore.triggerMigrationStoryIfFirstRun()
                if !coachStore.showMigrationStory {
                    app.triggerWhatsNewIfNeeded()
                }
                await notifManager.requestPermissionOnLaunchIfNeeded()
                app.startForegroundDocPolling()
                notifManager.scheduleBackgroundRefresh()
                if let pending = notifManager.pendingOpenRequest {
                    notifManager.pendingOpenRequest = nil
                    app.handleNotificationOpen(pending)
                }
            }
            await app.checkForAppUpdate(silent: true, force: true)
        }
        .onChange(of: scenePhase) { newPhase in
            switch newPhase {
            case .active:
                Task {
                    await notifManager.clearBadge()
                    await notifManager.refreshSystemStatus()
                    if app.session != nil {
                        app.startForegroundDocPolling()
                        notifManager.scheduleBackgroundRefresh()
                    }
                    await app.checkForAppUpdate(silent: true, force: false)
                }
            case .background:
                app.stopForegroundDocPolling()
                notifManager.scheduleBackgroundRefresh()
            default:
                break
            }
        }
        .onChange(of: app.session) { newSession in
            if newSession != nil {
                coachStore.triggerMigrationStoryIfFirstRun()
                Task {
                    await notifManager.requestPermissionOnLaunchIfNeeded()
                    app.startForegroundDocPolling()
                    notifManager.scheduleBackgroundRefresh()
                    if let pending = notifManager.pendingOpenRequest {
                        notifManager.pendingOpenRequest = nil
                        app.handleNotificationOpen(pending)
                    }
                }
            } else {
                app.stopForegroundDocPolling()
            }
        }
        .onChange(of: notifManager.pendingOpenRequest) { newReq in
            if let req = newReq, app.session != nil {
                notifManager.pendingOpenRequest = nil
                app.handleNotificationOpen(req)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .siapBackgroundDocsFetched)) { note in
            if let fetched = note.object as? [PibDocument] {
                app.applyBackgroundFetchedPibs(fetched)
            }
        }
    }
}

struct SiapMainShell: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var uiPrefs = SiapV2UiPrefs.shared
    let colors: SiapColors

    private var isInSubView: Bool {
        app.activeDokap != nil
            || app.activeUploadContext != nil
            || app.activeGalleryContext != nil
            || app.selectedPib != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            SiapTopAppBar(colors: colors)

            // Collapsible Rincian Dropdown directly below Top App Bar (Matches Android v2 Header Rincian)
            if app.isHeaderRincianExpanded {
                if let gal = app.activeGalleryContext, let cItem = gal.containerItem {
                    ContainerRincianDropdownPanel(container: cItem, colors: colors)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if let pib = app.activeGalleryContext?.pib ?? app.selectedPib {
                    PibRincianDropdownPanel(
                        pib: pib,
                        containerCount: app.selectedPibContainerCount,
                        colors: colors,
                        onCopyTicket: {
                            let tk = SiapV2BerandaFilter.cleanServerField(pib.kodeTiket, default: "")
                            if tk.isEmpty {
                                app.showToast("Nomor Tiket belum tersedia")
                            } else {
                                UIPasteboard.general.string = tk
                                app.showToast("Nomor Tiket disalin: \(tk)")
                            }
                        },
                        onOpenTpsMap: { kode in
                            app.isHeaderRincianExpanded = false
                            app.openPortMap(focusTps: kode)
                        }
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }

            if let upd = app.availableUpdate {
                HStack(spacing: 8) {
                    Button {
                        app.showUpdatePromptSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(colors.headerOnBrandAccent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Update SIAP NEO v\(upd.remoteVersion) tersedia!")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Tap untuk lihat changelog • Pasang 1-tap via TrollStore")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(colors.headerOnBrandMuted)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button {
                        app.triggerTrollStoreUpdate(upd)
                    } label: {
                        Text("Update")
                            .font(.system(size: 11.5, weight: .heavy))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(colors.headerOnBrandAccent)
                            .foregroundStyle(Color(hex: 0x0B1622))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        app.dismissUpdatePrompt(snoozeBuild: true)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(colors.headerOnBrandMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(colors.commandBarBg)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(colors.headerOnBrandAccent.opacity(0.45)).frame(height: 1)
                }
            }

            ZStack {
                colors.canvas.ignoresSafeArea(edges: .bottom)

                if let dokap = app.activeDokap {
                    DokapViewerPanel(target: dokap, colors: colors)
                        .transition(.opacity)
                } else if let uploadCtx = app.activeUploadContext {
                    SlotFoto2x3UploadView(
                        pib: uploadCtx.pib,
                        nokon: uploadCtx.nokon,
                        isLcl: uploadCtx.pib.isLclDefault || uploadCtx.nokon.uppercased() == "LCL",
                        colors: colors
                    ) {
                        app.activeUploadContext = nil
                    }
                    .transition(.move(edge: .trailing))
                } else if let galCtx = app.activeGalleryContext {
                    ContainerGaleriTerpisahView(
                        pib: galCtx.pib,
                        nokon: galCtx.nokon,
                        isLcl: galCtx.isLcl,
                        containerItem: galCtx.containerItem,
                        allContainers: galCtx.allContainers,
                        colors: colors
                    ) {
                        app.isHeaderRincianExpanded = false
                        app.openUpload(pib: galCtx.pib, nokon: galCtx.nokon, containers: galCtx.allContainers)
                    }
                    .transition(.move(edge: .trailing))
                } else if let pib = app.selectedPib {
                    HeaderPibFclPanel(pib: pib, colors: colors)
                        .transition(.move(edge: .trailing))
                } else {
                    Group {
                        switch app.activeTab {
                        case .beranda:
                            HomeDashboardView(colors: colors)
                        case .daftarIp:
                            LorongTabView(colors: colors)
                        case .browse:
                            BrowseTabView(colors: colors)
                        case .graha:
                            TpsTabView(colors: colors, forcedSource: .graha)
                        case .npct:
                            TpsTabView(colors: colors, forcedSource: .npct)
                        case .tpsl:
                            TpsTabView(colors: colors, forcedSource: .tpsl)
                        }
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 36)
                            .onEnded { val in
                                // Root-tab horizontal swipe (Matches Android TabSlideTransition)
                                guard abs(val.translation.width) > 95,
                                      abs(val.translation.width) > abs(val.translation.height) * 1.6,
                                      app.activeTab != .daftarIp else { return }
                                let all = SiapBottomTab.allCases
                                guard let idx = all.firstIndex(of: app.activeTab) else { return }
                                if val.translation.width < -95, idx + 1 < all.count {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        app.selectRootTab(all[idx + 1])
                                    }
                                } else if val.translation.width > 95, idx > 0 {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        app.selectRootTab(all[idx - 1])
                                    }
                                }
                            }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !isInSubView {
                SiapBottomNavBar(colors: colors)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: app.selectedPib?.id)
        .animation(.easeInOut(duration: 0.18), value: app.activeGalleryContext?.nokon)
        .animation(.easeInOut(duration: 0.18), value: app.activeUploadContext?.nokon)
        .animation(.easeInOut(duration: 0.18), value: app.activeDokap?.id)
        .animation(.easeInOut(duration: 0.16), value: app.isHeaderRincianExpanded)
        .fullScreenCover(isPresented: $app.showAkunSheet) {
            UserTabView(colors: colors)
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
        }
        .sheet(isPresented: $app.showManualSheet) {
            ManualPibSheet(colors: colors)
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
        }
        .sheet(item: $app.barconSheetTarget) { target in
            AjuBarconFormSheet(target: target, colors: colors)
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
        }
        .sheet(isPresented: $app.showRedistSheet) {
            RedistSheetView(colors: colors)
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
        }
        .sheet(isPresented: $app.showHoldSheet) {
            HoldSheetView(colors: colors)
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
        }
        .fullScreenCover(item: $app.bapFormState) { _ in
            BapFormScreenView(colors: colors)
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
        }
        .fullScreenCover(isPresented: $app.showPortMap) {
            PortMapScreenView(initialFocusTpsCode: app.portMapFocusTpsCode, colors: colors)
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
                .applySiapFontSettings(SiapFontStore.shared.settings)
        }
        .fullScreenCover(isPresented: $app.showFontSettingsDirect) {
            FontSettingsScreenView(colors: colors)
                .environmentObject(app)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
        }
        .sheet(isPresented: $app.showAutoWhatsNewSheet) {
            WhatsNewV2Sheet(
                colors: colors,
                onOpenPortMap: {
                    app.showAutoWhatsNewSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        app.openPortMap(focusTps: nil)
                    }
                },
                onOpenFontSettings: {
                    app.showAutoWhatsNewSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        app.showFontSettingsDirect = true
                    }
                }
            )
            .preferredColorScheme(app.themeMode.preferredColorScheme)
            .applySiapFontSettings(SiapFontStore.shared.settings)
        }
    }
}

// MARK: - V2 Flat Tonal Top App Bar (Exact Port of Android v2.0.0 HomeTopBar)

struct SiapTopAppBar: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var loc = AppLocationProxy.shared
    let colors: SiapColors

    private var isSubView: Bool {
        app.activeDokap != nil
            || app.activeUploadContext != nil
            || app.activeGalleryContext != nil
            || app.selectedPib != nil
    }

    private var supportsRincianToggle: Bool {
        app.activeDokap == nil
            && app.activeUploadContext == nil
            && (app.activeGalleryContext != nil || app.selectedPib != nil)
    }

    private var titleText: String {
        if let dokap = app.activeDokap {
            return dokap.title
        }
        if let up = app.activeUploadContext {
            return up.pib.isLclDefault ? "PIB \(up.pib.noPib)" : up.nokon
        }
        if let gal = app.activeGalleryContext {
            return gal.isLcl ? "Galeri LCL • PIB \(gal.pib.noPib)" : gal.nokon
        }
        if let pib = app.selectedPib {
            return "PIB \(pib.noPib)"
        }
        return app.activeTab.topBarTitle
    }

    private var subtitleText: String? {
        if let up = app.activeUploadContext {
            return "PIB \(up.pib.noPib) • \(up.pib.importir)"
        }
        if let gal = app.activeGalleryContext {
            return "PIB \(gal.pib.noPib) • \(gal.pib.importir)"
        }
        if let pib = app.selectedPib {
            return pib.importir
        }
        return nil
    }

    var body: some View {
        HStack(spacing: 9) {
            if isSubView {
                Button {
                    if app.isHeaderRincianExpanded {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            app.isHeaderRincianExpanded = false
                        }
                    } else {
                        app.navigateBack()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(colors.headerOnSurface)
                        .frame(width: 36, height: 36)
                        .background(colors.surfaceContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Image("SiapLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(colors.secondary.opacity(0.45), lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(titleText)
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                        .foregroundStyle(colors.headerOnSurface)
                        .lineLimit(1)

                    if let gal = app.activeGalleryContext, !gal.isLcl {
                        if let sz = gal.containerItem?.ukuranContainer, !sz.isEmpty && sz != "-" {
                            Text("\(sz)ft")
                                .font(.system(size: 9.5, weight: .heavy))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(colors.accentContainer)
                                .foregroundStyle(colors.onAccentContainer)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }

                if let sub = subtitleText, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(colors.inkMuted)
                        .lineLimit(1)
                } else {
                    SiapLiveClockText(foreground: colors.inkMuted)
                }
            }

            Spacer(minLength: 4)

            if supportsRincianToggle {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        app.isHeaderRincianExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Rincian")
                            .font(.system(size: 12, weight: .bold))
                        Image(systemName: app.isHeaderRincianExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(app.isHeaderRincianExpanded ? colors.secondary : colors.accentContainer)
                    .foregroundStyle(app.isHeaderRincianExpanded ? colors.onSecondary : colors.onAccentContainer)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            } else if !isSubView {
                // V2.1.1 Port Map Button directly in Top Bar (Matches Android HomeTopBar)
                Button {
                    app.openPortMap(focusTps: nil)
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "map.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text("Peta")
                            .font(.system(size: 11, weight: .heavy))
                    }
                    .padding(.horizontal, 8.5)
                    .frame(height: 30)
                    .background(colors.accentContainer)
                    .foregroundStyle(colors.onAccentContainer)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Peta Pelabuhan dan Cuaca Tanjung Priok")

                // GPS Pill (Matches Android v2 HomeTopBar)
                Button {
                    app.locationManager.request()
                    app.showToast(app.locationManager.hasLiveFix
                                  ? "GPS aktif: \(app.locationManager.coordinateText)"
                                  : "Mencari sinyal GPS...")
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(app.locationManager.hasLiveFix ? "GPS" : "GPS?")
                            .font(.system(size: 10.5, weight: .heavy))
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 28)
                    .background(app.locationManager.hasLiveFix ? colors.statusProsesBg : colors.statusPendingBg)
                    .foregroundStyle(app.locationManager.hasLiveFix ? colors.statusProsesFg : colors.statusPendingFg)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                // Theme Toggle Circle
                Button {
                    app.themeMode = colors.isDark ? .light : .dark
                } label: {
                    Image(systemName: colors.isDark ? "sun.max.fill" : "moon.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(colors.headerOnSurface)
                        .frame(width: 34, height: 34)
                        .background(colors.surfaceContainer)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                // Profile Avatar -> Opens Pengaturan Akun v2
                Button {
                    app.showAkunSheet = true
                } label: {
                    SiapUserAvatarBadge(session: app.session, size: 36, ringColor: colors.secondary)
                }
                .buttonStyle(.plain)
            }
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

final class AppLocationProxy: ObservableObject {
    static let shared = AppLocationProxy()
}

struct SiapUserAvatarBadge: View {
    let session: UserSession?
    let size: CGFloat
    var ringColor: Color = SiapColors.brandTealSecondary

    private var initials: String {
        let name = session?.displayName ?? "SN"
        let words = name.split(separator: " ").prefix(2)
        let res = words.compactMap { $0.first.map(String.init) }.joined().uppercased()
        return res.isEmpty ? "SN" : res
    }

    var body: some View {
        ZStack {
            if let urlStr = session?.photoUrl, urlStr.hasPrefix("http"), let url = URL(string: urlStr) {
                AsyncImage(url: url) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFill()
                    } else {
                        Text(initials)
                            .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }
            } else {
                Text(initials)
                    .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .background(SiapColors.brandNavy)
        .clipShape(Circle())
        .overlay(Circle().stroke(ringColor, lineWidth: 2))
    }
}

// MARK: - V2 Ultra-Slim 6-Tab Bottom Nav Bar with Double-Tap Quick Mode Switch (Exact Port of V2UltraSlimBottomNav)

struct SiapBottomNavBar: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var uiPrefs = SiapV2UiPrefs.shared
    let colors: SiapColors

    @State private var lastTapTab: SiapBottomTab?
    @State private var lastTapTime: Date = .distantPast

    var body: some View {
        HStack(spacing: 1) {
            ForEach(SiapBottomTab.allCases) { tab in
                let isSelected = app.activeTab == tab
                Button {
                    handleTabTap(tab)
                } label: {
                    VStack(spacing: 2.5) {
                        ZStack {
                            if isSelected {
                                Capsule()
                                    .fill(colors.accentContainer)
                                    .frame(width: 40, height: 24)
                            }
                            Image(systemName: tab.icon)
                                .font(.system(size: 15, weight: isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? colors.onAccentContainer : colors.inkMuted)
                        }
                        .frame(height: 24)

                        Text(tab.rawValue)
                            .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? colors.secondary : colors.inkMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
            }

            if uiPrefs.showManualPibTab {
                Button {
                    app.showManualSheet = true
                } label: {
                    VStack(spacing: 2.5) {
                        Image(systemName: "plus.square.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(colors.secondary)
                            .frame(height: 24)
                        Text("PIB")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(colors.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .padding(.bottom, 3)
        .frame(minHeight: V2ComponentTokens.ultraSlimBottomNavHeight)
        .background(colors.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            Rectangle().fill(colors.border).frame(height: 1)
        }
    }

    private func handleTabTap(_ tab: SiapBottomTab) {
        let now = Date()
        if app.activeTab == tab, lastTapTab == tab, now.timeIntervalSince(lastTapTime) <= 0.65 {
            // Exact Android v2 650ms double-tap quick toggle with haptic!
            lastTapTime = .distantPast
            if tab == .beranda {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                uiPrefs.homeLayoutIsList.toggle()
                app.showToast(uiPrefs.homeLayoutIsList ? "Beranda: Mode Daftar Ringkas" : "Beranda: Mode Grid 2 Kolom")
                return
            } else if tab == .daftarIp {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                uiPrefs.assignedIpCompactDensity.toggle()
                app.showToast(uiPrefs.assignedIpCompactDensity ? "Daftar IP: Mode Sempit" : "Daftar IP: Mode Luas")
                return
            }
        }
        lastTapTab = tab
        lastTapTime = now
        app.selectRootTab(tab)
    }
}
