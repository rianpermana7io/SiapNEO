import Foundation
import MapKit
import CoreLocation
import Combine
import UIKit

// MARK: - 1. PortMapCatalogLoader (1:1 Port of Android v2.1.1 PortMapCatalogLoader.java)

enum PortMapCatalogLoader {
    private static func bundleURL(name: String, ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "PortMap")
    }

    static func loadCatalog() -> PortMapCatalog {
        guard let url = bundleURL(name: "priok_tps_catalog", ext: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PortMapCatalog.self, from: data) else {
            return .empty
        }
        return decoded
    }

    static func loadCctvCatalog() -> [CctvCamera] {
        guard let url = bundleURL(name: "jakarta_cctv_catalog", ext: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([CctvCamera].self, from: data) else {
            return []
        }
        return decoded
    }

    static func loadKelurahanLabels() -> [PlaceLabel] {
        guard let url = bundleURL(name: "jabodetabek_kelurahan", ext: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([PlaceLabel].self, from: data) else {
            return []
        }
        return decoded
    }

    static func loadPriokBasemapOverlays() -> [MKOverlay] {
        guard let url = bundleURL(name: "priok_basemap", ext: "geojson"),
              let data = try? Data(contentsOf: url),
              let objects = try? MKGeoJSONDecoder().decode(data) else {
            return []
        }
        var overlays: [MKOverlay] = []
        for obj in objects {
            if let feature = obj as? MKGeoJSONFeature {
                var kind = ""
                if let propsData = feature.properties,
                   let dict = try? JSONSerialization.jsonObject(with: propsData) as? [String: Any],
                   let k = dict["kind"] as? String {
                    kind = k
                }
                // Keep primary port features (coastline, pier, waterway, major roads) so MapKit stays snappy
                guard kind == "coastline" || kind == "pier" || kind == "road_major" || kind == "waterway" else {
                    continue
                }
                for geom in feature.geometry {
                    if let poly = geom as? MKPolyline {
                        poly.title = "basemap:\(kind)"
                        overlays.append(poly)
                    } else if let polygon = geom as? MKPolygon {
                        polygon.title = "basemap:\(kind)"
                        overlays.append(polygon)
                    }
                }
            }
        }
        return overlays
    }

    static func filterTps(_ list: [TpsLocation], query: String, clusterFilter: String) -> [TpsLocation] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let cf = clusterFilter.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return list.filter { tps in
            let clusterOk: Bool
            switch cf {
            case "", "ALL":
                clusterOk = true
            case "UTAMA":
                clusterOk = tps.cluster.caseInsensitiveCompare("UTAMA") == .orderedSame
            case "TPP":
                clusterOk = tps.cluster.caseInsensitiveCompare("TPP") == .orderedSame
            case "TPSL":
                clusterOk = tps.cluster.caseInsensitiveCompare("UTAMA") != .orderedSame
                    && tps.cluster.caseInsensitiveCompare("TPP") != .orderedSame
            default:
                clusterOk = tps.cluster.caseInsensitiveCompare(cf) == .orderedSame
            }
            guard clusterOk else { return false }
            if q.isEmpty { return true }
            if tps.combinedCode.uppercased().contains(q)
                || tps.locationTitle.uppercased().contains(q)
                || tps.facilitySubtitle.uppercased().contains(q)
                || tps.namaTps.uppercased().contains(q) {
                return true
            }
            if let aliases = tps.aliases, aliases.contains(where: { $0.uppercased().contains(q) }) {
                return true
            }
            return false
        }
    }

    static func findMatchingTps(rawCode: String, in list: [TpsLocation]) -> TpsLocation? {
        let q = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !q.isEmpty, q != "-" else { return nil }

        // 1. Exact kodeTps or kodeGudang
        if let hit = list.first(where: {
            $0.kodeTps.uppercased() == q || ($0.kodeGudang ?? "").uppercased() == q
        }) { return hit }

        // 2. Exact alias
        if let hit = list.first(where: { tps in
            (tps.aliases ?? []).contains(where: { $0.uppercased() == q })
        }) { return hit }

        // 3. Contains match on kode/alias/nama
        if let hit = list.first(where: { tps in
            if q.contains(tps.kodeTps.uppercased()) && tps.kodeTps.count >= 3 { return true }
            if (tps.aliases ?? []).contains(where: { $0.count >= 3 && q.contains($0.uppercased()) }) { return true }
            if tps.namaTps.count >= 3 && (q.contains(tps.namaTps.uppercased()) || tps.namaTps.uppercased().contains(q)) { return true }
            if let ng = tps.namaGudang, ng.count >= 4 && ng.uppercased().contains(q) { return true }
            return false
        }) { return hit }

        return nil
    }

    /// Exact Android v2.1.1 GrahaDefaultSwitch behavior: JICT & KOJA default to Graha Segara (GSRA) with toggle notice.
    static func resolveFocus(rawCode: String, catalog: PortMapCatalog) -> (tps: TpsLocation?, notice: BerandaTpsFocusNotice?) {
        guard let matched = findMatchingTps(rawCode: rawCode, in: catalog.tpsList) else {
            return (nil, .unregisteredTps(rawName: rawCode))
        }
        if matched.usuallyInspectedAtGraha,
           let graha = catalog.tpsList.first(where: { $0.kodeTps.caseInsensitiveCompare("GSRA") == .orderedSame }) {
            return (graha, .grahaDefaultSwitch(original: matched, graha: graha, viewingGraha: true))
        }
        return (matched, nil)
    }

    static func buildRouteOrigins(
        catalog: PortMapCatalog,
        userLat: Double?,
        userLon: Double?,
        isUserOutsideBounds: Bool
    ) -> [RouteOriginOption] {
        var origins: [RouteOriginOption] = []
        let hasLiveGps = userLat != nil && userLon != nil && !isUserOutsideBounds
        let gpsSub: String
        if hasLiveGps {
            gpsSub = "Koordinat GPS aktif"
        } else if isUserOutsideBounds {
            gpsSub = "Di luar jangkauan peta (pakai pusat Priok)"
        } else {
            gpsSub = "Menunggu GPS (sementara pusat Priok)"
        }
        origins.append(RouteOriginOption(
            id: "gps_user",
            label: "Lokasi Saya (GPS)",
            subtitle: gpsSub,
            lat: hasLiveGps ? userLat : catalog.centerLat,
            lon: hasLiveGps ? userLon : catalog.centerLon,
            isGps: true,
            isApproximateFallback: !hasLiveGps
        ))

        for posko in catalog.poskoList {
            let related = catalog.tpsList.first {
                $0.kodeTps.caseInsensitiveCompare(posko.relatedTpsCode ?? "") == .orderedSame
            }
            let lat = posko.lat ?? related?.targetNavLat
            let lon = posko.lon ?? related?.targetNavLon
            let approx = !posko.hasCoordinates && lat != nil
            let sub: String
            if posko.hasCoordinates {
                let b = posko.building ?? "Posko"
                let f = (posko.floor ?? "").isEmpty || posko.floor == "-" ? "" : " • \(posko.floor!)"
                sub = "\(b)\(f)"
            } else if approx {
                sub = "Sementara pakai titik \(posko.relatedTpsCode ?? "-")"
            } else {
                sub = "Koordinat posko belum diisi"
            }
            origins.append(RouteOriginOption(
                id: posko.id,
                label: posko.name,
                subtitle: sub,
                lat: lat,
                lon: lon,
                isGps: false,
                isApproximateFallback: approx
            ))
        }
        return origins
    }
}

// MARK: - 2. CctvUserPrefsStore & CctvAvailabilityProber (1:1 Port of Android v2.1.1)

final class CctvUserPrefsStore {
    static let shared = CctvUserPrefsStore()

    private let favKey = "siapneo_v21_cctv_favorites"
    private let namesKey = "siapneo_v21_cctv_custom_names"
    private let statusKey = "siapneo_v21_cctv_probe_statuses"

    func loadFavorites() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: favKey) ?? [])
    }

    func saveFavorites(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: favKey)
    }

    func loadCustomNames() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String] ?? [:]
    }

    func saveCustomNames(_ map: [String: String]) {
        UserDefaults.standard.set(map, forKey: namesKey)
    }

    func loadProbeStatuses() -> [String: Bool] {
        UserDefaults.standard.dictionary(forKey: statusKey) as? [String: Bool] ?? [:]
    }

    func saveProbeStatuses(_ map: [String: Bool]) {
        UserDefaults.standard.set(map, forKey: statusKey)
    }
}

enum CctvHttpHeaders {
    static let userAgent = "Mozilla/5.0 (Linux; Android 14) SIAP-NEO/2.1"

    static func headers(for urlString: String) -> [String: String] {
        var hdrs: [String: String] = ["User-Agent": userAgent]
        let low = urlString.lowercased()
        if low.contains("bekasikota.go.id") {
            hdrs["Referer"] = "https://bekasikota.go.id/"
        } else if low.contains("jakarta.go.id") {
            hdrs["Referer"] = "https://jakcctv.jakarta.go.id/"
        } else if low.contains("depok.go.id") {
            hdrs["Referer"] = "https://dishub.depok.go.id/"
        } else if low.contains("dpuprkotang.info") {
            hdrs["Referer"] = "https://cctv.dpuprkotang.info/"
        }
        return hdrs
    }
}

actor CctvAvailabilityProber {
    static let shared = CctvAvailabilityProber()

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 7
        cfg.timeoutIntervalForResource = 9
        cfg.httpShouldSetCookies = true
        cfg.httpCookieAcceptPolicy = .always
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        return URLSession(configuration: cfg, delegate: PermissiveTLSDelegate.shared, delegateQueue: nil)
    }()

    func probeSingle(_ camera: CctvCamera) async -> Bool {
        if camera.isWebPortalCamera {
            return camera.resolvedWebUrl() != nil
        }
        let raw = camera.resolvedStreamUrl
        guard let url = URL(string: raw) else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        for (k, v) in CctvHttpHeaders.headers(for: raw) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return false }
            if http.statusCode == 429 { return true }
            guard (200...299).contains(http.statusCode), data.count > 16 else { return false }
            if camera.isSnapshotCamera {
                let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                return ct.contains("image/") || data.count > 1024
            } else {
                let prefix = String(data: data.prefix(512), encoding: .utf8) ?? ""
                return prefix.contains("#EXTM3U")
            }
        } catch {
            return false
        }
    }

    func probeBatch(_ cameras: [CctvCamera], concurrency: Int = 8) async -> [String: Bool] {
        var results: [String: Bool] = [:]
        let batch = Array(cameras.prefix(80))
        await withTaskGroup(of: (String, Bool).self) { group in
            var idx = 0
            let initial = min(concurrency, batch.count)
            while idx < initial {
                let cam = batch[idx]
                idx += 1
                group.addTask { (cam.id, await self.probeSingle(cam)) }
            }
            while let (id, ok) = await group.next() {
                results[id] = ok
                if idx < batch.count {
                    let cam = batch[idx]
                    idx += 1
                    group.addTask { (cam.id, await self.probeSingle(cam)) }
                }
            }
        }
        return results
    }
}

// MARK: - 3. PortWeatherService (Open-Meteo + BMKG Maritime/Nowcast + RainViewer + 3-Source AQI/ISPU)

actor PortWeatherService {
    static let shared = PortWeatherService()

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 14
        cfg.timeoutIntervalForResource = 22
        return URLSession(configuration: cfg, delegate: PermissiveTLSDelegate.shared, delegateQueue: nil)
    }()

    /// Exact 18 Jabodetabek AQI stations from Android v2.1.1 PortWeatherRepository.AIR_QUALITY_GRID_STATIONS
    static let airQualityStationsSpec: [(name: String, lat: Double, lon: Double)] = [
        ("Tanjung Priok", -6.1055, 106.8965),
        ("Ancol", -6.1255, 106.8425),
        ("Sunter", -6.1460, 106.8745),
        ("Kelapa Gading", -6.1580, 106.9065),
        ("Cilincing", -6.1120, 106.9400),
        ("Pluit", -6.1180, 106.7920),
        ("Cakung", -6.1850, 106.9420),
        ("Jakpus / Monas", -6.1754, 106.8272),
        ("Jakbar / Grogol", -6.1670, 106.7900),
        ("Jaksel / Kuningan", -6.2350, 106.8300),
        ("Kota Bekasi", -6.2383, 106.9756),
        ("Kota Tangerang", -6.1783, 106.6319),
        ("Tangerang Selatan", -6.3010, 106.7120),
        ("Tigaraksa", -6.2610, 106.4800),
        ("Kota Depok", -6.4025, 106.7942),
        ("Kota Bogor", -6.5971, 106.8060),
        ("Cikarang", -6.2860, 107.1520),
        ("Karawang", -6.3227, 107.3376)
    ]

    /// Exact 25 Jabodetabek surface grid points from Android v2.1.1 PortWeatherRepository.WIND_GRID_COORDS
    static let surfaceGridCoords: [(lat: Double, lon: Double)] = [
        (-5.92, 106.42), (-5.92, 106.67), (-5.95, 106.90), (-5.95, 107.16), (-5.94, 107.42),
        (-6.11, 106.42), (-6.11, 106.68), (-6.1055, 106.8965), (-6.11, 107.16), (-6.12, 107.42),
        (-6.26, 106.42), (-6.24, 106.68), (-6.21, 106.86), (-6.25, 107.14), (-6.27, 107.42),
        (-6.44, 106.44), (-6.42, 106.68), (-6.40, 106.87), (-6.42, 107.14), (-6.44, 107.42),
        (-6.66, 106.45), (-6.64, 106.68), (-6.60, 106.82), (-6.62, 107.12), (-6.64, 107.40)
    ]

    /// Exact Indonesian Permen LHK 14/2020 ISPU formula from PM2.5 (µg/m³)
    static func computeIspuFromPm25(_ pm25: Double) -> Int {
        let v = max(0.0, pm25)
        let raw: Double
        if v <= 15.5 {
            raw = (v / 15.5) * 50.0
        } else if v <= 55.4 {
            raw = 50.0 + ((v - 15.5) / 39.9) * 50.0
        } else if v <= 150.4 {
            raw = 100.0 + ((v - 55.4) / 95.0) * 100.0
        } else if v <= 250.4 {
            raw = 200.0 + ((v - 150.4) / 100.0) * 100.0
        } else {
            raw = min(500.0, 300.0 + ((v - 250.4) / 249.6) * 200.0)
        }
        return max(0, min(500, Int(raw.rounded())))
    }

    static func aqiSeverity(value: Int) -> (index: Int, label: String) {
        switch value {
        case ...50: return (0, "Baik")
        case 51...100: return (1, "Sedang")
        case 101...150: return (2, "Tidak Sehat")
        case 151...200: return (3, "Sangat Tidak Sehat")
        default: return (4, "Berbahaya")
        }
    }

    static func whoSeverity(pm25: Double) -> (index: Int, label: String) {
        if pm25 <= 15.0 { return (0, "Sesuai WHO") }
        if pm25 <= 35.0 { return (1, "Di Atas WHO") }
        if pm25 <= 55.0 { return (2, "Tidak Sehat") }
        if pm25 <= 150.0 { return (3, "Sangat Buruk") }
        return (4, "Berbahaya")
    }

    private func fetchData(_ urlString: String) async -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.setValue("SIAP-NEO/2.1.1 (iOS)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return data
        } catch {
            return nil
        }
    }

    func fetchPortWeather(
        lat: Double,
        lon: Double,
        locationTitle: String,
        includePriokBmkg: Bool,
        bmkgPortCode: String = "XJ001"
    ) async -> PortWeatherSnapshot? {
        async let openMeteoTask = fetchOpenMeteoForecast(lat: lat, lon: lon)
        async let radarFramesTask = fetchRainViewerFrames()
        async let bmkgMaritimeTask: BmkgMaritimeStatus? = includePriokBmkg ? fetchBmkgMaritime(portCode: bmkgPortCode) : nil
        async let bmkgAlertsTask: [BmkgNowcastPolygon] = includePriokBmkg ? fetchBmkgNowcastAlerts() : []

        let om = await openMeteoTask
        let radarFrames = await radarFramesTask
        let maritime = await bmkgMaritimeTask
        let alerts = await bmkgAlertsTask

        guard let om else { return nil }

        let now = Date()
        let wibFmt = SiapCrypto.wibFormatter("HH:mm")
        let updatedClock = wibFmt.string(from: now)

        // Build 2-hour timeline (every 15 min) merged with RainViewer radar frame templates
        var timeline: [RainTimelinePoint] = []
        for (idx, step) in om.timeline15m.prefix(9).enumerated() {
            let offMin = idx * 15
            let frameUrl = radarFrames.isEmpty ? nil : radarFrames[min(idx, radarFrames.count - 1)].urlTemplate
            timeline.append(RainTimelinePoint(
                offsetMinutes: offMin,
                clockWib: wibFmt.string(from: now.addingTimeInterval(TimeInterval(offMin * 60))),
                precipMmH: step.precip,
                severity: RainSeverityLevel.classify(wmoCode: step.code, precipMmH: step.precip),
                tileTemplateUrl: frameUrl
            ))
        }
        if timeline.isEmpty {
            timeline = [
                RainTimelinePoint(
                    offsetMinutes: 0,
                    clockWib: updatedClock,
                    precipMmH: om.precipMmH,
                    severity: RainSeverityLevel.classify(wmoCode: om.weatherCode, precipMmH: om.precipMmH),
                    tileTemplateUrl: radarFrames.last?.urlTemplate
                )
            ]
        }

        // Compute Rain ETA summary
        let (etaTitle, etaDetail) = buildRainEtaSummary(timeline: timeline, locationTitle: locationTitle)

        return PortWeatherSnapshot(
            fetchedAt: now,
            updatedClockWib: updatedClock,
            locationTitle: locationTitle,
            severity: RainSeverityLevel.classify(wmoCode: om.weatherCode, precipMmH: om.precipMmH),
            weatherCode: om.weatherCode,
            temperatureC: om.tempC,
            feelsLikeC: om.feelsLikeC,
            precipMmH: om.precipMmH,
            windSpeedKmh: om.windSpeed,
            windGustKmh: om.windGust,
            windDirectionDeg: om.windDir,
            cloudCoverPct: om.cloudCover,
            rainEtaTitle: etaTitle,
            rainEtaDetail: etaDetail,
            timeline2h: timeline,
            horizons: om.horizons,
            maritime: maritime,
            nowcastAlerts: alerts,
            radarFrameUrls: radarFrames
        )
    }

    private func buildRainEtaSummary(timeline: [RainTimelinePoint], locationTitle: String) -> (String, String) {
        if let first = timeline.first, first.severity != .cerah {
            if let dry = timeline.dropFirst().first(where: { $0.severity == .cerah }) {
                return ("\(first.severity.label) berlangsung", "Diperkirakan reda sekitar \(dry.clockWib) WIB di \(locationTitle)")
            }
            return ("\(first.severity.label) berlangsung", "Berpotensi berlanjut hingga +2 jam di \(locationTitle)")
        }
        if let upcoming = timeline.dropFirst().first(where: { $0.severity != .cerah }) {
            return ("Potensi \(upcoming.severity.label.lowercased()) +\(upcoming.offsetMinutes) mnt", "Mulai sekitar \(upcoming.clockWib) WIB (\(String(format: "%.1f", upcoming.precipMmH)) mm/j)")
        }
        return ("Tidak ada hujan terdeteksi", "Kondisi relatif aman untuk 2 jam ke depan di \(locationTitle)")
    }

    // MARK: Open-Meteo Forecast

    private struct OpenMeteoParsed {
        let tempC: Double
        let feelsLikeC: Double
        let precipMmH: Double
        let weatherCode: Int
        let windSpeed: Double
        let windGust: Double
        let windDir: Double
        let cloudCover: Int
        let timeline15m: [(precip: Double, code: Int)]
        let horizons: [ForecastHorizonItem]
    }

    private func fetchOpenMeteoForecast(lat: Double, lon: Double) async -> OpenMeteoParsed? {
        let url = String(
            format: "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,apparent_temperature,precipitation,weather_code,wind_speed_10m,wind_direction_10m,wind_gusts_10m,cloud_cover&minutely_15=precipitation,weather_code&hourly=temperature_2m,precipitation,precipitation_probability,weather_code,wind_speed_10m&forecast_days=4&timezone=Asia%%2FJakarta",
            lat, lon
        )
        guard let data = await fetchData(url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let current = root["current"] as? [String: Any] ?? [:]
        let tempC = (current["temperature_2m"] as? NSNumber)?.doubleValue ?? 30.0
        let feels = (current["apparent_temperature"] as? NSNumber)?.doubleValue ?? tempC
        let precip = (current["precipitation"] as? NSNumber)?.doubleValue ?? 0.0
        let code = (current["weather_code"] as? NSNumber)?.intValue ?? 1
        let windSpd = (current["wind_speed_10m"] as? NSNumber)?.doubleValue ?? 0.0
        let windGust = (current["wind_gusts_10m"] as? NSNumber)?.doubleValue ?? windSpd
        let windDir = (current["wind_direction_10m"] as? NSNumber)?.doubleValue ?? 0.0
        let cloud = (current["cloud_cover"] as? NSNumber)?.intValue ?? 0

        // Parse minutely_15 starting from current WIB time
        var t15: [(Double, Int)] = []
        if let m15 = root["minutely_15"] as? [String: Any],
           let times = m15["time"] as? [String],
           let precips = m15["precipitation"] as? [NSNumber],
           let codes = m15["weather_code"] as? [NSNumber] {
            let nowStr = SiapCrypto.wibFormatter("yyyy-MM-dd'T'HH:mm").string(from: Date())
            let startIdx = times.firstIndex(where: { $0 >= nowStr }) ?? 0
            for i in startIdx..<min(times.count, startIdx + 9) {
                let p = i < precips.count ? precips[i].doubleValue * 4.0 : 0.0 // 15-min mm -> mm/h
                let c = i < codes.count ? codes[i].intValue : code
                t15.append((p, c))
            }
        }

        // Parse hourly forecast horizons (+1j, +3j, +6j, +12j, +24j, +48j, +72j)
        var horizons: [ForecastHorizonItem] = []
        if let hr = root["hourly"] as? [String: Any],
           let times = hr["time"] as? [String],
           let temps = hr["temperature_2m"] as? [NSNumber],
           let precs = hr["precipitation"] as? [NSNumber],
           let probs = hr["precipitation_probability"] as? [NSNumber],
           let codes = hr["weather_code"] as? [NSNumber],
           let winds = hr["wind_speed_10m"] as? [NSNumber] {
            let nowHour = SiapCrypto.wibFormatter("yyyy-MM-dd'T'HH:00").string(from: Date())
            let baseIdx = times.firstIndex(where: { $0 >= nowHour }) ?? 0
            let offsets: [(Int, String)] = [(1, "+1 Jam"), (3, "+3 Jam"), (6, "+6 Jam"), (12, "+12 Jam"), (24, "Besok"), (48, "+2 Hari"), (72, "+3 Hari")]
            for (h, lbl) in offsets {
                let idx = baseIdx + h
                guard idx < times.count else { continue }
                let tVal = idx < temps.count ? temps[idx].doubleValue : tempC
                let pVal = idx < precs.count ? precs[idx].doubleValue : 0.0
                let prVal = idx < probs.count ? probs[idx].intValue : 0
                let cVal = idx < codes.count ? codes[idx].intValue : code
                let wVal = idx < winds.count ? winds[idx].doubleValue : windSpd
                let timeStr = times[idx]
                let hhmm = timeStr.count >= 16 ? String(timeStr.suffix(5)) : timeStr
                horizons.append(ForecastHorizonItem(
                    offsetHours: h,
                    label: lbl,
                    clockWib: "\(hhmm) WIB",
                    tempC: tVal,
                    precipMmH: pVal,
                    precipProbPct: prVal,
                    windKmh: wVal,
                    weatherCode: cVal,
                    severity: RainSeverityLevel.classify(wmoCode: cVal, precipMmH: pVal)
                ))
            }
        }

        return OpenMeteoParsed(
            tempC: tempC,
            feelsLikeC: feels,
            precipMmH: precip,
            weatherCode: code,
            windSpeed: windSpd,
            windGust: windGust,
            windDir: windDir,
            cloudCover: cloud,
            timeline15m: t15,
            horizons: horizons
        )
    }

    // MARK: RainViewer Free Live Rain Radar Frames (Past + Nowcast)

    func fetchRainViewerFrames() async -> [(label: String, offsetMin: Int, urlTemplate: String)] {
        guard let data = await fetchData("https://api.rainviewer.com/public/weather-maps.json"),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let host = root["host"] as? String,
              let radar = root["radar"] as? [String: Any] else {
            return []
        }
        var items: [(label: String, offsetMin: Int, urlTemplate: String)] = []
        let wibFmt = SiapCrypto.wibFormatter("HH:mm")
        let nowEpoch = Int(Date().timeIntervalSince1970)

        let past = (radar["past"] as? [[String: Any]] ?? []).suffix(4)
        let nowcast = (radar["nowcast"] as? [[String: Any]] ?? [])
        let combined = Array(past) + nowcast
        for entry in combined {
            guard let path = entry["path"] as? String,
                  let ts = entry["time"] as? Int else { continue }
            let diffMin = Int((Double(ts - nowEpoch) / 60.0).rounded())
            let date = Date(timeIntervalSince1970: TimeInterval(ts))
            let lbl = wibFmt.string(from: date)
            let template = "\(host)\(path)/256/{z}/{x}/{y}/4/1_1.png"
            items.append((label: lbl, offsetMin: diffMin, urlTemplate: template))
        }
        return items
    }

    // MARK: BMKG Maritime Pelabuhan (XJ001 Tanjung Priok)

    private func fetchBmkgMaritime(portCode: String) async -> BmkgMaritimeStatus? {
        let url = "https://dataweb.bmkg.go.id/maritim/fisp/multi-api/pelabuhan/\(portCode)"
        guard let data = await fetchData(url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let nameObj = root["name"] as? [String: Any]
        let portName = (nameObj?["id"] as? String) ?? "Pelabuhan Tanjung Priok"
        let day1Arr = root["forecast_day1"] as? [[String: Any]]
        let first = day1Arr?.first ?? [:]

        func str(_ keys: [String], default def: String = "-") -> String {
            for k in keys {
                if let v = first[k] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty { return v }
                if let n = first[k] as? NSNumber { return "\(n)" }
            }
            return def
        }

        let weatherDesc = str(["weather_desc", "weather", "cuaca"], default: "Berawan")
        let waveCat = str(["wave_cat", "wave_category", "gelombang_kat"], default: "Tenang")
        let waveRange = str(["wave_desc", "wave_height", "tinggi_gelombang"], default: "0.1 - 0.5 m")
        let windFrom = str(["wind_from", "arah_angin"], default: "-")
        let windMin = str(["wind_speed_min", "wind_speed"], default: "")
        let windMax = str(["wind_speed_max"], default: "")
        let windKt = !windMax.isEmpty && !windMin.isEmpty ? "\(windMin)–\(windMax) kt" : (windMin.isEmpty ? "-" : "\(windMin) kt")
        let valid = str(["valid_from", "valid_to", "time_desc"], default: "Prakiraan Hari Ini")
        let warningDesc = str(["warning_desc", "peringatan"], default: "")
        let robActive = warningDesc.lowercased().contains("rob") || warningDesc.lowercased().contains("pasang")

        return BmkgMaritimeStatus(
            portName: portName,
            weatherDesc: weatherDesc,
            waveCategory: waveCat,
            waveRangeMeters: waveRange,
            windSpeedKt: windKt,
            windDirection: windFrom,
            robWarningActive: robActive,
            robSummary: robActive ? warningDesc : "Tidak ada peringatan rob aktif",
            validText: valid
        )
    }

    // MARK: BMKG Nowcast Alerts (DKI Jakarta / Priok CAP XML)

    private func fetchBmkgNowcastAlerts() async -> [BmkgNowcastPolygon] {
        guard let rssData = await fetchData("https://www.bmkg.go.id/alerts/nowcast/id"),
              let rss = String(data: rssData, encoding: .utf8) else {
            return []
        }
        // Look for DKI Jakarta CAP XML link inside BMKG RSS feed
        let itemPattern = #"<item>([\s\S]*?)</item>"#
        guard let itemRegex = try? NSRegularExpression(pattern: itemPattern, options: .caseInsensitive) else { return [] }
        let ns = rss as NSString
        let matches = itemRegex.matches(in: rss, range: NSRange(location: 0, length: ns.length))
        var capLinks: [String] = []
        for m in matches {
            let block = ns.substring(with: m.range(at: 1))
            let low = block.lowercased()
            if low.contains("jakarta") || low.contains("priok") || low.contains("jabodetabek") {
                if let link = extractXmlTag("link", from: block), link.hasPrefix("http") {
                    capLinks.append(link)
                }
            }
        }
        var results: [BmkgNowcastPolygon] = []
        for link in capLinks.prefix(2) {
            guard let capData = await fetchData(link),
                  let xml = String(data: capData, encoding: .utf8) else { continue }
            let headline = extractXmlTag("headline", from: xml) ?? extractXmlTag("event", from: xml) ?? "Peringatan Dini Cuaca BMKG"
            let desc = extractXmlTag("description", from: xml) ?? ""
            let effective = extractXmlTag("effective", from: xml) ?? ""
            let expires = extractXmlTag("expires", from: xml) ?? ""
            let rings = extractCapPolygons(from: xml)
            results.append(BmkgNowcastPolygon(
                headline: headline,
                description: desc,
                effective: effective,
                expires: expires,
                rings: rings
            ))
        }
        return results
    }

    private func extractXmlTag(_ tag: String, from xml: String) -> String? {
        let pat = "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>"
        guard let rx = try? NSRegularExpression(pattern: pat, options: .caseInsensitive),
              let m = rx.firstMatch(in: xml, range: NSRange(location: 0, length: (xml as NSString).length)) else {
            return nil
        }
        return (xml as NSString).substring(with: m.range(at: 1))
            .replacingOccurrences(of: "<![CDATA[", with: "")
            .replacingOccurrences(of: "]]>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractCapPolygons(from xml: String) -> [[(Double, Double)]] {
        let pat = "<polygon>([\\s\\S]*?)</polygon>"
        guard let rx = try? NSRegularExpression(pattern: pat, options: .caseInsensitive) else { return [] }
        let ns = xml as NSString
        var out: [[(Double, Double)]] = []
        for m in rx.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            var ring: [(Double, Double)] = []
            for pair in raw.split(separator: " ") {
                let parts = pair.split(separator: ",")
                if parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) {
                    ring.append((lat, lon))
                }
            }
            if ring.count >= 3 { out.append(ring) }
        }
        return out
    }

    // MARK: 25-Point Surface Weather Grids (Wind, Temp, Cloud Cover)

    func fetchSurfaceGridBatch() async -> WeatherSurfaceGridBatch {
        let lats = Self.surfaceGridCoords.map { String(format: "%.4f", $0.lat) }.joined(separator: ",")
        let lons = Self.surfaceGridCoords.map { String(format: "%.4f", $0.lon) }.joined(separator: ",")
        let url = "https://api.open-meteo.com/v1/forecast?latitude=\(lats)&longitude=\(lons)&current=temperature_2m,apparent_temperature,wind_speed_10m,wind_direction_10m,wind_gusts_10m,cloud_cover&timezone=Asia%2FJakarta"
        guard let data = await fetchData(url),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return WeatherSurfaceGridBatch(wind: [], temperature: [], cloudCover: [])
        }
        var winds: [WindGridPoint] = []
        var temps: [TemperatureGridPoint] = []
        var clouds: [CloudCoverGridPoint] = []

        for (idx, item) in arr.enumerated() {
            guard idx < Self.surfaceGridCoords.count,
                  let cur = item["current"] as? [String: Any] else { continue }
            let coord = Self.surfaceGridCoords[idx]
            let wSpd = (cur["wind_speed_10m"] as? NSNumber)?.doubleValue ?? 0
            let wDir = (cur["wind_direction_10m"] as? NSNumber)?.doubleValue ?? 0
            let wGst = (cur["wind_gusts_10m"] as? NSNumber)?.doubleValue ?? wSpd
            let t2m = (cur["temperature_2m"] as? NSNumber)?.doubleValue ?? 30
            let feels = (cur["apparent_temperature"] as? NSNumber)?.doubleValue ?? t2m
            let cld = (cur["cloud_cover"] as? NSNumber)?.intValue ?? 0

            winds.append(WindGridPoint(lat: coord.lat, lon: coord.lon, speedKmh: wSpd, directionDeg: wDir, gustKmh: wGst))
            temps.append(TemperatureGridPoint(lat: coord.lat, lon: coord.lon, tempC: t2m, feelsLikeC: feels))
            clouds.append(CloudCoverGridPoint(lat: coord.lat, lon: coord.lon, cloudCoverPct: cld))
        }
        return WeatherSurfaceGridBatch(wind: winds, temperature: temps, cloudCover: clouds)
    }

    // MARK: 3-Source AQI / ISPU (Open-Meteo + WALHI DKI / Permen LHK 14/2020 + AQICN/WAQI)

    func fetchAirQualityStations(waqiToken: String = "demo") async -> [AirQualityMapStation] {
        let lats = Self.airQualityStationsSpec.map { String(format: "%.4f", $0.lat) }.joined(separator: ",")
        let lons = Self.airQualityStationsSpec.map { String(format: "%.4f", $0.lon) }.joined(separator: ",")
        let omUrl = "https://air-quality-api.open-meteo.com/v1/air-quality?latitude=\(lats)&longitude=\(lons)&current=us_aqi,pm2_5,pm10,uv_index&timezone=Asia%2FJakarta"

        async let omDataTask = fetchData(omUrl)
        async let waqiPriokTask = fetchWaqiReading(lat: -6.1055, lon: 106.8965, token: waqiToken)

        let omData = await omDataTask
        let waqiPriok = await waqiPriokTask

        guard let omData,
              let arr = try? JSONSerialization.jsonObject(with: omData) as? [[String: Any]] else {
            return []
        }

        var stations: [AirQualityMapStation] = []
        for (idx, item) in arr.enumerated() {
            guard idx < Self.airQualityStationsSpec.count,
                  let cur = item["current"] as? [String: Any] else { continue }
            let spec = Self.airQualityStationsSpec[idx]
            let usAqi = (cur["us_aqi"] as? NSNumber)?.intValue ?? 0
            let pm25 = (cur["pm2_5"] as? NSNumber)?.doubleValue ?? 0
            let pm10 = (cur["pm10"] as? NSNumber)?.doubleValue ?? 0
            let uv = (cur["uv_index"] as? NSNumber)?.doubleValue ?? 0
            let ispu = Self.computeIspuFromPm25(pm25)
            let sev = Self.aqiSeverity(value: usAqi)
            let whoSev = Self.whoSeverity(pm25: pm25)
            let whoRatio = pm25 / 15.0

            var readings: [AirQualitySourceReading] = []
            if idx == 0, let wq = waqiPriok {
                let wqSev = Self.aqiSeverity(value: wq.aqi)
                readings.append(AirQualitySourceReading(
                    providerName: "AQICN / WAQI",
                    metricLabel: "US AQI",
                    valueText: "\(wq.aqi)",
                    categoryLabel: wqSev.label,
                    detailNote: "\(wq.stationName) • Dominan \(wq.dominantPol.uppercased())",
                    severityIndex: wqSev.index
                ))
            }
            readings.append(AirQualitySourceReading(
                providerName: "Open-Meteo",
                metricLabel: "US AQI",
                valueText: "\(usAqi)",
                categoryLabel: sev.label,
                detailNote: String(format: "PM2.5 %.1f µg/m³ • PM10 %.1f µg/m³", pm25, pm10),
                severityIndex: sev.index
            ))
            readings.append(AirQualitySourceReading(
                providerName: "WALHI DKI / WHO",
                metricLabel: "ISPU",
                valueText: "\(ispu)",
                categoryLabel: whoSev.label,
                detailNote: String(format: "ISPU %d (KLHK) • %.1fx batas WHO (15 µg/m³)", ispu, whoRatio),
                severityIndex: whoSev.index
            ))

            stations.append(AirQualityMapStation(
                id: "aqi_\(idx)",
                name: spec.name,
                lat: spec.lat,
                lon: spec.lon,
                usAqi: usAqi,
                ispu: ispu,
                pm25: pm25,
                pm10: pm10,
                uvIndex: uv,
                provider: .openMeteo,
                categoryLabel: sev.label,
                severityIndex: sev.index,
                sourceReadings: readings
            ))
        }
        return stations
    }

    private func fetchWaqiReading(lat: Double, lon: Double, token: String) async -> (aqi: Int, stationName: String, dominantPol: String)? {
        let tk = token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "demo" : token
        let url = String(format: "https://api.waqi.info/feed/geo:%.4f;%.4f/?token=%@", lat, lon, tk)
        guard let data = await fetchData(url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["status"] as? String) == "ok",
              let d = root["data"] as? [String: Any],
              let aqi = (d["aqi"] as? NSNumber)?.intValue else {
            return nil
        }
        let cityObj = d["city"] as? [String: Any]
        let stName = (cityObj?["name"] as? String) ?? "Stasiun AQICN"
        let dom = (d["dominentpol"] as? String) ?? "pm25"
        return (aqi, stName, dom)
    }
}

// MARK: - 4. PortRoutingService (Native Apple MKDirections + Google Maps / Apple Maps Launchers)

enum PortRoutingService {
    static func calculateRoutes(
        from origin: RouteOriginOption,
        to tps: TpsLocation,
        vehicleMode: RouteVehicleMode
    ) async -> LiveRouteResult? {
        guard let oCoord = origin.coordinate,
              let dLat = tps.targetNavLat,
              let dLon = tps.targetNavLon else { return nil }
        let dCoord = CLLocationCoordinate2D(latitude: dLat, longitude: dLon)

        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: oCoord))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: dCoord))
        req.transportType = .automobile
        req.requestsAlternateRoutes = true
        req.tollPreference = (vehicleMode == .motorcycle) ? .avoid : .any

        do {
            let resp = try await MKDirections(request: req).calculate()
            let options: [LiveRouteOption] = resp.routes.prefix(3).enumerated().map { idx, route in
                var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: route.polyline.pointCount)
                route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: route.polyline.pointCount))
                let title = route.name.isEmpty ? "Rute \(idx + 1)" : "via \(route.name)"
                return LiveRouteOption(
                    index: idx,
                    title: title,
                    distanceMeters: route.distance,
                    durationSeconds: route.expectedTravelTime,
                    coordinates: coords,
                    avoidsTolls: vehicleMode == .motorcycle
                )
            }
            if !options.isEmpty {
                return LiveRouteResult(
                    originName: origin.label,
                    destinationName: "\(tps.kodeTps) · \(tps.locationTitle)",
                    vehicleMode: vehicleMode,
                    options: options,
                    selectedIndex: 0
                )
            }
        } catch {
            // Fallback straight-line estimate if directions unavailable
        }

        let straightMeters = PortMapGeoMath.haversineMeters(
            lat1: oCoord.latitude, lon1: oCoord.longitude,
            lat2: dCoord.latitude, lon2: dCoord.longitude
        )
        let roadEstMeters = max(250, straightMeters * 1.35)
        let speedMps: Double = vehicleMode == .motorcycle ? 7.5 : 6.0
        let opt = LiveRouteOption(
            index: 0,
            title: "Estimasi Jarak Langsung",
            distanceMeters: roadEstMeters,
            durationSeconds: roadEstMeters / speedMps,
            coordinates: [oCoord, dCoord],
            avoidsTolls: vehicleMode == .motorcycle
        )
        return LiveRouteResult(
            originName: origin.label,
            destinationName: "\(tps.kodeTps) · \(tps.locationTitle)",
            vehicleMode: vehicleMode,
            options: [opt],
            selectedIndex: 0
        )
    }

    @MainActor
    static func openGoogleMaps(origin: RouteOriginOption?, to tps: TpsLocation, mode: RouteVehicleMode) {
        if let dLat = tps.targetNavLat, let dLon = tps.targetNavLon {
            let dest = String(format: "%.6f,%.6f", dLat, dLon)
            var urlStr = "https://www.google.com/maps/dir/?api=1&destination=\(dest)&travelmode=\(mode.googleMapsTravelMode)"
            if let o = origin, !o.isGps, let oLat = o.lat, let oLon = o.lon {
                urlStr += String(format: "&origin=%.6f,%.6f", oLat, oLon)
            }
            if let url = URL(string: urlStr) {
                UIApplication.shared.open(url)
                return
            }
        }
        if let link = tps.mapsLink, !link.isEmpty, let url = URL(string: link) {
            UIApplication.shared.open(url)
        }
    }

    @MainActor
    static func openGoogleMapsSearch(query: String) {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        if let url = URL(string: "https://www.google.com/maps/search/?api=1&query=\(encoded)+Tanjung+Priok") {
            UIApplication.shared.open(url)
        }
    }

    @MainActor
    static func openAppleMaps(to tps: TpsLocation) {
        guard let dLat = tps.targetNavLat, let dLon = tps.targetNavLon else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: dLat, longitude: dLon)))
        item.name = "\(tps.kodeTps) - \(tps.locationTitle)"
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }
}

// MARK: - 5. PortMapViewModel (Full Reactive PortMap Controller)

@MainActor
final class PortMapViewModel: ObservableObject {
    // Catalog & static datasets
    @Published var catalog: PortMapCatalog = .empty
    @Published var cctvCameras: [CctvCamera] = []
    @Published var basemapOverlays: [MKOverlay] = []

    // Map layers & toggles (persisted)
    @Published var baseLayer: PortMapBaseLayer = .vector {
        didSet { UserDefaults.standard.set(baseLayer.rawValue, forKey: "siapneo_v21_map_layer") }
    }
    @Published var showTraffic = true
    @Published var showRainRadar = false
    @Published var showWindGrid = false
    @Published var showTemperatureGrid = false
    @Published var showCloudGrid = false
    @Published var showCctvPins = false
    @Published var showPoskoPins = true
    @Published var showAqiPins = false

    // Selection & Focus
    @Published var selectedTps: TpsLocation?
    @Published var selectedPosko: PoskoLocation?
    @Published var selectedCctv: CctvCamera?
    @Published var selectedAqiStation: AirQualityMapStation?
    @Published var berandaFocusNotice: BerandaTpsFocusNotice?
    @Published var overlappingCandidates: [MapTapCandidate] = []

    // Map Camera Focus Requests
    @Published var cameraFocusCoord: CLLocationCoordinate2D?
    @Published var cameraFocusSpanDelta: Double = 0.015
    @Published var cameraFocusTick: Int = 0
    @Published var fitPortBoundsTick: Int = 0

    // Directory search & cluster filter
    @Published var directorySearchQuery = ""
    @Published var clusterFilter = "ALL" // ALL, UTAMA, TPSL, TPP
    @Published var directoryTabIndex = 0 // 0 = TPS, 1 = Posko

    // Routing
    @Published var selectedOriginId = "gps_user"
    @Published var vehicleMode: RouteVehicleMode = .car
    @Published var activeRoute: LiveRouteResult?
    @Published var isRouteLoading = false

    // Weather, Radar, Maritime, Surface Grids
    @Published var forecastTarget: WeatherForecastTarget = .priok
    @Published var weatherSnapshot: PortWeatherSnapshot?
    @Published var isWeatherLoading = false
    @Published var rainTimelineIndex: Int = 0
    @Published var isRadarPlaying = false
    @Published var isRainTimelineCollapsed = false
    @Published var surfaceGrids = WeatherSurfaceGridBatch(wind: [], temperature: [], cloudCover: [])
    @Published var isSurfaceGridLoading = false

    // Air Quality
    @Published var aqiStations: [AirQualityMapStation] = []
    @Published var aqiProviderFilter: AirQualityProviderFilter = .all
    @Published var isAqiLoading = false

    // CCTV filters & probing
    @Published var cctvSearchQuery = ""
    @Published var cctvSelectedCategories: Set<CctvCategoryType> = Set(CctvCategoryType.allCases)
    @Published var cctvSelectedArea: String = "Semua"
    @Published var cctvSelectedStatuses: Set<CctvStatusFilter> = Set(CctvStatusFilter.allCases)
    @Published var cctvFavoritesOnly = false
    @Published var cctvWorkZoneOnly = true
    @Published var favoriteCctvIds: Set<String> = []
    @Published var customCctvNames: [String: String] = [:]
    @Published var cctvProbeStatuses: [String: Bool] = [:]
    @Published var isProbingCctv = false
    @Published var playingCctv: CctvCamera?
    @Published var renamingCctv: CctvCamera?

    // User location snapshot
    @Published var userLat: Double?
    @Published var userLon: Double?

    private var radarTimer: Timer?
    private var hasLoadedOnce = false

    init() {
        if let saved = UserDefaults.standard.string(forKey: "siapneo_v21_map_layer"),
           let layer = PortMapBaseLayer(rawValue: saved) {
            self.baseLayer = layer
        }
        self.favoriteCctvIds = CctvUserPrefsStore.shared.loadFavorites()
        self.customCctvNames = CctvUserPrefsStore.shared.loadCustomNames()
        self.cctvProbeStatuses = CctvUserPrefsStore.shared.loadProbeStatuses()
    }

    deinit {
        radarTimer?.invalidate()
    }

    func bootstrap(initialFocusTps: String?, locationManager: LocationManager) async {
        updateUserLocation(from: locationManager)
        if !hasLoadedOnce {
            hasLoadedOnce = true
            let loadedCatalog = await Task.detached(priority: .userInitiated) {
                PortMapCatalogLoader.loadCatalog()
            }.value
            let loadedCctvs = await Task.detached(priority: .utility) {
                PortMapCatalogLoader.loadCctvCatalog()
            }.value
            let loadedOverlays = await Task.detached(priority: .utility) {
                PortMapCatalogLoader.loadPriokBasemapOverlays()
            }.value
            self.catalog = loadedCatalog
            self.cctvCameras = loadedCctvs
            self.basemapOverlays = loadedOverlays
        }

        if let raw = initialFocusTps?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            applyInitialFocus(rawCode: raw)
        } else {
            fitPortBounds()
        }

        async let w: Void = refreshWeather()
        async let a: Void = refreshAirQuality()
        _ = await (w, a)
    }

    func updateUserLocation(from lm: LocationManager) {
        if lm.hasLiveFix, let loc = lm.lastLocation {
            userLat = loc.coordinate.latitude
            userLon = loc.coordinate.longitude
        }
    }

    var isUserOutsideJabodetabek: Bool {
        guard let lat = userLat, let lon = userLon else { return false }
        return lat < -6.9 || lat > -5.7 || lon < 106.2 || lon > 107.6
    }

    var routeOrigins: [RouteOriginOption] {
        PortMapCatalogLoader.buildRouteOrigins(
            catalog: catalog,
            userLat: userLat,
            userLon: userLon,
            isUserOutsideBounds: isUserOutsideJabodetabek
        )
    }

    var activeOrigin: RouteOriginOption? {
        routeOrigins.first(where: { $0.id == selectedOriginId }) ?? routeOrigins.first
    }

    var filteredTpsList: [TpsLocation] {
        PortMapCatalogLoader.filterTps(catalog.tpsList, query: directorySearchQuery, clusterFilter: clusterFilter)
    }

    var topBarAqiSummary: TopBarAqiSummary? {
        guard let priok = aqiStations.first else { return nil }
        return TopBarAqiSummary(
            label: "AQI",
            value: priok.usAqi,
            category: priok.categoryLabel,
            severityIndex: priok.severityIndex,
            sourceHint: "ISPU \(priok.ispu)"
        )
    }

    var activeRadarTileTemplate: String? {
        guard showRainRadar, let snap = weatherSnapshot else { return nil }
        if !snap.radarFrameUrls.isEmpty {
            let idx = min(max(0, rainTimelineIndex), snap.radarFrameUrls.count - 1)
            return snap.radarFrameUrls[idx].urlTemplate
        }
        return nil
    }

    var activeRadarFrameLabel: String {
        guard let snap = weatherSnapshot else { return "--:--" }
        if !snap.radarFrameUrls.isEmpty {
            let idx = min(max(0, rainTimelineIndex), snap.radarFrameUrls.count - 1)
            let frame = snap.radarFrameUrls[idx]
            let offStr = frame.offsetMin == 0 ? "Saat ini" : (frame.offsetMin > 0 ? "+\(frame.offsetMin)m" : "\(frame.offsetMin)m")
            return "\(frame.label) WIB (\(offStr))"
        }
        let idx = min(max(0, rainTimelineIndex), max(0, snap.timeline2h.count - 1))
        if idx < snap.timeline2h.count {
            return "\(snap.timeline2h[idx].clockWib) WIB (+\(snap.timeline2h[idx].offsetMinutes)m)"
        }
        return snap.updatedClockWib
    }

    var radarFrameCount: Int {
        guard let snap = weatherSnapshot else { return 1 }
        return max(1, snap.radarFrameUrls.isEmpty ? snap.timeline2h.count : snap.radarFrameUrls.count)
    }

    // MARK: Focus & Selection

    func applyInitialFocus(rawCode: String) {
        let res = PortMapCatalogLoader.resolveFocus(rawCode: rawCode, catalog: catalog)
        self.berandaFocusNotice = res.notice
        if let tps = res.tps {
            selectTps(tps, preserveNotice: true)
        } else {
            fitPortBounds()
        }
    }

    func switchGrahaVsOriginal(viewGraha: Bool) {
        guard case .grahaDefaultSwitch(let original, let graha, _) = berandaFocusNotice else { return }
        berandaFocusNotice = .grahaDefaultSwitch(original: original, graha: graha, viewingGraha: viewGraha)
        selectTps(viewGraha ? graha : original, preserveNotice: true)
    }

    func selectTps(_ tps: TpsLocation, preserveNotice: Bool = false) {
        selectedTps = tps
        selectedPosko = nil
        selectedCctv = nil
        selectedAqiStation = nil
        overlappingCandidates = []
        if !preserveNotice {
            berandaFocusNotice = nil
        }
        if let coord = tps.coordinate {
            focusOn(coord, spanDelta: 0.009)
        }
        Task { await recalculateRoute() }
    }

    func selectPosko(_ posko: PoskoLocation) {
        selectedPosko = posko
        selectedTps = nil
        selectedCctv = nil
        selectedAqiStation = nil
        overlappingCandidates = []
        if let coord = posko.coordinate {
            focusOn(coord, spanDelta: 0.008)
        }
    }

    func selectCctv(_ cam: CctvCamera, openPlayer: Bool = false) {
        selectedCctv = cam
        selectedTps = nil
        selectedPosko = nil
        selectedAqiStation = nil
        overlappingCandidates = []
        focusOn(cam.coordinate, spanDelta: 0.014)
        if openPlayer {
            playingCctv = cam
        }
    }

    func selectAqiStation(_ st: AirQualityMapStation) {
        selectedAqiStation = st
        selectedTps = nil
        selectedPosko = nil
        selectedCctv = nil
        overlappingCandidates = []
        focusOn(st.coordinate, spanDelta: 0.04)
    }

    func clearSelection() {
        selectedTps = nil
        selectedPosko = nil
        selectedCctv = nil
        selectedAqiStation = nil
        activeRoute = nil
        overlappingCandidates = []
    }

    func focusOn(_ coord: CLLocationCoordinate2D, spanDelta: Double = 0.012) {
        cameraFocusCoord = coord
        cameraFocusSpanDelta = spanDelta
        cameraFocusTick += 1
    }

    func fitPortBounds() {
        fitPortBoundsTick += 1
    }

    func focusUserLocation(locationManager: LocationManager) {
        locationManager.request()
        updateUserLocation(from: locationManager)
        if let lat = userLat, let lon = userLon {
            focusOn(CLLocationCoordinate2D(latitude: lat, longitude: lon), spanDelta: 0.015)
        } else {
            fitPortBounds()
        }
    }

    // MARK: Routing

    func setOrigin(_ id: String) {
        selectedOriginId = id
        Task { await recalculateRoute() }
    }

    func setVehicleMode(_ mode: RouteVehicleMode) {
        vehicleMode = mode
        Task { await recalculateRoute() }
    }

    func selectRouteOption(_ index: Int) {
        guard let cur = activeRoute else { return }
        activeRoute = LiveRouteResult(
            originName: cur.originName,
            destinationName: cur.destinationName,
            vehicleMode: cur.vehicleMode,
            options: cur.options,
            selectedIndex: index
        )
    }

    func recalculateRoute() async {
        guard let tps = selectedTps, let origin = activeOrigin else {
            activeRoute = nil
            return
        }
        isRouteLoading = true
        defer { isRouteLoading = false }
        activeRoute = await PortRoutingService.calculateRoutes(from: origin, to: tps, vehicleMode: vehicleMode)
    }

    // MARK: Weather, Radar & Surface Grids

    func refreshWeather() async {
        isWeatherLoading = true
        defer { isWeatherLoading = false }
        let useMyLoc = (forecastTarget == .myLocation && userLat != nil && userLon != nil)
        let lat = useMyLoc ? (userLat ?? catalog.centerLat) : catalog.centerLat
        let lon = useMyLoc ? (userLon ?? catalog.centerLon) : catalog.centerLon
        let title = useMyLoc ? "Lokasi Saya" : "Pelabuhan Tanjung Priok"
        let snap = await PortWeatherService.shared.fetchPortWeather(
            lat: lat,
            lon: lon,
            locationTitle: title,
            includePriokBmkg: !useMyLoc,
            bmkgPortCode: catalog.resolvedBmkgPortCode
        )
        if let snap {
            weatherSnapshot = snap
            if !snap.radarFrameUrls.isEmpty {
                // Start at latest live radar frame
                let liveIdx = snap.radarFrameUrls.lastIndex(where: { $0.offsetMin <= 0 }) ?? 0
                rainTimelineIndex = liveIdx
            } else {
                rainTimelineIndex = 0
            }
        }
    }

    func setForecastTarget(_ target: WeatherForecastTarget) {
        forecastTarget = target
        Task { await refreshWeather() }
    }

    func toggleRainRadar() {
        showRainRadar.toggle()
        if !showRainRadar {
            stopRadarPlayback()
        } else if weatherSnapshot == nil {
            Task { await refreshWeather() }
        }
    }

    func toggleRadarPlayback() {
        if isRadarPlaying {
            stopRadarPlayback()
        } else {
            isRadarPlaying = true
            radarTimer?.invalidate()
            radarTimer = Timer.scheduledTimer(withTimeInterval: 1.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    let count = self.radarFrameCount
                    guard count > 1 else { return }
                    self.rainTimelineIndex = (self.rainTimelineIndex + 1) % count
                }
            }
        }
    }

    func stopRadarPlayback() {
        isRadarPlaying = false
        radarTimer?.invalidate()
        radarTimer = nil
    }

    func ensureSurfaceGridsLoaded() async {
        guard surfaceGrids.wind.isEmpty && !isSurfaceGridLoading else { return }
        isSurfaceGridLoading = true
        defer { isSurfaceGridLoading = false }
        surfaceGrids = await PortWeatherService.shared.fetchSurfaceGridBatch()
    }

    // MARK: Air Quality

    func refreshAirQuality() async {
        isAqiLoading = true
        defer { isAqiLoading = false }
        aqiStations = await PortWeatherService.shared.fetchAirQualityStations()
    }

    // MARK: CCTV Filtering, Favorites, Rename, Probing

    var availableCctvAreas: [String] {
        var counts: [String: Int] = [:]
        for c in cctvCameras {
            counts[c.resolvedCity, default: 0] += 1
        }
        let sorted = counts.sorted { $0.value > $1.value }.map(\.key)
        return ["Semua"] + sorted
    }

    var filteredCctvCameras: [CctvCamera] {
        let q = cctvSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tpsList = catalog.tpsList
        let filtered = cctvCameras.filter { cam in
            if cctvFavoritesOnly && !favoriteCctvIds.contains(cam.id) { return false }
            if !cctvSelectedCategories.contains(cam.categoryType) { return false }
            if cctvSelectedArea != "Semua" && cam.resolvedCity != cctvSelectedArea { return false }
            if cctvWorkZoneOnly && !cctvFavoritesOnly && q.isEmpty && !cam.isWithinWorkZone(tpsList: tpsList) {
                return false
            }
            let status: CctvStatusFilter
            if let probed = cctvProbeStatuses[cam.id] {
                status = probed ? .online : .offline
            } else {
                status = .unchecked
            }
            if !cctvSelectedStatuses.contains(status) { return false }
            if !q.isEmpty {
                let disp = cam.displayName(customNames: customCctvNames).lowercased()
                return disp.contains(q)
                    || cam.corridor.lowercased().contains(q)
                    || cam.resolvedCity.lowercased().contains(q)
                    || cam.resolvedDistrict.lowercased().contains(q)
                    || cam.provider.lowercased().contains(q)
            }
            return true
        }
        // Smart ordering: Favorites -> Verified Online -> Native Live HLS/Snapshot -> Web Portal -> Known Offline
        return filtered.sorted { a, b in
            let aRank = cctvSortRank(a)
            let bRank = cctvSortRank(b)
            if aRank != bRank { return aRank < bRank }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private func cctvSortRank(_ cam: CctvCamera) -> Int {
        let isFav = favoriteCctvIds.contains(cam.id)
        let probed = cctvProbeStatuses[cam.id]
        if isFav { return probed == false ? 2 : 0 }
        if probed == true { return cam.isWebPortalCamera ? 3 : 1 }
        if probed == false { return 5 }
        return cam.isWebPortalCamera ? 4 : 2
    }

    func markCctvProbeResult(_ id: String, isOnline: Bool) {
        if cctvProbeStatuses[id] != isOnline {
            cctvProbeStatuses[id] = isOnline
            CctvUserPrefsStore.shared.saveProbeStatuses(cctvProbeStatuses)
        }
    }

    /// Subset of CCTV pins drawn on map (capped at 160 closest to Priok or favorites for butter-smooth MapKit FPS)
    var mapVisibleCctvCameras: [CctvCamera] {
        guard showCctvPins else { return [] }
        let list = filteredCctvCameras
        if list.count <= 160 { return list }
        let cLat = catalog.centerLat
        let cLon = catalog.centerLon
        return Array(
            list.sorted { a, b in
                let aFav = favoriteCctvIds.contains(a.id)
                let bFav = favoriteCctvIds.contains(b.id)
                if aFav != bFav { return aFav }
                let da = abs(a.lat - cLat) + abs(a.lon - cLon)
                let db = abs(b.lat - cLat) + abs(b.lon - cLon)
                return da < db
            }.prefix(160)
        )
    }

    func toggleFavoriteCctv(_ id: String) {
        if favoriteCctvIds.contains(id) {
            favoriteCctvIds.remove(id)
        } else {
            favoriteCctvIds.insert(id)
        }
        CctvUserPrefsStore.shared.saveFavorites(favoriteCctvIds)
    }

    func renameCctv(_ id: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            customCctvNames.removeValue(forKey: id)
        } else {
            customCctvNames[id] = trimmed
        }
        CctvUserPrefsStore.shared.saveCustomNames(customCctvNames)
    }

    func probeFilteredCctvs() async {
        guard !isProbingCctv else { return }
        isProbingCctv = true
        defer { isProbingCctv = false }
        let targets = filteredCctvCameras.filter { !$0.isWebPortalCamera }
        let results = await CctvAvailabilityProber.shared.probeBatch(targets)
        for (id, ok) in results {
            cctvProbeStatuses[id] = ok
        }
        CctvUserPrefsStore.shared.saveProbeStatuses(cctvProbeStatuses)
    }
}
