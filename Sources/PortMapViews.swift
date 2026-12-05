import SwiftUI
import MapKit
import AVFoundation
import AVKit
import WebKit
import UIKit

// MARK: - 1. Custom MapKit Annotation & Pin Views

private final class PortMapItemAnnotation: NSObject, MKAnnotation {
    let candidate: MapTapCandidate
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let subtitle: String?
    let isSelected: Bool
    let cctvStatus: CctvStatusFilter?
    let isCctvFavorite: Bool

    init(
        candidate: MapTapCandidate,
        coordinate: CLLocationCoordinate2D,
        isSelected: Bool = false,
        cctvStatus: CctvStatusFilter? = nil,
        isCctvFavorite: Bool = false
    ) {
        self.candidate = candidate
        self.coordinate = coordinate
        self.title = candidate.title
        self.subtitle = candidate.subtitle
        self.isSelected = isSelected
        self.cctvStatus = cctvStatus
        self.isCctvFavorite = isCctvFavorite
    }
}

private final class SurfaceGridAnnotation: NSObject, MKAnnotation {
    enum Kind {
        case wind(speedKmh: Double, dirDeg: Double)
        case temp(tempC: Double)
        case cloud(pct: Int)
    }
    let kind: Kind
    let coordinate: CLLocationCoordinate2D

    init(kind: Kind, coordinate: CLLocationCoordinate2D) {
        self.kind = kind
        self.coordinate = coordinate
    }
}

private final class CustomTileOverlay: MKTileOverlay {
    let overlayTag: String
    init(urlTemplate: String, tag: String) {
        self.overlayTag = tag
        super.init(urlTemplate: urlTemplate)
        self.canReplaceMapContent = (tag == "topo")
        self.tileSize = CGSize(width: 256, height: 256)
    }
}

// MARK: - 2. PortMapCanvasView (Hardware-Accelerated Native MKMapView)

struct PortMapCanvasView: UIViewRepresentable {
    @ObservedObject var vm: PortMapViewModel
    let isDark: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(vm: vm)
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.showsScale = true
        map.isRotateEnabled = true
        map.isPitchEnabled = false
        map.overrideUserInterfaceStyle = isDark ? .dark : .light

        let center = CLLocationCoordinate2D(latitude: vm.catalog.centerLat, longitude: vm.catalog.centerLon)
        let region = MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: 0.045, longitudeDelta: 0.045)
        )
        map.setRegion(region, animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coord = context.coordinator
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        map.showsTraffic = vm.showTraffic

        // 1. Base Layer
        if coord.lastBaseLayer != vm.baseLayer {
            coord.lastBaseLayer = vm.baseLayer
            if let oldTopo = coord.topoOverlay {
                map.removeOverlay(oldTopo)
                coord.topoOverlay = nil
            }
            switch vm.baseLayer {
            case .vector:
                map.mapType = .mutedStandard
            case .satelliteHybrid:
                map.mapType = .hybrid
            case .topo:
                map.mapType = .standard
                let topo = CustomTileOverlay(urlTemplate: "https://tile.opentopomap.org/{z}/{x}/{y}.png", tag: "topo")
                topo.maximumZ = 17
                coord.topoOverlay = topo
                map.addOverlay(topo, level: .aboveLabels)
            }
        }

        // 2. Bundled Priok Basemap GeoJSON Overlays (only in Vector mode)
        let wantBasemap = (vm.baseLayer == .vector && !vm.basemapOverlays.isEmpty)
        if wantBasemap && !coord.hasAddedBasemap {
            coord.hasAddedBasemap = true
            map.addOverlays(vm.basemapOverlays, level: .aboveRoads)
        } else if !wantBasemap && coord.hasAddedBasemap {
            coord.hasAddedBasemap = false
            map.removeOverlays(vm.basemapOverlays)
        }

        // 3. RainViewer Live Rain Radar Tile Overlay
        let template = vm.activeRadarTileTemplate
        if coord.lastRadarTemplate != template {
            if let old = coord.radarOverlay {
                map.removeOverlay(old)
                coord.radarOverlay = nil
            }
            coord.lastRadarTemplate = template
            if let template {
                let ov = CustomTileOverlay(urlTemplate: template, tag: "radar")
                ov.maximumZ = 10
                coord.radarOverlay = ov
                map.addOverlay(ov, level: .aboveRoads)
            }
        }

        // 4. Route Polylines
        let routeSig = "\(vm.activeRoute?.originName ?? "")|\(vm.activeRoute?.destinationName ?? "")|\(vm.activeRoute?.selectedIndex ?? -1)|\(vm.activeRoute?.options.count ?? 0)|\(vm.vehicleMode.rawValue)"
        if coord.lastRouteSignature != routeSig {
            coord.lastRouteSignature = routeSig
            map.removeOverlays(coord.routeOverlays)
            coord.routeOverlays.removeAll()
            if let route = vm.activeRoute {
                for opt in route.options where opt.coordinates.count >= 2 {
                    let poly = MKPolyline(coordinates: opt.coordinates, count: opt.coordinates.count)
                    poly.title = (opt.index == route.selectedIndex) ? "route:selected" : "route:alt"
                    coord.routeOverlays.append(poly)
                }
                // Draw non-selected first, selected on top
                let ordered = coord.routeOverlays.sorted { ($0.title != "route:selected") && ($1.title == "route:selected") }
                map.addOverlays(ordered, level: .aboveRoads)
            }
        }

        // 5. BMKG Nowcast Alert Polygons
        let alertCount = vm.weatherSnapshot?.nowcastAlerts.count ?? 0
        if coord.lastAlertCount != alertCount {
            coord.lastAlertCount = alertCount
            map.removeOverlays(coord.nowcastOverlays)
            coord.nowcastOverlays.removeAll()
            if let alerts = vm.weatherSnapshot?.nowcastAlerts {
                for a in alerts {
                    for ring in a.rings {
                        let coords = ring.map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }
                        if coords.count >= 3 {
                            let poly = MKPolygon(coordinates: coords, count: coords.count)
                            poly.title = "nowcast:\(a.headline)"
                            coord.nowcastOverlays.append(poly)
                        }
                    }
                }
                map.addOverlays(coord.nowcastOverlays, level: .aboveRoads)
            }
        }

        // 6. Sync Annotations (TPS, Posko, CCTV, AQI, Surface Weather Grids)
        let annSig = [
            "tps:\(vm.catalog.tpsList.count)",
            "selT:\(vm.selectedTps?.id ?? "")",
            "posko:\(vm.showPoskoPins):\(vm.selectedPosko?.id ?? "")",
            "cctv:\(vm.showCctvPins):\(vm.mapVisibleCctvCameras.count):\(vm.selectedCctv?.id ?? ""):\(vm.favoriteCctvIds.count):\(vm.cctvProbeStatuses.count)",
            "aqi:\(vm.showAqiPins):\(vm.aqiStations.count):\(vm.selectedAqiStation?.id ?? "")",
            "grid:\(vm.showWindGrid):\(vm.showTemperatureGrid):\(vm.showCloudGrid):\(vm.surfaceGrids.wind.count)"
        ].joined(separator: "|")

        if coord.lastAnnotationSignature != annSig {
            coord.lastAnnotationSignature = annSig
            let existing = map.annotations.filter { !($0 is MKUserLocation) }
            map.removeAnnotations(existing)

            var newAnns: [MKAnnotation] = []

            // 26 TPS Capsule Pins
            for tps in vm.catalog.tpsList {
                guard let c = tps.coordinate else { continue }
                newAnns.append(PortMapItemAnnotation(
                    candidate: .tps(tps),
                    coordinate: c,
                    isSelected: vm.selectedTps?.id == tps.id
                ))
            }

            // 5 Posko Circle Pins
            if vm.showPoskoPins {
                for posko in vm.catalog.poskoList {
                    guard let c = posko.coordinate else { continue }
                    newAnns.append(PortMapItemAnnotation(
                        candidate: .posko(posko),
                        coordinate: c,
                        isSelected: vm.selectedPosko?.id == posko.id
                    ))
                }
            }

            // CCTV Pins
            if vm.showCctvPins {
                for cam in vm.mapVisibleCctvCameras {
                    let st: CctvStatusFilter
                    if let ok = vm.cctvProbeStatuses[cam.id] {
                        st = ok ? .online : .offline
                    } else {
                        st = .unchecked
                    }
                    newAnns.append(PortMapItemAnnotation(
                        candidate: .cctv(cam),
                        coordinate: cam.coordinate,
                        isSelected: vm.selectedCctv?.id == cam.id,
                        cctvStatus: st,
                        isCctvFavorite: vm.favoriteCctvIds.contains(cam.id)
                    ))
                }
            }

            // AQI Station Pins
            if vm.showAqiPins {
                for st in vm.aqiStations {
                    newAnns.append(PortMapItemAnnotation(
                        candidate: .aqi(st),
                        coordinate: st.coordinate,
                        isSelected: vm.selectedAqiStation?.id == st.id
                    ))
                }
            }

            // Surface Weather Grid Pins
            if vm.showWindGrid {
                for w in vm.surfaceGrids.wind {
                    newAnns.append(SurfaceGridAnnotation(
                        kind: .wind(speedKmh: w.speedKmh, dirDeg: w.directionDeg),
                        coordinate: CLLocationCoordinate2D(latitude: w.lat, longitude: w.lon)
                    ))
                }
            }
            if vm.showTemperatureGrid {
                for t in vm.surfaceGrids.temperature {
                    newAnns.append(SurfaceGridAnnotation(
                        kind: .temp(tempC: t.tempC),
                        coordinate: CLLocationCoordinate2D(latitude: t.lat, longitude: t.lon)
                    ))
                }
            }
            if vm.showCloudGrid {
                for cl in vm.surfaceGrids.cloudCover {
                    newAnns.append(SurfaceGridAnnotation(
                        kind: .cloud(pct: cl.cloudCoverPct),
                        coordinate: CLLocationCoordinate2D(latitude: cl.lat, longitude: cl.lon)
                    ))
                }
            }

            map.addAnnotations(newAnns)
        }

        // 7. Camera Focus Requests
        if coord.lastFocusTick != vm.cameraFocusTick, let target = vm.cameraFocusCoord {
            coord.lastFocusTick = vm.cameraFocusTick
            let region = MKCoordinateRegion(
                center: target,
                span: MKCoordinateSpan(latitudeDelta: vm.cameraFocusSpanDelta, longitudeDelta: vm.cameraFocusSpanDelta)
            )
            map.setRegion(region, animated: true)
        }

        if coord.lastFitTick != vm.fitPortBoundsTick {
            coord.lastFitTick = vm.fitPortBoundsTick
            let center = CLLocationCoordinate2D(latitude: vm.catalog.centerLat, longitude: vm.catalog.centerLon)
            let region = MKCoordinateRegion(
                center: center,
                span: MKCoordinateSpan(latitudeDelta: 0.042, longitudeDelta: 0.048)
            )
            map.setRegion(region, animated: true)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        let vm: PortMapViewModel
        var lastBaseLayer: PortMapBaseLayer?
        var topoOverlay: CustomTileOverlay?
        var radarOverlay: CustomTileOverlay?
        var lastRadarTemplate: String?
        var hasAddedBasemap = false
        var routeOverlays: [MKPolyline] = []
        var lastRouteSignature = ""
        var nowcastOverlays: [MKPolygon] = []
        var lastAlertCount = -1
        var lastAnnotationSignature = ""
        var lastFocusTick = -1
        var lastFitTick = -1

        init(vm: PortMapViewModel) {
            self.vm = vm
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? CustomTileOverlay {
                let r = MKTileOverlayRenderer(tileOverlay: tile)
                r.alpha = (tile.overlayTag == "radar") ? 0.62 : 1.0
                return r
            }
            if let poly = overlay as? MKPolyline {
                let kind = poly.title ?? ""
                let r = MKPolylineRenderer(polyline: poly)
                if kind == "route:selected" {
                    r.strokeColor = UIColor(red: 0.05, green: 0.56, blue: 0.58, alpha: 0.96)
                    r.lineWidth = 6.0
                    r.lineCap = .round
                    r.lineJoin = .round
                } else if kind == "route:alt" {
                    r.strokeColor = UIColor(red: 0.35, green: 0.45, blue: 0.55, alpha: 0.65)
                    r.lineWidth = 4.0
                    r.lineDashPattern = [6, 4]
                    r.lineCap = .round
                    r.lineJoin = .round
                } else if kind.contains("coastline") || kind.contains("pier") {
                    r.strokeColor = UIColor.systemTeal.withAlphaComponent(0.45)
                    r.lineWidth = 1.6
                } else if kind.contains("waterway") {
                    r.strokeColor = UIColor.systemBlue.withAlphaComponent(0.35)
                    r.lineWidth = 1.4
                } else {
                    r.strokeColor = UIColor.systemOrange.withAlphaComponent(0.32)
                    r.lineWidth = 1.4
                }
                return r
            }
            if let polygon = overlay as? MKPolygon {
                let r = MKPolygonRenderer(polygon: polygon)
                let title = polygon.title ?? ""
                if title.hasPrefix("nowcast:") {
                    r.fillColor = UIColor.systemOrange.withAlphaComponent(0.20)
                    r.strokeColor = UIColor.systemRed.withAlphaComponent(0.75)
                    r.lineWidth = 2.0
                } else {
                    r.fillColor = UIColor.systemTeal.withAlphaComponent(0.18)
                    r.strokeColor = UIColor.systemTeal.withAlphaComponent(0.5)
                    r.lineWidth = 1.0
                }
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }

            if let grid = annotation as? SurfaceGridAnnotation {
                let reuse = "SurfaceGridPin"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuse) ?? MKAnnotationView(annotation: grid, reuseIdentifier: reuse)
                view.annotation = grid
                view.canShowCallout = false
                view.image = Self.renderGridBadge(grid.kind)
                view.displayPriority = .defaultLow
                return view
            }

            guard let item = annotation as? PortMapItemAnnotation else { return nil }
            let reuse = "PortMapItemPin"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuse) ?? MKAnnotationView(annotation: item, reuseIdentifier: reuse)
            view.annotation = item
            view.canShowCallout = false
            view.image = Self.renderItemPin(item)
            view.centerOffset = CGPoint(x: 0, y: -4)
            switch item.candidate {
            case .tps:
                view.displayPriority = item.isSelected ? .required : .defaultHigh
                view.zPriority = item.isSelected ? .max : .defaultSelected
            case .posko:
                view.displayPriority = .defaultHigh
                view.zPriority = .defaultSelected
            case .aqi:
                view.displayPriority = .defaultHigh
            case .cctv:
                view.displayPriority = item.isCctvFavorite || item.isSelected ? .defaultHigh : .defaultLow
            }
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let tapped = view.annotation as? PortMapItemAnnotation else { return }
            mapView.deselectAnnotation(tapped, animated: false)

            // Detect overlapping annotations within 28pt screen radius (exact Android OverlappingPinsPickerCard!)
            let tapPoint = mapView.convert(tapped.coordinate, toPointTo: mapView)
            var nearby: [MapTapCandidate] = []
            for ann in mapView.annotations {
                guard let item = ann as? PortMapItemAnnotation else { continue }
                let pt = mapView.convert(item.coordinate, toPointTo: mapView)
                let dist = hypot(pt.x - tapPoint.x, pt.y - tapPoint.y)
                if dist <= 28.0 {
                    nearby.append(item.candidate)
                }
            }

            Task { @MainActor in
                if nearby.count > 1 {
                    vm.overlappingCandidates = nearby
                } else {
                    self.applySelection(tapped.candidate)
                }
            }
        }

        @MainActor
        private func applySelection(_ cand: MapTapCandidate) {
            switch cand {
            case .tps(let t): vm.selectTps(t)
            case .posko(let p): vm.selectPosko(p)
            case .cctv(let c): vm.selectCctv(c)
            case .aqi(let a): vm.selectAqiStation(a)
            }
        }

        // MARK: Crisp CoreGraphics Pin Renderers

        private static func renderItemPin(_ item: PortMapItemAnnotation) -> UIImage {
            switch item.candidate {
            case .tps(let tps):
                let bg: UIColor
                switch tps.cluster.uppercased() {
                case "UTAMA": bg = UIColor(red: 0.08, green: 0.20, blue: 0.26, alpha: 1.0)
                case "TPP": bg = UIColor(red: 0.71, green: 0.33, blue: 0.04, alpha: 1.0)
                default: bg = UIColor(red: 0.05, green: 0.39, blue: 0.41, alpha: 1.0)
                }
                return drawCapsuleBadge(
                    text: tps.kodeTps,
                    bg: item.isSelected ? UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1.0) : bg,
                    fg: item.isSelected ? UIColor(red: 0.08, green: 0.12, blue: 0.16, alpha: 1.0) : .white,
                    border: item.isSelected ? .white : UIColor.white.withAlphaComponent(0.9),
                    isSelected: item.isSelected
                )

            case .posko(let posko):
                return drawCircleBadge(
                    text: posko.shortBadgeCode,
                    bg: UIColor(red: 0.31, green: 0.27, blue: 0.90, alpha: 1.0),
                    border: item.isSelected ? UIColor.systemYellow : .white,
                    diameter: item.isSelected ? 34 : 28
                )

            case .cctv:
                let bg: UIColor
                switch item.cctvStatus {
                case .online: bg = UIColor(red: 0.09, green: 0.64, blue: 0.29, alpha: 1.0)
                case .offline: bg = UIColor(red: 0.73, green: 0.11, blue: 0.11, alpha: 1.0)
                default: bg = UIColor(red: 0.20, green: 0.26, blue: 0.34, alpha: 0.95)
                }
                return drawCircleBadge(
                    text: item.isCctvFavorite ? "★" : "◉",
                    bg: bg,
                    border: item.isCctvFavorite ? UIColor.systemYellow : .white,
                    diameter: item.isSelected ? 26 : 20
                )

            case .aqi(let st):
                let bg: UIColor
                switch st.severityIndex {
                case 0: bg = UIColor(red: 0.09, green: 0.64, blue: 0.29, alpha: 1.0)
                case 1: bg = UIColor(red: 0.79, green: 0.54, blue: 0.02, alpha: 1.0)
                case 2: bg = UIColor(red: 0.92, green: 0.35, blue: 0.05, alpha: 1.0)
                case 3: bg = UIColor(red: 0.86, green: 0.15, blue: 0.15, alpha: 1.0)
                default: bg = UIColor(red: 0.49, green: 0.13, blue: 0.81, alpha: 1.0)
                }
                return drawCapsuleBadge(
                    text: "AQI \(st.usAqi)",
                    bg: bg,
                    fg: .white,
                    border: .white,
                    isSelected: item.isSelected
                )
            }
        }

        private static func renderGridBadge(_ kind: SurfaceGridAnnotation.Kind) -> UIImage {
            switch kind {
            case .wind(let spd, let dir):
                let arrows = ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
                let idx = Int(((dir + 22.5).truncatingRemainder(dividingBy: 360.0)) / 45.0)
                let arrow = arrows[max(0, min(7, idx))]
                return drawCapsuleBadge(
                    text: "\(arrow)\(Int(spd.rounded()))",
                    bg: UIColor(red: 0.06, green: 0.35, blue: 0.54, alpha: 0.88),
                    fg: .white,
                    border: UIColor.white.withAlphaComponent(0.75),
                    isSelected: false
                )
            case .temp(let t):
                let bg: UIColor = t >= 33 ? .systemRed : (t >= 29 ? .systemOrange : .systemTeal)
                return drawCapsuleBadge(
                    text: "\(Int(t.rounded()))°",
                    bg: bg.withAlphaComponent(0.9),
                    fg: .white,
                    border: .white,
                    isSelected: false
                )
            case .cloud(let pct):
                return drawCapsuleBadge(
                    text: "☁\(pct)%",
                    bg: UIColor(red: 0.28, green: 0.34, blue: 0.42, alpha: 0.88),
                    fg: .white,
                    border: UIColor.white.withAlphaComponent(0.7),
                    isSelected: false
                )
            }
        }

        private static func drawCapsuleBadge(text: String, bg: UIColor, fg: UIColor, border: UIColor, isSelected: Bool) -> UIImage {
            let font = UIFont.systemFont(ofSize: isSelected ? 11.5 : 10.5, weight: .heavy)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg]
            let txtSize = (text as NSString).size(withAttributes: attrs)
            let w = max(36, ceil(txtSize.width) + 14)
            let h: CGFloat = isSelected ? 25 : 22
            let size = CGSize(width: w + 4, height: h + 4)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                let rect = CGRect(x: 2, y: 2, width: w, height: h)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: h / 2)
                ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: UIColor.black.withAlphaComponent(0.32).cgColor)
                bg.setFill()
                path.fill()
                ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
                border.setStroke()
                path.lineWidth = isSelected ? 2.0 : 1.4
                path.stroke()
                let textRect = CGRect(
                    x: rect.midX - txtSize.width / 2,
                    y: rect.midY - txtSize.height / 2,
                    width: txtSize.width,
                    height: txtSize.height
                )
                (text as NSString).draw(in: textRect, withAttributes: attrs)
            }
        }

        private static func drawCircleBadge(text: String, bg: UIColor, border: UIColor, diameter: CGFloat) -> UIImage {
            let size = CGSize(width: diameter + 4, height: diameter + 4)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                let rect = CGRect(x: 2, y: 2, width: diameter, height: diameter)
                let path = UIBezierPath(ovalIn: rect)
                ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: UIColor.black.withAlphaComponent(0.32).cgColor)
                bg.setFill()
                path.fill()
                ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
                border.setStroke()
                path.lineWidth = 1.6
                path.stroke()
                let font = UIFont.systemFont(ofSize: diameter <= 22 ? 9.5 : 8.5, weight: .heavy)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
                let txtSize = (text as NSString).size(withAttributes: attrs)
                let textRect = CGRect(
                    x: rect.midX - txtSize.width / 2,
                    y: rect.midY - txtSize.height / 2,
                    width: txtSize.width,
                    height: txtSize.height
                )
                (text as NSString).draw(in: textRect, withAttributes: attrs)
            }
        }
    }
}

// MARK: - 3. PortMapScreenView (Exact Port of Android v2.1.1 PortMapScreenKt)

enum PortMapActiveSheet: String, Identifiable {
    case directory
    case layers
    case weather
    case cctv
    case aqi
    var id: String { rawValue }
}

struct PortMapScreenView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm = PortMapViewModel()

    let initialFocusTpsCode: String?
    let colors: SiapColors

    @State private var activeSheet: PortMapActiveSheet?
    @State private var renameDraft = ""

    var body: some View {
        ZStack {
            PortMapCanvasView(vm: vm, isDark: colors.isDark)
                .ignoresSafeArea()

            VStack(spacing: 8) {
                // 1. Floating Top Capsule (Back + Title/Search + Weather Pill + AQI Pill)
                floatingTopCapsule

                // 2. Graha Default Switch Notice (for JICT / KOJA)
                if case .grahaDefaultSwitch(let original, let graha, let viewingGraha) = vm.berandaFocusNotice {
                    grahaSwitchBanner(original: original, graha: graha, viewingGraha: viewingGraha)
                }

                // 3. Unregistered TPS Fallback Card
                if case .unregisteredTps(let rawName) = vm.berandaFocusNotice {
                    unregisteredTpsCard(rawName: rawName)
                }

                Spacer()

                // 4. Right-side Floating Action Pills + Bottom Overlays
                HStack(alignment: .bottom) {
                    Spacer()
                    rightFloatingActionPills
                }
                .padding(.horizontal, 12)

                // 5. Overlapping Pins Picker Card
                if !vm.overlappingCandidates.isEmpty {
                    overlappingPinsCard
                }

                // 6. Selected TPS / Posko / CCTV / AQI Info Card
                if let tps = vm.selectedTps {
                    SelectedTpsAccessCard(vm: vm, tps: tps, colors: colors)
                } else if let posko = vm.selectedPosko {
                    selectedPoskoCard(posko)
                } else if let cam = vm.selectedCctv {
                    selectedCctvQuickCard(cam)
                } else if let aqiSt = vm.selectedAqiStation {
                    selectedAqiQuickCard(aqiSt)
                }

                // 7. Rain Radar +2h Timeline Track Bar (when Rain Radar ON)
                if vm.showRainRadar {
                    rainTimelineBar
                }

                // 8. Compact Bottom Bar
                compactBottomBar
            }
            .padding(.top, 4)
        }
        .task {
            await vm.bootstrap(initialFocusTps: initialFocusTpsCode, locationManager: app.locationManager)
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .directory:
                PortDirectorySheetView(vm: vm, colors: colors) { activeSheet = nil }
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .layers:
                MapLayerDrawerView(vm: vm, colors: colors) { activeSheet = nil }
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .weather:
                WeatherForecastDrawerView(vm: vm, colors: colors) { activeSheet = nil }
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .cctv:
                CctvSideDrawerView(vm: vm, colors: colors) { cam in
                    activeSheet = nil
                    vm.selectCctv(cam, openPlayer: true)
                } onFocusCamera: { cam in
                    activeSheet = nil
                    vm.showCctvPins = true
                    vm.selectCctv(cam, openPlayer: false)
                }
                .preferredColorScheme(app.themeMode.preferredColorScheme)
            case .aqi:
                AirQualityDrawerView(vm: vm, colors: colors) { st in
                    activeSheet = nil
                    vm.showAqiPins = true
                    vm.selectAqiStation(st)
                }
                .preferredColorScheme(app.themeMode.preferredColorScheme)
            }
        }
        .fullScreenCover(item: $vm.playingCctv) { cam in
            CctvLivePlayerSheet(vm: vm, camera: cam, colors: colors)
                .preferredColorScheme(app.themeMode.preferredColorScheme)
        }
        .alert("Ubah Nama CCTV", isPresented: Binding(
            get: { vm.renamingCctv != nil },
            set: { if !$0 { vm.renamingCctv = nil } }
        )) {
            TextField("Nama tampilan kamera", text: $renameDraft)
            Button("Reset Bawaan") {
                if let cam = vm.renamingCctv { vm.renameCctv(cam.id, newName: "") }
                vm.renamingCctv = nil
            }
            Button("Batal", role: .cancel) { vm.renamingCctv = nil }
            Button("Simpan") {
                if let cam = vm.renamingCctv { vm.renameCctv(cam.id, newName: renameDraft) }
                vm.renamingCctv = nil
            }
        } message: {
            Text("Nama asli: \(vm.renamingCctv?.name ?? "-")")
        }
    }

    // MARK: Floating Top Capsule

    private var floatingTopCapsule: some View {
        HStack(spacing: 8) {
            Button {
                vm.stopRadarPlayback()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(colors.ink)
                    .frame(width: 34, height: 34)
                    .background(colors.surfaceContainer)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            Button {
                activeSheet = .directory
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(colors.secondary)
                    VStack(alignment: .leading, spacing: 0.5) {
                        Text("Peta Tanjung Priok")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(colors.ink)
                            .lineLimit(1)
                        Text("Cari \(vm.catalog.tpsList.count) TPS & \(vm.catalog.poskoList.count) Posko...")
                            .font(.system(size: 10.5))
                            .foregroundStyle(colors.inkMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Live Weather Pill
            Button {
                activeSheet = .weather
            } label: {
                HStack(spacing: 4) {
                    if vm.isWeatherLoading && vm.weatherSnapshot == nil {
                        ProgressView().scaleEffect(0.65)
                    } else {
                        Image(systemName: vm.weatherSnapshot?.severity.icon ?? "cloud.sun.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(vm.weatherSnapshot?.severity.badgeColor ?? colors.secondary)
                        Text(vm.weatherSnapshot != nil ? "\(Int(vm.weatherSnapshot!.temperatureC.rounded()))°" : "--°")
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .foregroundStyle(colors.ink)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(colors.surfaceContainer)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            // Live TopBar AQI Pill
            Button {
                activeSheet = .aqi
            } label: {
                HStack(spacing: 3) {
                    let sevColor: Color = {
                        switch vm.topBarAqiSummary?.severityIndex ?? 0 {
                        case 0: return Color(hex: 0x16A34A)
                        case 1: return Color(hex: 0xCA8A04)
                        case 2: return Color(hex: 0xEA580C)
                        case 3: return Color(hex: 0xDC2626)
                        default: return Color(hex: 0x7E22CE)
                        }
                    }()
                    Circle().fill(sevColor).frame(width: 7, height: 7)
                    Text(vm.topBarAqiSummary != nil ? "AQI \(vm.topBarAqiSummary!.value)" : "AQI")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(colors.ink)
                }
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(colors.surfaceContainer)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(colors.surface.opacity(0.96))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(colors.cardOuterBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.22), radius: 10, y: 4)
        .padding(.horizontal, 12)
    }

    // MARK: GrahaDefaultSwitch Banner & Unregistered TPS Fallback

    private func grahaSwitchBanner(original: TpsLocation, graha: TpsLocation, viewingGraha: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(colors.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(viewingGraha
                     ? "Pemeriksaan \(original.kodeTps) umumnya di Graha Segara"
                     : "Menampilkan titik asli \(original.kodeTps)")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(colors.ink)
                Text(viewingGraha ? "Ketuk tombol di kanan untuk lihat lokasi \(original.kodeTps)" : "Kembali ke Graha Segara (GSRA)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(colors.inkMuted)
            }
            Spacer(minLength: 4)
            Button {
                vm.switchGrahaVsOriginal(viewGraha: !viewingGraha)
            } label: {
                Text(viewingGraha ? "Lihat \(original.kodeTps)" : "Ke Graha")
                    .font(.system(size: 11, weight: .heavy))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(colors.secondary)
                    .foregroundStyle(colors.onSecondary)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(colors.surface.opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.secondary.opacity(0.6), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.16), radius: 6, y: 2)
        .padding(.horizontal, 12)
    }

    private func unregisteredTpsCard(rawName: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "mappin.slash")
                .foregroundStyle(colors.warningBoxText)
            VStack(alignment: .leading, spacing: 2) {
                Text("TPS \"\(rawName)\" belum terdaftar di katalog")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(colors.ink)
                Text("Buka pencarian langsung di Google Maps atau pilih dari 26 TPS")
                    .font(.system(size: 10.5))
                    .foregroundStyle(colors.inkMuted)
            }
            Spacer(minLength: 4)
            Button {
                PortRoutingService.openGoogleMapsSearch(query: rawName)
            } label: {
                Text("Google Maps")
                    .font(.system(size: 11, weight: .heavy))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(colors.primary)
                    .foregroundStyle(colors.onPrimary)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(11)
        .background(colors.surface.opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.warningBoxBorder, lineWidth: 1))
        .padding(.horizontal, 12)
    }

    // MARK: Right Floating Drawer Action Pills

    private var rightFloatingActionPills: some View {
        VStack(spacing: 7) {
            floatingPill(icon: "square.3.layers.3d.top.filled", label: "Layer", active: vm.baseLayer != .vector) {
                activeSheet = .layers
            }
            floatingPill(icon: "cloud.sun.rain.fill", label: "Cuaca", active: vm.showRainRadar || vm.showWindGrid || vm.showTemperatureGrid || vm.showCloudGrid) {
                activeSheet = .weather
            }
            floatingPill(icon: "video.fill", label: "CCTV", active: vm.showCctvPins) {
                activeSheet = .cctv
            }
            floatingPill(icon: "aqi.medium", label: "AQI", active: vm.showAqiPins) {
                activeSheet = .aqi
            }
            floatingCircleBtn(icon: "scope") {
                vm.fitPortBounds()
            }
            floatingCircleBtn(icon: "location.fill") {
                vm.focusUserLocation(locationManager: app.locationManager)
            }
        }
    }

    private func floatingPill(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                Text(label)
                    .font(.system(size: 9, weight: .heavy))
            }
            .frame(width: 46, height: 42)
            .background(active ? colors.secondary : colors.surface.opacity(0.95))
            .foregroundStyle(active ? colors.onSecondary : colors.ink)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.75), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.18), radius: 5, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func floatingCircleBtn(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(colors.ink)
                .frame(width: 42, height: 42)
                .background(colors.surface.opacity(0.95))
                .clipShape(Circle())
                .overlay(Circle().stroke(colors.cardOuterBorder.opacity(0.75), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.18), radius: 5, y: 2)
        }
        .buttonStyle(.plain)
    }

    // MARK: Overlapping Pins Picker Card

    private var overlappingPinsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Pilih Pin Bertumpuk (\(vm.overlappingCandidates.count))")
                    .font(.system(size: 12.5, weight: .heavy))
                    .foregroundStyle(colors.ink)
                Spacer()
                Button {
                    vm.overlappingCandidates = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(colors.inkMuted)
                }
                .buttonStyle(.plain)
            }
            ForEach(vm.overlappingCandidates.prefix(6)) { cand in
                Button {
                    switch cand {
                    case .tps(let t): vm.selectTps(t)
                    case .posko(let p): vm.selectPosko(p)
                    case .cctv(let c): vm.selectCctv(c)
                    case .aqi(let a): vm.selectAqiStation(a)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: cand.badgeIcon)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(colors.secondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(cand.title)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(colors.ink)
                                .lineLimit(1)
                            Text(cand.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(colors.inkMuted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(colors.inkMuted)
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .background(colors.surfaceContainer.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(11)
        .background(colors.surface.opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardOuterBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.22), radius: 8, y: 3)
        .padding(.horizontal, 12)
    }

    // MARK: Selected Posko / CCTV / AQI Cards

    private func selectedPoskoCard(_ posko: PoskoLocation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(posko.shortBadgeCode)
                    .font(.system(size: 11, weight: .heavy))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(hex: 0x4F46E5))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                VStack(alignment: .leading, spacing: 1) {
                    Text(posko.name)
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(colors.ink)
                    Text("\(posko.building ?? "Posko Pemeriksa") · \(posko.floor ?? "-")")
                        .font(.system(size: 11.5))
                        .foregroundStyle(colors.inkMuted)
                }
                Spacer()
                Button { vm.clearSelection() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(colors.inkMuted)
                }.buttonStyle(.plain)
            }
            if let notes = posko.notes, !notes.isEmpty {
                Text(notes)
                    .font(.system(size: 11.5))
                    .foregroundStyle(colors.inkMuted)
            }
            HStack(spacing: 8) {
                SiapFilledButton("Jadikan Titik Asal Rute", icon: "point.topleft.down.curvedto.point.bottomright.up", bg: colors.secondary, fg: colors.onSecondary) {
                    vm.setOrigin(posko.id)
                    app.showToast("Titik asal rute: \(posko.name)")
                }
                if let lat = posko.lat, let lon = posko.lon {
                    SiapOutlinedButton("Maps", icon: "map", color: colors.ink, bg: colors.surfaceContainer) {
                        if let u = URL(string: String(format: "https://www.google.com/maps/search/?api=1&query=%.6f,%.6f", lat, lon)) {
                            UIApplication.shared.open(u)
                        }
                    }
                    .frame(width: 96)
                }
            }
        }
        .padding(12)
        .background(colors.surface.opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(colors.cardOuterBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.22), radius: 8, y: 3)
        .padding(.horizontal, 12)
    }

    private func selectedCctvQuickCard(_ cam: CctvCamera) -> some View {
        let isFav = vm.favoriteCctvIds.contains(cam.id)
        let dispName = cam.displayName(customNames: vm.customCctvNames)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: cam.categoryType.icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(colors.secondary)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(dispName)
                        .font(.system(size: 13.5, weight: .heavy))
                        .foregroundStyle(colors.ink)
                        .lineLimit(1)
                    Text("\(cam.categoryType.label) · \(cam.corridor)")
                        .font(.system(size: 11))
                        .foregroundStyle(colors.inkMuted)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    vm.toggleFavoriteCctv(cam.id)
                } label: {
                    Image(systemName: isFav ? "star.fill" : "star")
                        .foregroundStyle(isFav ? SiapColors.brandAmber : colors.inkMuted)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                Button { vm.clearSelection() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(colors.inkMuted)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                SiapFilledButton(
                    cam.isWebPortalCamera ? "Buka Portal Web CCTV" : "Buka Siaran Live CCTV",
                    icon: cam.isWebPortalCamera ? "safari.fill" : "play.circle.fill",
                    bg: colors.primary,
                    fg: colors.onPrimary
                ) {
                    vm.playingCctv = cam
                }
                SiapOutlinedButton("Ubah Nama", color: colors.ink, bg: colors.surfaceContainer) {
                    renameDraft = dispName
                    vm.renamingCctv = cam
                }
                .frame(width: 105)
            }
        }
        .padding(12)
        .background(colors.surface.opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(colors.cardOuterBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.22), radius: 8, y: 3)
        .padding(.horizontal, 12)
    }

    private func selectedAqiQuickCard(_ st: AirQualityMapStation) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Circle().fill(st.severityColor).frame(width: 10, height: 10)
                Text("\(st.name) · US AQI \(st.usAqi) (\(st.categoryLabel))")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(colors.ink)
                Spacer()
                Button { vm.clearSelection() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(colors.inkMuted)
                }.buttonStyle(.plain)
            }
            Text(String(format: "ISPU %d (Permen LHK 14/2020) · PM2.5 %.1f µg/m³ · PM10 %.1f µg/m³ · UV %.1f", st.ispu, st.pm25, st.pm10, st.uvIndex))
                .font(.system(size: 11))
                .foregroundStyle(colors.inkMuted)
            Button {
                activeSheet = .aqi
            } label: {
                Text("Lihat Detail 3 Sumber AQI →")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(colors.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(colors.surface.opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardOuterBorder, lineWidth: 1))
        .padding(.horizontal, 12)
    }

    // MARK: Rain Radar +2h Timeline Track Bar

    private var rainTimelineBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    vm.toggleRadarPlayback()
                } label: {
                    Image(systemName: vm.isRadarPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(colors.secondary)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Radar Hujan · \(vm.activeRadarFrameLabel)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(colors.ink)
                    if let snap = vm.weatherSnapshot {
                        Text(snap.rainEtaTitle)
                            .font(.system(size: 10))
                            .foregroundStyle(colors.inkMuted)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Button {
                    vm.toggleRainRadar()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(colors.inkMuted)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
            }

            if vm.radarFrameCount > 1 {
                Slider(
                    value: Binding(
                        get: { Double(vm.rainTimelineIndex) },
                        set: { vm.rainTimelineIndex = Int($0.rounded()) }
                    ),
                    in: 0...Double(max(1, vm.radarFrameCount - 1)),
                    step: 1
                )
                .tint(colors.secondary)
            }

            HStack(spacing: 10) {
                ForEach([RainSeverityLevel.gerimis, .ringan, .deras, .badai], id: \.rawValue) { lvl in
                    HStack(spacing: 4) {
                        Circle().fill(lvl.badgeColor).frame(width: 7, height: 7)
                        Text(lvl.rawValue.capitalized)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(colors.inkMuted)
                    }
                }
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(colors.surface.opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(colors.cardOuterBorder, lineWidth: 1))
        .padding(.horizontal, 12)
    }

    // MARK: Compact Bottom Bar

    private var compactBottomBar: some View {
        HStack(spacing: 6) {
            Button {
                activeSheet = .directory
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "list.bullet.rectangle.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text("26 TPS & Posko")
                        .font(.system(size: 11.5, weight: .heavy))
                }
                .padding(.horizontal, 11)
                .frame(height: 36)
                .background(colors.primary)
                .foregroundStyle(colors.onPrimary)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    miniToggleChip(icon: "car.fill", label: "Macet", active: vm.showTraffic) {
                        vm.showTraffic.toggle()
                    }
                    miniToggleChip(icon: "cloud.rain.fill", label: "Radar", active: vm.showRainRadar) {
                        vm.toggleRainRadar()
                    }
                    miniToggleChip(icon: "video.fill", label: "CCTV", active: vm.showCctvPins) {
                        vm.showCctvPins.toggle()
                    }
                    miniToggleChip(icon: "aqi.medium", label: "AQI", active: vm.showAqiPins) {
                        vm.showAqiPins.toggle()
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(colors.surface.opacity(0.96))
        .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
    }

    private func miniToggleChip(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10.5, weight: .bold))
                Text(label).font(.system(size: 11, weight: .bold))
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(active ? colors.secondary : colors.surfaceContainer)
            .foregroundStyle(active ? colors.onSecondary : colors.ink)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 4. SelectedTpsAccessCard (Origin Picker + Mobil/Motor + Live Route + Google Maps)

private struct SelectedTpsAccessCard: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var vm: PortMapViewModel
    let tps: TpsLocation
    let colors: SiapColors

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Header: TPS Code Badge + Name + Close
            HStack(alignment: .top, spacing: 8) {
                Text(tps.kodeTps)
                    .font(.system(size: 12, weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(colors.primary)
                    .foregroundStyle(colors.onPrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 5) {
                        Text(tps.locationTitle)
                            .font(.system(size: 14, weight: .heavy))
                            .foregroundStyle(colors.ink)
                            .lineLimit(1)
                        if tps.apdRequired == true {
                            Text("APD")
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(colors.statusPendingBg)
                                .foregroundStyle(colors.statusPendingFg)
                                .clipShape(Capsule())
                        }
                    }
                    Text("\(tps.facilitySubtitle) · \(tps.cluster) · \(tps.zoneBadgeLabel)")
                        .font(.system(size: 11))
                        .foregroundStyle(colors.inkMuted)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Button { vm.clearSelection() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(colors.inkMuted)
                }
                .buttonStyle(.plain)
            }

            // Origin Picker + Vehicle Mode Pill (Mobil / Motor)
            HStack(spacing: 8) {
                Menu {
                    ForEach(vm.routeOrigins) { opt in
                        Button {
                            vm.setOrigin(opt.id)
                        } label: {
                            Label(opt.label, systemImage: opt.isGps ? "location.fill" : "building.columns.fill")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "location.circle.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(colors.secondary)
                        Text("Asal: \(vm.activeOrigin?.label ?? "GPS")")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(colors.ink)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(colors.inkMuted)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 32)
                    .background(colors.surfaceContainer)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                Spacer()

                HStack(spacing: 3) {
                    ForEach(RouteVehicleMode.allCases) { mode in
                        let sel = vm.vehicleMode == mode
                        Button {
                            vm.setVehicleMode(mode)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: mode.icon).font(.system(size: 10.5, weight: .bold))
                                Text(mode.label).font(.system(size: 11, weight: .bold))
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(sel ? colors.secondary : Color.clear)
                            .foregroundStyle(sel ? colors.onSecondary : colors.inkMuted)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(colors.surfaceContainer)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            // Live Route Options Strip
            if vm.isRouteLoading {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.75).tint(colors.secondary)
                    Text("Menghitung rute terbaik (\(vm.vehicleMode.label))...")
                        .font(.system(size: 11.5))
                        .foregroundStyle(colors.inkMuted)
                }
            } else if let route = vm.activeRoute, !route.options.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(route.options) { opt in
                            let sel = opt.index == route.selectedIndex
                            Button {
                                vm.selectRouteOption(opt.index)
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(opt.etaText) · \(opt.distanceText)")
                                        .font(.system(size: 11.5, weight: .heavy))
                                        .foregroundStyle(sel ? colors.onAccentContainer : colors.ink)
                                    Text(opt.title)
                                        .font(.system(size: 10))
                                        .foregroundStyle(sel ? colors.onAccentContainer.opacity(0.85) : colors.inkMuted)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(sel ? colors.accentContainer : colors.surfaceContainer)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(sel ? colors.secondary : colors.border, lineWidth: sel ? 1.4 : 0.8)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Primary Action Row: Buka Google Maps + Apple Maps + Salin Koordinat
            HStack(spacing: 7) {
                SiapFilledButton("Buka Google Maps", icon: "arrow.triangle.turn.up.right.diamond.fill", bg: colors.secondary, fg: colors.onSecondary) {
                    PortRoutingService.openGoogleMaps(origin: vm.activeOrigin, to: tps, mode: vm.vehicleMode)
                }

                Button {
                    PortRoutingService.openAppleMaps(to: tps)
                } label: {
                    Image(systemName: "map.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(colors.ink)
                        .frame(width: 40, height: 40)
                        .background(colors.surfaceContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Buka Apple Maps")

                if let lat = tps.lat, let lon = tps.lon {
                    Button {
                        let txt = String(format: "%.6f, %.6f", lat, lon)
                        UIPasteboard.general.string = txt
                        app.showToast("Koordinat \(tps.kodeTps) disalin: \(txt)")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(colors.ink)
                            .frame(width: 40, height: 40)
                            .background(colors.surfaceContainer)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Salin Koordinat")
                }
            }
        }
        .padding(12)
        .background(colors.surface.opacity(0.98))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(colors.cardOuterBorder, lineWidth: 1.1))
        .shadow(color: Color.black.opacity(0.24), radius: 10, y: 4)
        .padding(.horizontal, 12)
    }
}

// MARK: - 5. PortDirectorySheetView (26 TPS + 5 Posko Search & Cluster Filter)

private struct PortDirectorySheetView: View {
    @ObservedObject var vm: PortMapViewModel
    let colors: SiapColors
    let onClose: () -> Void

    private let clusters = ["ALL", "UTAMA", "TPSL", "TPP"]

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Direktori Tanjung Priok",
                subtitle: "\(vm.catalog.tpsList.count) TPS · \(vm.catalog.poskoList.count) Posko Pemeriksa",
                colors: colors,
                onBack: onClose,
                backIcon: "xmark"
            )

            Picker("Tab", selection: $vm.directoryTabIndex) {
                Text("TPS (\(vm.catalog.tpsList.count))").tag(0)
                Text("Posko (\(vm.catalog.poskoList.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.top, 10)

            if vm.directoryTabIndex == 0 {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(colors.inkMuted)
                        TextField("Cari kode TPS, nama gudang, alias...", text: $vm.directorySearchQuery)
                            .font(.system(size: 13))
                            .foregroundStyle(colors.ink)
                            .autocorrectionDisabled()
                        if !vm.directorySearchQuery.isEmpty {
                            Button { vm.directorySearchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(colors.inkMuted)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(9)
                    .background(colors.surfaceContainer)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    HStack(spacing: 6) {
                        ForEach(clusters, id: \.self) { cl in
                            let sel = vm.clusterFilter.uppercased() == cl
                            Button {
                                vm.clusterFilter = cl
                            } label: {
                                Text(cl == "ALL" ? "Semua" : cl)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(sel ? colors.secondary : colors.surfaceContainer)
                                    .foregroundStyle(sel ? colors.onSecondary : colors.ink)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.filteredTpsList) { tps in
                            Button {
                                vm.selectTps(tps)
                                onClose()
                            } label: {
                                HStack(spacing: 10) {
                                    Text(tps.kodeTps)
                                        .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                                        .frame(width: 56, height: 34)
                                        .background(tps.hasCoordinates ? colors.primary : colors.surfaceContainer)
                                        .foregroundStyle(tps.hasCoordinates ? colors.onPrimary : colors.inkMuted)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Text(tps.locationTitle)
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(colors.ink)
                                                .lineLimit(1)
                                            if tps.usuallyInspectedAtGraha {
                                                Text("via Graha")
                                                    .font(.system(size: 9, weight: .heavy))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1.5)
                                                    .background(colors.accentContainer)
                                                    .foregroundStyle(colors.onAccentContainer)
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        Text("\(tps.facilitySubtitle) · \(tps.cluster)")
                                            .font(.system(size: 11))
                                            .foregroundStyle(colors.inkMuted)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: tps.hasCoordinates ? "mappin.and.ellipse" : "mappin.slash")
                                        .font(.system(size: 13))
                                        .foregroundStyle(tps.hasCoordinates ? colors.secondary : colors.inkMuted)
                                }
                                .padding(10)
                                .background(colors.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.65), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.catalog.poskoList) { posko in
                            Button {
                                vm.selectPosko(posko)
                                onClose()
                            } label: {
                                HStack(spacing: 10) {
                                    Text(posko.shortBadgeCode)
                                        .font(.system(size: 11, weight: .heavy))
                                        .frame(width: 44, height: 44)
                                        .background(Color(hex: 0x4F46E5))
                                        .foregroundStyle(.white)
                                        .clipShape(Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(posko.name)
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundStyle(colors.ink)
                                        Text("\(posko.building ?? "-") · \(posko.floor ?? "-")")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(colors.inkMuted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(colors.inkMuted)
                                }
                                .padding(11)
                                .background(colors.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.65), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .background(colors.canvas.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 6. MapLayerDrawerView (Base Layer + Overlay Switches)

private struct MapLayerDrawerView: View {
    @ObservedObject var vm: PortMapViewModel
    let colors: SiapColors
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(title: "Lapisan Peta", subtitle: "Gaya peta & overlay operasional", colors: colors, onBack: onClose, backIcon: "xmark")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("GAYA PETA DASAR")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(colors.inkMuted)
                    HStack(spacing: 8) {
                        ForEach(PortMapBaseLayer.allCases) { layer in
                            let sel = vm.baseLayer == layer
                            Button {
                                vm.baseLayer = layer
                            } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: layer.icon)
                                        .font(.system(size: 18, weight: .bold))
                                    Text(layer.shortLabel)
                                        .font(.system(size: 12, weight: .heavy))
                                    Text(layer.subtitle)
                                        .font(.system(size: 9.5))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(sel ? colors.accentContainer : colors.surface)
                                .foregroundStyle(sel ? colors.onAccentContainer : colors.ink)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(sel ? colors.secondary : colors.border, lineWidth: sel ? 1.6 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("OVERLAY DATA LIVE")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(colors.inkMuted)

                    VStack(spacing: 0) {
                        drawerToggle("Kemacetan Lalu Lintas Live", sub: "Jalur pelabuhan, tol & arteri", icon: "car.fill", isOn: $vm.showTraffic)
                        Divider().background(colors.cardInnerDivider)
                        drawerToggle("Radar Hujan (+2 Jam)", sub: "Animasi curah hujan real-time", icon: "cloud.rain.fill", isOn: Binding(
                            get: { vm.showRainRadar },
                            set: { _ in vm.toggleRainRadar() }
                        ))
                        Divider().background(colors.cardInnerDivider)
                        drawerToggle("Arah & Kecepatan Angin", sub: "Grid angin permukaan Jabodetabek", icon: "wind", isOn: Binding(
                            get: { vm.showWindGrid },
                            set: { newVal in
                                vm.showWindGrid = newVal
                                if newVal { Task { await vm.ensureSurfaceGridsLoaded() } }
                            }
                        ))
                        Divider().background(colors.cardInnerDivider)
                        drawerToggle("Radar Suhu (°C)", sub: "Sebaran suhu permukaan", icon: "thermometer.medium", isOn: Binding(
                            get: { vm.showTemperatureGrid },
                            set: { newVal in
                                vm.showTemperatureGrid = newVal
                                if newVal { Task { await vm.ensureSurfaceGridsLoaded() } }
                            }
                        ))
                        Divider().background(colors.cardInnerDivider)
                        drawerToggle("Tutupan Awan (%)", sub: "Persentase awan per grid", icon: "cloud.fill", isOn: Binding(
                            get: { vm.showCloudGrid },
                            set: { newVal in
                                vm.showCloudGrid = newVal
                                if newVal { Task { await vm.ensureSurfaceGridsLoaded() } }
                            }
                        ))
                        Divider().background(colors.cardInnerDivider)
                        drawerToggle("Pin CCTV Publik (2.925)", sub: "Tampilkan kamera di peta", icon: "video.fill", isOn: $vm.showCctvPins)
                        Divider().background(colors.cardInnerDivider)
                        drawerToggle("Pin Posko Pemeriksa (5)", sub: "CDC, Graha Ground/Lt.1, Koja, NPCT", icon: "building.columns.fill", isOn: $vm.showPoskoPins)
                        Divider().background(colors.cardInnerDivider)
                        drawerToggle("Stasiun Kualitas Udara (AQI)", sub: "18 titik pantau Jabodetabek", icon: "aqi.medium", isOn: $vm.showAqiPins)
                    }
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.75), lineWidth: 1))
                }
                .padding(14)
            }
        }
        .background(colors.canvas.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }

    private func drawerToggle(_ title: String, sub: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(colors.secondary)
                    .frame(width: 28, height: 28)
                    .background(colors.accentContainer)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(colors.ink)
                    Text(sub).font(.system(size: 11)).foregroundStyle(colors.inkMuted)
                }
            }
        }
        .tint(colors.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

// MARK: - 7. WeatherForecastDrawerView (Open-Meteo + BMKG Maritime + BMKG Nowcast Alerts)

private struct WeatherForecastDrawerView: View {
    @ObservedObject var vm: PortMapViewModel
    let colors: SiapColors
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Cuaca & Maritim",
                subtitle: vm.weatherSnapshot != nil ? "Diperbarui \(vm.weatherSnapshot!.updatedClockWib) WIB" : "Open-Meteo & BMKG Maritim",
                colors: colors,
                onBack: onClose,
                backIcon: "xmark"
            ) {
                Button {
                    Task { await vm.refreshWeather() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(colors.ink)
                        .frame(width: 32, height: 32)
                        .background(colors.surfaceContainer)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }

            Picker("Target", selection: Binding(
                get: { vm.forecastTarget },
                set: { vm.setForecastTarget($0) }
            )) {
                ForEach(WeatherForecastTarget.allCases) { t in
                    Text(t.shortLabel).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if vm.isWeatherLoading && vm.weatherSnapshot == nil {
                        ProgressView("Memuat prakiraan cuaca & BMKG...")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if let snap = vm.weatherSnapshot {
                        // Hero Weather Card
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(snap.locationTitle)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(colors.headerOnBrandMuted)
                                    Text("\(Int(snap.temperatureC.rounded()))°C")
                                        .font(.system(size: 36, weight: .heavy, design: .rounded))
                                        .foregroundStyle(.white)
                                    Text("\(snap.severity.label) · Terasa \(Int(snap.feelsLikeC.rounded()))°C")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(colors.headerOnBrandAccent)
                                }
                                Spacer()
                                Image(systemName: snap.severity.icon)
                                    .font(.system(size: 42))
                                    .foregroundStyle(.white)
                            }
                            HStack(spacing: 12) {
                                weatherStat("Angin", "\(Int(snap.windSpeedKmh.rounded())) km/j")
                                weatherStat("Hembusan", "\(Int(snap.windGustKmh.rounded())) km/j")
                                weatherStat("Awan", "\(snap.cloudCoverPct)%")
                                weatherStat("Hujan", String(format: "%.1f mm/j", snap.precipMmH))
                            }
                        }
                        .padding(14)
                        .background(colors.cardGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))

                        // Rain ETA Card
                        HStack(spacing: 10) {
                            Image(systemName: snap.severity.icon)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(snap.severity.badgeColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snap.rainEtaTitle)
                                    .font(.system(size: 13, weight: .heavy))
                                    .foregroundStyle(colors.ink)
                                Text(snap.rainEtaDetail)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(colors.inkMuted)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(colors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.75), lineWidth: 1))

                        // BMKG Nowcast Alerts
                        if !snap.nowcastAlerts.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(colors.statusSiapFg)
                                    Text("PERINGATAN DINI BMKG")
                                        .font(.system(size: 11, weight: .heavy))
                                        .foregroundStyle(colors.statusSiapFg)
                                }
                                ForEach(snap.nowcastAlerts) { alert in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(alert.headline)
                                            .font(.system(size: 12.5, weight: .bold))
                                            .foregroundStyle(colors.ink)
                                        if !alert.description.isEmpty {
                                            Text(alert.description)
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(colors.inkMuted)
                                                .lineLimit(5)
                                        }
                                    }
                                }
                            }
                            .padding(12)
                            .background(colors.statusSiapBg)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.statusSiapFg.opacity(0.45), lineWidth: 1))
                        }

                        // BMKG Maritime Tanjung Priok Card
                        if let mar = snap.maritime {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: "water.waves")
                                        .foregroundStyle(colors.secondary)
                                    Text("CUACA MARITIM & ROB (BMKG)")
                                        .font(.system(size: 11, weight: .heavy))
                                        .foregroundStyle(colors.secondary)
                                    Spacer()
                                    Text(mar.waveCategory)
                                        .font(.system(size: 10.5, weight: .heavy))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(colors.accentContainer)
                                        .foregroundStyle(colors.onAccentContainer)
                                        .clipShape(Capsule())
                                }
                                HStack(spacing: 10) {
                                    maritimeCell("Gelombang", mar.waveRangeMeters)
                                    maritimeCell("Angin Laut", "\(mar.windSpeedKt) (\(mar.windDirection))")
                                }
                                HStack(spacing: 6) {
                                    Image(systemName: mar.robWarningActive ? "exclamationmark.circle.fill" : "checkmark.seal.fill")
                                        .foregroundStyle(mar.robWarningActive ? colors.statusPendingFg : colors.statusProsesFg)
                                    Text(mar.robSummary)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(colors.ink)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(mar.robWarningActive ? colors.statusPendingBg : colors.statusProsesBg)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .padding(12)
                            .background(colors.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.75), lineWidth: 1))
                        }

                        // Forecast Horizons (+1j .. +3 Hari)
                        if !snap.horizons.isEmpty {
                            Text("PRAKIRAAN BERTAHAP")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(colors.inkMuted)
                            VStack(spacing: 0) {
                                ForEach(snap.horizons) { h in
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(h.label).font(.system(size: 12.5, weight: .bold)).foregroundStyle(colors.ink)
                                            Text(h.clockWib).font(.system(size: 10.5)).foregroundStyle(colors.inkMuted)
                                        }
                                        .frame(width: 72, alignment: .leading)

                                        Image(systemName: h.severity.icon)
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundStyle(h.severity.badgeColor)
                                            .frame(width: 24)

                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(h.severity.label).font(.system(size: 12, weight: .semibold)).foregroundStyle(colors.ink)
                                            Text("Peluang \(h.precipProbPct)% · Angin \(Int(h.windKmh.rounded())) km/j")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(colors.inkMuted)
                                        }
                                        Spacer()
                                        Text("\(Int(h.tempC.rounded()))°C")
                                            .font(.system(size: 14, weight: .heavy, design: .rounded))
                                            .foregroundStyle(colors.ink)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    if h.id != snap.horizons.last?.id {
                                        Divider().background(colors.cardInnerDivider)
                                    }
                                }
                            }
                            .background(colors.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.75), lineWidth: 1))
                        }
                    } else {
                        Text("Gagal memuat data cuaca. Periksa koneksi internet lalu tekan Muat Ulang.")
                            .font(.system(size: 13))
                            .foregroundStyle(colors.inkMuted)
                            .padding(.vertical, 24)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 18)
            }
        }
        .background(colors.canvas.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }

    private func weatherStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10)).foregroundStyle(colors.headerOnBrandMuted)
            Text(value).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func maritimeCell(_ label: String, _ val: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(colors.inkMuted)
            Text(val).font(.system(size: 12.5, weight: .bold)).foregroundStyle(colors.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(colors.surfaceContainer.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - 8. CctvSideDrawerView (2.925 CCTV, 4 Rail Tabs, Multi-Checkbox, Favorit, Cek Aktif)

private struct CctvSideDrawerView: View {
    @ObservedObject var vm: PortMapViewModel
    let colors: SiapColors
    let onPlayCamera: (CctvCamera) -> Void
    let onFocusCamera: (CctvCamera) -> Void

    @State private var railTab: CctvDrawerRailTab = .catalog

    var body: some View {
        let filtered = vm.filteredCctvCameras
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "CCTV Publik (\(vm.cctvCameras.count))",
                subtitle: "Menampilkan \(filtered.count) kamera · Ketuk untuk siaran live",
                colors: colors,
                onBack: { onFocusCameraIfNeeded() },
                backIcon: "xmark"
            ) {
                Button {
                    Task { await vm.probeFilteredCctvs() }
                } label: {
                    HStack(spacing: 4) {
                        if vm.isProbingCctv {
                            ProgressView().scaleEffect(0.65).tint(colors.onSecondary)
                        } else {
                            Image(systemName: "waveform.path.ecg").font(.system(size: 11, weight: .bold))
                        }
                        Text(vm.isProbingCctv ? "Cek..." : "Cek Aktif")
                            .font(.system(size: 11, weight: .heavy))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(colors.secondary)
                    .foregroundStyle(colors.onSecondary)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(vm.isProbingCctv)
            }

            // 4 Rail Tabs (Daftar, Jenis, Wilayah, Status)
            HStack(spacing: 5) {
                ForEach(CctvDrawerRailTab.allCases) { tab in
                    let sel = railTab == tab
                    Button {
                        railTab = tab
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.icon).font(.system(size: 10.5, weight: .bold))
                            Text(tab.rawValue).font(.system(size: 11.5, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(sel ? colors.primary : colors.surfaceContainer)
                        .foregroundStyle(sel ? colors.onPrimary : colors.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            // Search + Quick Toggles (Favorit / Zona Priok / Pin Peta)
            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(colors.inkMuted)
                    TextField("Cari ruas jalan, gerbang tol, pintu air...", text: $vm.cctvSearchQuery)
                        .font(.system(size: 13))
                        .foregroundStyle(colors.ink)
                        .autocorrectionDisabled()
                    if !vm.cctvSearchQuery.isEmpty {
                        Button { vm.cctvSearchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(colors.inkMuted)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(colors.surfaceContainer)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterPill("Zona Priok", icon: "scope", active: vm.cctvWorkZoneOnly) {
                            vm.cctvWorkZoneOnly.toggle()
                        }
                        filterPill("Favorit (\(vm.favoriteCctvIds.count))", icon: "star.fill", active: vm.cctvFavoritesOnly) {
                            vm.cctvFavoritesOnly.toggle()
                        }
                        filterPill("Pin di Peta", icon: "mappin.and.ellipse", active: vm.showCctvPins) {
                            vm.showCctvPins.toggle()
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            // Tab Content
            switch railTab {
            case .catalog:
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(filtered.prefix(150)) { cam in
                            cctvListRow(cam)
                        }
                        if filtered.count > 150 {
                            Text("Menampilkan 150 dari \(filtered.count) kamera. Gunakan pencarian atau filter wilayah untuk menyaring.")
                                .font(.system(size: 11))
                                .foregroundStyle(colors.inkMuted)
                                .multilineTextAlignment(.center)
                                .padding(10)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)
                }

            case .types:
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(CctvCategoryType.allCases) { cat in
                            let on = vm.cctvSelectedCategories.contains(cat)
                            Button {
                                if on {
                                    if vm.cctvSelectedCategories.count > 1 { vm.cctvSelectedCategories.remove(cat) }
                                } else {
                                    vm.cctvSelectedCategories.insert(cat)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: on ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 18))
                                        .foregroundStyle(on ? colors.secondary : colors.inkMuted)
                                    Image(systemName: cat.icon)
                                        .foregroundStyle(colors.secondary)
                                        .frame(width: 24)
                                    Text(cat.label)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(colors.ink)
                                    Spacer()
                                }
                                .padding(12)
                                .background(colors.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(colors.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }

            case .area:
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(vm.availableCctvAreas, id: \.self) { area in
                            let sel = vm.cctvSelectedArea == area
                            Button {
                                vm.cctvSelectedArea = area
                                if area != "Semua" { vm.cctvWorkZoneOnly = false }
                                railTab = .catalog
                            } label: {
                                HStack {
                                    Text(area)
                                        .font(.system(size: 13, weight: sel ? .heavy : .semibold))
                                        .foregroundStyle(sel ? colors.onAccentContainer : colors.ink)
                                    Spacer()
                                    if sel {
                                        Image(systemName: "checkmark").foregroundStyle(colors.secondary)
                                    }
                                }
                                .padding(11)
                                .background(sel ? colors.accentContainer : colors.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(colors.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }

            case .status:
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(CctvStatusFilter.allCases) { st in
                            let on = vm.cctvSelectedStatuses.contains(st)
                            Button {
                                if on {
                                    if vm.cctvSelectedStatuses.count > 1 { vm.cctvSelectedStatuses.remove(st) }
                                } else {
                                    vm.cctvSelectedStatuses.insert(st)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: on ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 18))
                                        .foregroundStyle(on ? colors.secondary : colors.inkMuted)
                                    Text(st.label)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(colors.ink)
                                    Spacer()
                                }
                                .padding(12)
                                .background(colors.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(colors.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                        Text("Tekan tombol \"Cek Aktif\" di kanan atas untuk menguji status live kamera yang terfilter.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(colors.inkMuted)
                            .padding(.top, 4)
                    }
                    .padding(12)
                }
            }
        }
        .background(colors.canvas.ignoresSafeArea())
        .presentationDetents([.large])
    }

    @Environment(\.dismiss) private var dismissDrawer

    private func onFocusCameraIfNeeded() {
        dismissDrawer()
    }

    private func filterPill(_ text: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10.5, weight: .bold))
                Text(text).font(.system(size: 11, weight: .bold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(active ? colors.secondary : colors.surface)
            .foregroundStyle(active ? colors.onSecondary : colors.ink)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(active ? colors.secondary : colors.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func cctvListRow(_ cam: CctvCamera) -> some View {
        let isFav = vm.favoriteCctvIds.contains(cam.id)
        let probed = vm.cctvProbeStatuses[cam.id]
        let dotColor: Color = probed == true ? Color(hex: 0x16A34A) : (probed == false ? Color(hex: 0xDC2626) : colors.outline)

        return HStack(spacing: 9) {
            Button {
                onPlayCamera(cam)
            } label: {
                HStack(spacing: 9) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: cam.categoryType.icon)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(colors.onAccentContainer)
                            .frame(width: 34, height: 34)
                            .background(colors.accentContainer)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Circle()
                            .fill(dotColor)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(colors.surface, lineWidth: 1.5))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(cam.displayName(customNames: vm.customCctvNames))
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(colors.ink)
                            .lineLimit(1)
                        Text("\(cam.categoryType.shortLabel) · \(cam.corridor) · \(cam.resolvedCity)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(colors.inkMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                onFocusCamera(cam)
            } label: {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(colors.secondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)

            Button {
                vm.toggleFavoriteCctv(cam.id)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(isFav ? SiapColors.brandAmber : colors.inkMuted)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.65), lineWidth: 1))
    }
}

// MARK: - 9. AirQualityDrawerView (3-Source AQI / ISPU Drawer)

private struct AirQualityDrawerView: View {
    @ObservedObject var vm: PortMapViewModel
    let colors: SiapColors
    let onSelectStation: (AirQualityMapStation) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Kualitas Udara (AQI / ISPU)",
                subtitle: "3 Sumber: AQICN, Open-Meteo & WALHI DKI / WHO",
                colors: colors,
                onBack: { dismiss() },
                backIcon: "xmark"
            ) {
                Button {
                    Task { await vm.refreshAirQuality() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(colors.ink)
                        .frame(width: 32, height: 32)
                        .background(colors.surfaceContainer)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }

            // Provider Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AirQualityProviderFilter.allCases) { p in
                        let sel = vm.aqiProviderFilter == p
                        Button {
                            vm.aqiProviderFilter = p
                        } label: {
                            Text(p.shortLabel)
                                .font(.system(size: 11.5, weight: .bold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(sel ? colors.secondary : colors.surface)
                                .foregroundStyle(sel ? colors.onSecondary : colors.ink)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(sel ? colors.secondary : colors.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if vm.isAqiLoading && vm.aqiStations.isEmpty {
                        ProgressView("Memuat kualitas udara 18 stasiun...")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                    } else if let priok = vm.aqiStations.first {
                        // Tanjung Priok 3-Source Breakdown Card
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("RINGKASAN TANJUNG PRIOK")
                                    .font(.system(size: 11, weight: .heavy))
                                    .foregroundStyle(colors.inkMuted)
                                Spacer()
                                Toggle("Pin Peta", isOn: $vm.showAqiPins)
                                    .labelsHidden()
                                    .tint(colors.secondary)
                            }

                            ForEach(filteredReadings(for: priok)) { r in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(r.providerName) · \(r.metricLabel)")
                                            .font(.system(size: 12.5, weight: .bold))
                                            .foregroundStyle(colors.ink)
                                        Text(r.detailNote)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(colors.inkMuted)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 1) {
                                        Text(r.valueText)
                                            .font(.system(size: 18, weight: .heavy, design: .rounded))
                                            .foregroundStyle(colorForSeverity(r.severityIndex))
                                        Text(r.categoryLabel)
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(colorForSeverity(r.severityIndex))
                                    }
                                }
                                .padding(10)
                                .background(colors.surfaceContainer.opacity(0.6))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                        .padding(12)
                        .background(colors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.75), lineWidth: 1))

                        Text("18 STASIUN JABODETABEK")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(colors.inkMuted)

                        ForEach(vm.aqiStations) { st in
                            Button {
                                onSelectStation(st)
                            } label: {
                                HStack(spacing: 10) {
                                    Text(vm.aqiProviderFilter == .walhiIspu ? "\(st.ispu)" : "\(st.usAqi)")
                                        .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                                        .foregroundStyle(.white)
                                        .frame(width: 44, height: 34)
                                        .background(st.severityColor)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(st.name)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(colors.ink)
                                        Text(String(format: "US AQI %d · ISPU %d · PM2.5 %.1f µg/m³", st.usAqi, st.ispu, st.pm25))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(colors.inkMuted)
                                    }
                                    Spacer()
                                    Text(st.categoryLabel)
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(st.severityColor)
                                }
                                .padding(10)
                                .background(colors.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(colors.cardOuterBorder.opacity(0.65), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 18)
            }
        }
        .background(colors.canvas.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }

    private func filteredReadings(for st: AirQualityMapStation) -> [AirQualitySourceReading] {
        switch vm.aqiProviderFilter {
        case .all: return st.sourceReadings
        case .waqi: return st.sourceReadings.filter { $0.providerName.contains("AQICN") }
        case .openMeteo: return st.sourceReadings.filter { $0.providerName.contains("Open-Meteo") }
        case .walhiIspu: return st.sourceReadings.filter { $0.providerName.contains("WALHI") }
        }
    }

    private func colorForSeverity(_ idx: Int) -> Color {
        switch idx {
        case 0: return Color(hex: 0x16A34A)
        case 1: return Color(hex: 0xCA8A04)
        case 2: return Color(hex: 0xEA580C)
        case 3: return Color(hex: 0xDC2626)
        default: return Color(hex: 0x7E22CE)
        }
    }
}

// MARK: - 10. CctvLivePlayerSheet (Native AVPlayer HLS + Snapshot Auto-Refresh + Web Portal)

struct CctvLivePlayerSheet: View {
    @ObservedObject var vm: PortMapViewModel
    let camera: CctvCamera
    let colors: SiapColors
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    @State private var isLoading = true
    @State private var errorMsg: String?
    @State private var snapshotImage: UIImage?
    @State private var snapshotTask: Task<Void, Never>?
    @State private var showRename = false
    @State private var renameText = ""

    private var isFav: Bool { vm.favoriteCctvIds.contains(camera.id) }
    private var displayName: String { camera.displayName(customNames: vm.customCctvNames) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                // HUD Top Bar
                HStack(spacing: 10) {
                    Button {
                        cleanup()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Circle().fill(Color.red).frame(width: 7, height: 7)
                                Text("LIVE")
                                    .font(.system(size: 9.5, weight: .heavy))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.85))
                            .clipShape(Capsule())

                            Text(displayName)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        Text("\(camera.corridor) · \(camera.provider)")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        vm.toggleFavoriteCctv(camera.id)
                    } label: {
                        Image(systemName: isFav ? "star.fill" : "star")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(isFav ? SiapColors.brandAmber : .white)
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        renameText = displayName
                        showRename = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.85))

                // Main Player Surface
                ZStack {
                    if camera.isWebPortalCamera {
                        if let webUrl = camera.resolvedWebUrl() {
                            CctvWebPortalView(url: webUrl)
                        } else {
                            errorPlaceholder("URL portal web kamera tidak tersedia.")
                        }
                    } else if camera.isSnapshotCamera {
                        if let img = snapshotImage {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if let err = errorMsg {
                            errorPlaceholder(err)
                        } else {
                            ProgressView("Memuat snapshot Pintu Air SDA...")
                                .tint(.white)
                                .foregroundStyle(.white)
                        }
                    } else {
                        if let player {
                            VideoPlayer(player: player)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if let err = errorMsg {
                            errorPlaceholder(err)
                        } else {
                            ProgressView("Menghubungkan siaran HLS...")
                                .tint(.white)
                                .foregroundStyle(.white)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom Info & Retry Bar
                HStack(spacing: 10) {
                    Text("\(camera.categoryType.label) · \(camera.resolvedCity)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.8))
                    Spacer()
                    if let webUrl = camera.resolvedWebUrl(), camera.isWebPortalCamera {
                        Button {
                            UIApplication.shared.open(webUrl)
                        } label: {
                            Label("Buka Safari", systemImage: "safari")
                                .font(.system(size: 11.5, weight: .bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.18))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            startPlayback()
                        } label: {
                            Label("Muat Ulang", systemImage: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.18))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.85))
            }
        }
        .onAppear { startPlayback() }
        .onDisappear { cleanup() }
        .alert("Ubah Nama CCTV", isPresented: $showRename) {
            TextField("Nama tampilan kamera", text: $renameText)
            Button("Reset Bawaan") { vm.renameCctv(camera.id, newName: "") }
            Button("Batal", role: .cancel) {}
            Button("Simpan") { vm.renameCctv(camera.id, newName: renameText) }
        } message: {
            Text("Nama asli: \(camera.name)")
        }
    }

    private func errorPlaceholder(_ msg: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "video.slash.fill")
                .font(.system(size: 36))
                .foregroundStyle(.red)
            Text(msg)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Button("Coba Lagi") { startPlayback() }
                .font(.system(size: 13, weight: .bold))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(colors.secondary)
                .foregroundStyle(.white)
                .clipShape(Capsule())
        }
    }

    private func startPlayback() {
        cleanup()
        errorMsg = nil
        isLoading = true

        if camera.isWebPortalCamera {
            isLoading = false
            return
        }

        if camera.isSnapshotCamera {
            snapshotTask = Task {
                while !Task.isCancelled {
                    await fetchSnapshotOnce()
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                }
            }
            return
        }

        let raw = camera.resolvedStreamUrl
        guard let url = URL(string: raw) else {
            errorMsg = "URL stream CCTV tidak valid."
            isLoading = false
            return
        }
        let hdrs = CctvHttpHeaders.headers(for: raw)
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": hdrs])
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        p.play()
        self.player = p
        self.isLoading = false
    }

    private func fetchSnapshotOnce() async {
        guard let url = URL(string: camera.resolvedStreamUrl) else {
            await MainActor.run { errorMsg = "URL snapshot tidak valid." }
            return
        }
        var req = URLRequest(url: url)
        for (k, v) in CctvHttpHeaders.headers(for: camera.resolvedStreamUrl) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        let sess = URLSession(configuration: cfg, delegate: PermissiveTLSDelegate.shared, delegateQueue: nil)
        defer { sess.finishTasksAndInvalidate() }
        do {
            let (data, _) = try await sess.data(for: req)
            if let img = UIImage(data: data) {
                await MainActor.run {
                    self.snapshotImage = img
                    self.errorMsg = nil
                    self.isLoading = false
                }
            } else {
                await MainActor.run {
                    self.errorMsg = "Kamera snapshot sedang tidak mengirim gambar."
                }
            }
        } catch {
            await MainActor.run {
                if self.snapshotImage == nil {
                    self.errorMsg = "Gagal memuat snapshot: \(error.localizedDescription)"
                }
            }
        }
    }

    private func cleanup() {
        player?.pause()
        player = nil
        snapshotTask?.cancel()
        snapshotTask = nil
    }
}

private struct CctvWebPortalView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.isOpaque = false
        web.backgroundColor = .black
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
