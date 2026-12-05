import Foundation
import CoreLocation
import SwiftUI

// MARK: - 1. Base Layer & Navigation Enums

enum PortMapBaseLayer: String, CaseIterable, Identifiable, Codable {
    case vector = "VECTOR"
    case satelliteHybrid = "SATELLITE_HYBRID"
    case topo = "TOPO"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .vector: return "Vektor"
        case .satelliteHybrid: return "Satelit"
        case .topo: return "Topografi"
        }
    }

    var label: String {
        switch self {
        case .vector: return "Peta Vektor"
        case .satelliteHybrid: return "Satelit Hybrid"
        case .topo: return "Peta Topografi"
        }
    }

    var subtitle: String {
        switch self {
        case .vector: return "Ringan & Cepat"
        case .satelliteHybrid: return "Citra Satelit Online"
        case .topo: return "Peta Topografi Online"
        }
    }

    var icon: String {
        switch self {
        case .vector: return "map.fill"
        case .satelliteHybrid: return "globe.asia.australia.fill"
        case .topo: return "mountain.2.fill"
        }
    }
}

enum RouteVehicleMode: String, CaseIterable, Identifiable, Codable {
    case car = "CAR"
    case motorcycle = "MOTORCYCLE"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .car: return "Mobil"
        case .motorcycle: return "Motor"
        }
    }

    var icon: String {
        switch self {
        case .car: return "car.fill"
        case .motorcycle: return "bicycle"
        }
    }

    var googleMapsTravelMode: String {
        switch self {
        case .car: return "driving"
        case .motorcycle: return "two-wheeler"
        }
    }
}

enum WeatherForecastTarget: String, CaseIterable, Identifiable {
    case priok = "PRIOK"
    case myLocation = "MY_LOCATION"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .priok: return "Priok"
        case .myLocation: return "Lokasi Saya"
        }
    }
}

enum AirQualityProviderFilter: String, CaseIterable, Identifiable {
    case all = "ALL"
    case waqi = "WAQI"
    case openMeteo = "OPEN_METEO"
    case walhiIspu = "WALHI_ISPU"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .all: return "Semua"
        case .waqi: return "AQICN"
        case .openMeteo: return "Open-Meteo"
        case .walhiIspu: return "WALHI / ISPU"
        }
    }

    var fullLabel: String {
        switch self {
        case .all: return "Semua Penyedia"
        case .waqi: return "AQICN / WAQI"
        case .openMeteo: return "Open-Meteo"
        case .walhiIspu: return "WALHI DKI · WHO & ISPU"
        }
    }
}

enum CctvCategoryType: String, CaseIterable, Identifiable, Hashable {
    case arteri = "ARTERI"
    case toll = "TOLL"
    case snapshot = "SNAPSHOT"
    case web = "WEB"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .arteri: return "Arteri (HLS)"
        case .toll: return "Jalan Tol"
        case .snapshot: return "Pintu Air (SDA)"
        case .web: return "Portal Web"
        }
    }

    var shortLabel: String {
        switch self {
        case .arteri: return "Arteri"
        case .toll: return "Tol"
        case .snapshot: return "Pintu Air"
        case .web: return "Web"
        }
    }

    var icon: String {
        switch self {
        case .arteri: return "video.fill"
        case .toll: return "road.lanes"
        case .snapshot: return "drop.fill"
        case .web: return "globe"
        }
    }
}

enum CctvStatusFilter: String, CaseIterable, Identifiable, Hashable {
    case online = "ONLINE"
    case unchecked = "UNCHECKED"
    case offline = "OFFLINE"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .online: return "Aktif"
        case .unchecked: return "Belum Dicek"
        case .offline: return "Mati"
        }
    }
}

enum CctvDrawerRailTab: String, CaseIterable, Identifiable {
    case catalog = "Daftar"
    case types = "Jenis"
    case area = "Wilayah"
    case status = "Status"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .catalog: return "list.bullet"
        case .types: return "tag.fill"
        case .area: return "mappin.and.ellipse"
        case .status: return "antenna.radiowaves.left.and.right"
        }
    }
}

// MARK: - 2. PortMap Catalog Models (1:1 priok_tps_catalog.json & jabodetabek_kelurahan.json)

struct PortMapCatalog: Codable {
    let schemaVersion: Int?
    let portName: String
    let centerLat: Double
    let centerLon: Double
    let defaultZoom: Double
    let bmkgAdm4: String?
    let bmkgPortCode: String?
    let tpsList: [TpsLocation]
    let poskoList: [PoskoLocation]
    let trafficCorridors: [TrafficCorridorSpec]?

    var resolvedBmkgPortCode: String {
        let s = (bmkgPortCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "XJ001" : s
    }

    static let empty = PortMapCatalog(
        schemaVersion: 2,
        portName: "Pelabuhan Tanjung Priok",
        centerLat: -6.1055,
        centerLon: 106.8965,
        defaultZoom: 13.2,
        bmkgAdm4: "31.72.02.1001",
        bmkgPortCode: "XJ001",
        tpsList: [],
        poskoList: [],
        trafficCorridors: []
    )
}

struct TpsLocation: Codable, Identifiable, Hashable {
    let id: String
    let kodeTps: String
    let namaTps: String
    let kodeGudang: String?
    let namaGudang: String?
    let cluster: String
    let category: String?
    let lat: Double?
    let lon: Double?
    let mapsLink: String?
    let gateLat: Double?
    let gateLon: Double?
    let gateName: String?
    let accessNotes: String?
    let parkingNotes: String?
    let apdRequired: Bool?
    let aliases: [String]?
    let zoneType: String?

    var hasCoordinates: Bool { lat != nil && lon != nil }
    var targetNavLat: Double? { gateLat ?? lat }
    var targetNavLon: Double? { gateLon ?? lon }

    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var combinedCode: String {
        let k = kodeTps.trimmingCharacters(in: .whitespacesAndNewlines)
        let g = (kodeGudang ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if g.isEmpty || g.caseInsensitiveCompare(k) == .orderedSame {
            return k
        }
        return "\(k) / \(g)"
    }

    var locationTitle: String {
        let t = namaTps.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? combinedCode : t
    }

    var facilitySubtitle: String {
        let g = (namaGudang ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !g.isEmpty { return g }
        if locationTitle.caseInsensitiveCompare(combinedCode) == .orderedSame {
            return combinedCode
        }
        return "\(combinedCode) — \(locationTitle)"
    }

    /// Exact Android v2.1.1 rule: JICT & KOJA examinations default to Graha Segara (GSRA).
    var usuallyInspectedAtGraha: Bool {
        kodeTps.caseInsensitiveCompare("JICT") == .orderedSame
            || kodeTps.caseInsensitiveCompare("KOJA") == .orderedSame
    }

    var zoneBadgeLabel: String {
        switch (zoneType ?? "ZONA_PELABUHAN").uppercased() {
        case "ZONA_PELABUHAN": return "Zona Pelabuhan"
        case "GUDANG_INDEPENDEN": return "Gudang Independen"
        case "TPP": return "TPP"
        default: return zoneType ?? "Zona Pelabuhan"
        }
    }
}

struct PoskoLocation: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let building: String?
    let floor: String?
    let relatedTpsCode: String?
    let lat: Double?
    let lon: Double?
    let notes: String?

    var hasCoordinates: Bool { lat != nil && lon != nil }

    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var shortBadgeCode: String {
        let low = name.lowercased()
        if low.contains("cdc") { return "CDC" }
        if low.contains("ground") { return "GR-G" }
        if low.contains("lt. 1") || low.contains("lt 1") { return "GR-1" }
        if low.contains("koja") { return "KOJA" }
        if low.contains("npct") { return "NPCT" }
        return String(name.prefix(4)).uppercased()
    }
}

struct TrafficCorridorSpec: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let lat: Double
    let lon: Double
}

struct PlaceLabel: Codable, Identifiable, Hashable {
    var id: String { "\(name)_\(tier)" }
    let name: String
    let lat: Double
    let lon: Double
    let tier: Int
}

struct RouteOriginOption: Identifiable, Hashable {
    let id: String
    let label: String
    let subtitle: String
    let lat: Double?
    let lon: Double?
    let isGps: Bool
    let isApproximateFallback: Bool

    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

enum BerandaTpsFocusNotice: Equatable {
    case grahaDefaultSwitch(original: TpsLocation, graha: TpsLocation, viewingGraha: Bool)
    case unregisteredTps(rawName: String)
}

// MARK: - 3. CCTV Models (1:1 jakarta_cctv_catalog.json & CctvCamera.java)

struct CctvCamera: Codable, Identifiable, Hashable {
    static let defaultCamHost = "https://streetside.mugnimaestra.dev"
    static let workZoneRadiusMeters: Double = 2600.0

    let id: String
    let name: String
    let corridor: String
    let area: String
    let provider: String
    let lat: Double
    let lon: Double
    let streamUrl: String?
    let city: String?
    let district: String?
    let streamType: String?
    let webCameraId: Int?

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var resolvedStreamUrl: String {
        (streamUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var resolvedCity: String {
        let c = (city ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !c.isEmpty { return c }
        let a = area.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? "Jabodetabek" : a
    }

    var resolvedDistrict: String {
        let d = (district ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty { return d }
        let cor = corridor.trimmingCharacters(in: .whitespacesAndNewlines)
        return cor.isEmpty ? "-" : cor
    }

    var isSnapshotCamera: Bool {
        (streamType ?? "").caseInsensitiveCompare("SNAPSHOT") == .orderedSame
    }

    var isWebPortalCamera: Bool {
        (streamType ?? "").caseInsensitiveCompare("WEB_PORTAL") == .orderedSame || webCameraId != nil
    }

    var isNativeHlsCamera: Bool {
        !isSnapshotCamera && !isWebPortalCamera
    }

    var isTollCamera: Bool {
        if isSnapshotCamera || isWebPortalCamera { return false }
        let cLow = corridor.lowercased()
        let pLow = provider.lowercased()
        let nLow = name.lowercased()
        if nLow.contains("depan pintu tol") { return false }
        if cLow.contains("arteri") && !pLow.contains("bpjt") && !pLow.contains("jasa marga") {
            return false
        }
        let combined = "\(cLow) \(pLow) \(nLow)"
        let tollTokens = ["tol ", "tol-", "jorr", "bpjt", "jasa marga", "becakayu", "wiyoto", "cijago", "mbz", "borr", "sedyatmo"]
        if tollTokens.contains(where: { combined.contains($0) }) { return true }
        if pLow.contains("bina marga") && !cLow.contains("arteri") { return true }
        return false
    }

    var categoryType: CctvCategoryType {
        if isWebPortalCamera { return .web }
        if isSnapshotCamera { return .snapshot }
        return isTollCamera ? .toll : .arteri
    }

    func displayName(customNames: [String: String]) -> String {
        if let custom = customNames[id]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return name
    }

    func resolvedWebUrl(camHost: String = CctvCamera.defaultCamHost) -> URL? {
        let cleanHost = camHost.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let wid = webCameraId, !cleanHost.isEmpty {
            return URL(string: "\(cleanHost)/camera/\(wid)")
        }
        let raw = resolvedStreamUrl
        if raw.hasPrefix("https://") || raw.hasPrefix("http://") {
            return URL(string: raw)
        }
        return nil
    }

    func isWithinWorkZone(tpsList: [TpsLocation], radiusMeters: Double = CctvCamera.workZoneRadiusMeters) -> Bool {
        let degMargin = (radiusMeters / 111_000.0) + 0.004
        for tps in tpsList {
            guard let tLat = tps.lat, let tLon = tps.lon else { continue }
            if abs(lat - tLat) <= degMargin && abs(lon - tLon) <= degMargin {
                if PortMapGeoMath.haversineMeters(lat1: lat, lon1: lon, lat2: tLat, lon2: tLon) <= radiusMeters {
                    return true
                }
            }
        }
        return false
    }
}

enum PortMapGeoMath {
    static func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r1 = lat1 * .pi / 180.0
        let r2 = lat2 * .pi / 180.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(r1) * cos(r2) * sin(dLon / 2) * sin(dLon / 2)
        return asin(min(1.0, sqrt(a))) * 12_742_000.0
    }
}

// MARK: - 4. Weather, Radar, Maritime, and AQI Models

enum RainSeverityLevel: String, CaseIterable {
    case cerah = "CERAH"
    case gerimis = "GERIMIS"
    case ringan = "RINGAN"
    case deras = "DERAS"
    case badai = "BADAI"

    var label: String {
        switch self {
        case .cerah: return "Cerah / Berawan"
        case .gerimis: return "Gerimis"
        case .ringan: return "Hujan Ringan"
        case .deras: return "Hujan Deras"
        case .badai: return "Hujan Badai"
        }
    }

    var badgeColor: Color {
        switch self {
        case .cerah: return Color(hex: 0x0EA5E9)
        case .gerimis: return Color(hex: 0x38BDF8)
        case .ringan: return Color(hex: 0x2563EB)
        case .deras: return Color(hex: 0xF59E0B)
        case .badai: return Color(hex: 0xDC2626)
        }
    }

    var icon: String {
        switch self {
        case .cerah: return "sun.max.fill"
        case .gerimis: return "cloud.drizzle.fill"
        case .ringan: return "cloud.rain.fill"
        case .deras: return "cloud.heavyrain.fill"
        case .badai: return "cloud.bolt.rain.fill"
        }
    }

    static func classify(wmoCode: Int, precipMmH: Double) -> RainSeverityLevel {
        if wmoCode >= 95 || precipMmH >= 15.0 { return .badai }
        if wmoCode == 65 || wmoCode == 82 || precipMmH >= 5.0 { return .deras }
        if (61...64).contains(wmoCode) || (80...81).contains(wmoCode) || precipMmH >= 1.0 { return .ringan }
        if (51...57).contains(wmoCode) || precipMmH >= 0.15 { return .gerimis }
        return .cerah
    }
}

struct RainTimelinePoint: Identifiable, Hashable {
    var id: Int { offsetMinutes }
    let offsetMinutes: Int
    let clockWib: String
    let precipMmH: Double
    let severity: RainSeverityLevel
    let tileTemplateUrl: String?
}

struct ForecastHorizonItem: Identifiable, Hashable {
    var id: Int { offsetHours }
    let offsetHours: Int
    let label: String
    let clockWib: String
    let tempC: Double
    let precipMmH: Double
    let precipProbPct: Int
    let windKmh: Double
    let weatherCode: Int
    let severity: RainSeverityLevel
}

struct BmkgMaritimeStatus: Hashable {
    let portName: String
    let weatherDesc: String
    let waveCategory: String
    let waveRangeMeters: String
    let windSpeedKt: String
    let windDirection: String
    let robWarningActive: Bool
    let robSummary: String
    let validText: String
}

struct BmkgNowcastPolygon: Identifiable, Hashable {
    let id = UUID()
    let headline: String
    let description: String
    let effective: String
    let expires: String
    let rings: [[(Double, Double)]]

    static func == (lhs: BmkgNowcastPolygon, rhs: BmkgNowcastPolygon) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct AirQualitySourceReading: Identifiable, Hashable {
    var id: String { "\(providerName)_\(metricLabel)" }
    let providerName: String
    let metricLabel: String
    let valueText: String
    let categoryLabel: String
    let detailNote: String
    let severityIndex: Int // 0..4
}

struct AirQualityMapStation: Identifiable, Hashable {
    let id: String
    let name: String
    let lat: Double
    let lon: Double
    let usAqi: Int
    let ispu: Int
    let pm25: Double
    let pm10: Double
    let uvIndex: Double
    let provider: AirQualityProviderFilter
    let categoryLabel: String
    let severityIndex: Int
    let sourceReadings: [AirQualitySourceReading]

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var severityColor: Color {
        switch severityIndex {
        case 0: return Color(hex: 0x16A34A) // Baik
        case 1: return Color(hex: 0xCA8A04) // Sedang
        case 2: return Color(hex: 0xEA580C) // Tidak Sehat
        case 3: return Color(hex: 0xDC2626) // Sangat Tidak Sehat
        default: return Color(hex: 0x7E22CE) // Berbahaya
        }
    }
}

struct TopBarAqiSummary: Equatable {
    let label: String
    let value: Int
    let category: String
    let severityIndex: Int
    let sourceHint: String
}

struct WindGridPoint: Identifiable, Hashable {
    var id: String { "\(lat)_\(lon)" }
    let lat: Double
    let lon: Double
    let speedKmh: Double
    let directionDeg: Double
    let gustKmh: Double
}

struct TemperatureGridPoint: Identifiable, Hashable {
    var id: String { "\(lat)_\(lon)" }
    let lat: Double
    let lon: Double
    let tempC: Double
    let feelsLikeC: Double
}

struct CloudCoverGridPoint: Identifiable, Hashable {
    var id: String { "\(lat)_\(lon)" }
    let lat: Double
    let lon: Double
    let cloudCoverPct: Int
}

struct WeatherSurfaceGridBatch {
    let wind: [WindGridPoint]
    let temperature: [TemperatureGridPoint]
    let cloudCover: [CloudCoverGridPoint]
}

struct PortWeatherSnapshot {
    let fetchedAt: Date
    let updatedClockWib: String
    let locationTitle: String
    let severity: RainSeverityLevel
    let weatherCode: Int
    let temperatureC: Double
    let feelsLikeC: Double
    let precipMmH: Double
    let windSpeedKmh: Double
    let windGustKmh: Double
    let windDirectionDeg: Double
    let cloudCoverPct: Int
    let rainEtaTitle: String
    let rainEtaDetail: String
    let timeline2h: [RainTimelinePoint]
    let horizons: [ForecastHorizonItem]
    let maritime: BmkgMaritimeStatus?
    let nowcastAlerts: [BmkgNowcastPolygon]
    let radarFrameUrls: [(label: String, offsetMin: Int, urlTemplate: String)]
}

// MARK: - 5. Routing & Traffic Models

enum TrafficCongestionLevel: String {
    case lancar = "Lancar"
    case ramai = "Ramai Lancar"
    case padat = "Padat"
    case macet = "Macet"

    var color: Color {
        switch self {
        case .lancar: return Color(hex: 0x16A34A)
        case .ramai: return Color(hex: 0xCA8A04)
        case .padat: return Color(hex: 0xEA580C)
        case .macet: return Color(hex: 0xDC2626)
        }
    }
}

struct LiveRouteOption: Identifiable {
    let id = UUID()
    let index: Int
    let title: String
    let distanceMeters: Double
    let durationSeconds: Double
    let coordinates: [CLLocationCoordinate2D]
    let avoidsTolls: Bool

    var distanceText: String {
        if distanceMeters >= 1000 {
            return String(format: "%.1f km", distanceMeters / 1000.0)
        }
        return "\(Int(distanceMeters.rounded())) m"
    }

    var etaText: String {
        let mins = max(1, Int((durationSeconds / 60.0).rounded()))
        if mins >= 60 {
            return "\(mins / 60)j \(mins % 60)m"
        }
        return "\(mins) mnt"
    }
}

struct LiveRouteResult {
    let originName: String
    let destinationName: String
    let vehicleMode: RouteVehicleMode
    let options: [LiveRouteOption]
    let selectedIndex: Int

    var activeOption: LiveRouteOption? {
        guard !options.isEmpty else { return nil }
        return options[min(max(0, selectedIndex), options.count - 1)]
    }
}

// MARK: - 6. Overlapping Pin Tap Resolution

enum MapTapCandidate: Identifiable {
    case tps(TpsLocation)
    case posko(PoskoLocation)
    case cctv(CctvCamera)
    case aqi(AirQualityMapStation)

    var id: String {
        switch self {
        case .tps(let t): return "tps_\(t.id)"
        case .posko(let p): return "posko_\(p.id)"
        case .cctv(let c): return "cctv_\(c.id)"
        case .aqi(let a): return "aqi_\(a.id)"
        }
    }

    var title: String {
        switch self {
        case .tps(let t): return "\(t.kodeTps) · \(t.locationTitle)"
        case .posko(let p): return p.name
        case .cctv(let c): return c.name
        case .aqi(let a): return "AQI \(a.name) (\(a.usAqi))"
        }
    }

    var subtitle: String {
        switch self {
        case .tps(let t): return t.facilitySubtitle
        case .posko(let p): return "\(p.building ?? "Posko") · \(p.floor ?? "-")"
        case .cctv(let c): return "\(c.categoryType.shortLabel) · \(c.corridor)"
        case .aqi(let a): return "\(a.categoryLabel) · PM2.5 \(String(format: "%.1f", a.pm25)) µg/m³"
        }
    }

    var badgeIcon: String {
        switch self {
        case .tps: return "shippingbox.fill"
        case .posko: return "building.columns.fill"
        case .cctv: return "video.fill"
        case .aqi: return "aqi.medium"
        }
    }
}
