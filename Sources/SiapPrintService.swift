import SwiftUI
import UIKit
import PDFKit

// MARK: - Authentic Android SIAP Print Models (Port of PrinterConnectionConfig, PrintOptions, PrinterApiClient)

enum PrinterConnectionMode: String, CaseIterable, Identifiable, Codable {
    case auto = "AUTO"
    case funnel = "FUNNEL"
    case tailscale = "TAILSCALE"
    case lan = "LAN"

    var id: String { rawValue }
    var shortLabel: String {
        switch self {
        case .auto: return "Otomatis"
        case .funnel: return "Funnel"
        case .tailscale: return "Tailscale"
        case .lan: return "IP Lokal"
        }
    }
    var label: String {
        switch self {
        case .auto: return "Otomatis (coba semua jalur)"
        case .funnel: return "Tailscale Funnel (HTTPS)"
        case .tailscale: return "Tailscale IP"
        case .lan: return "IP Lokal / Wi-Fi Kantor"
        }
    }
}

struct SmartPrinterAddress: Equatable {
    let mode: PrinterConnectionMode
    let hostOrUrl: String
    let port: Int
}

struct SpoolerQueueJob: Identifiable, Equatable {
    var id: String { "\(jobId)_\(documentName)_\(submittedAt)" }
    let jobId: String
    let documentName: String
    let status: String
    let pagesPrinted: Int
    let totalPages: Int
    let submittedAt: String
}

struct SiapPrinterStatusInfo: Equatable {
    let name: String
    let status: String
    let statusDescription: String
    let isOffline: Bool
    let jobCount: Int
    let port: String
    let driver: String
    let isDefault: Bool
    let spoolerJobs: [SpoolerQueueJob]
    let queueSupported: Bool
}

struct PrinterConnectionConfig: Codable, Equatable {
    static let defaultPort = 1234
    static let defaultFunnelUrl = "https://fqrbc.taile81f15.ts.net"
    static let storageKey = "siapneo_ios_printer_config_v1"

    var mode: PrinterConnectionMode = .auto
    var funnelUrl: String = defaultFunnelUrl
    var tailscaleIp: String = ""
    var lanIp: String = ""
    var port: Int = defaultPort
    var printerName: String = ""

    var isConfigured: Bool {
        !funnelUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || !tailscaleIp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || !lanIp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func isTailnetIpv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 100 && (64...127).contains(parts[1]) && (0...255).contains(parts[2]) && (0...255).contains(parts[3])
    }

    /// Exact port of Android v2.0.0 PrinterConnectionConfig.parseSmartUrl
    static func parseSmartUrl(_ raw: String, defaultPort: Int = defaultPort) -> SmartPrinterAddress? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return nil }
        let isHttps = trimmed.lowercased().hasPrefix("https://")
        var stripped = trimmed
        for prefix in ["https://", "HTTPS://", "http://", "HTTP://"] {
            if stripped.hasPrefix(prefix) {
                stripped = String(stripped.dropFirst(prefix.count))
                break
            }
        }
        let authority = (stripped.split(separator: "/").first.map(String.init) ?? stripped)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authority.isEmpty else { return nil }

        var host = authority
        var parsedPort = defaultPort
        if let rx = try? NSRegularExpression(pattern: #"^(.+):(\d{2,5})$"#),
           let m = rx.firstMatch(in: authority, range: NSRange(location: 0, length: (authority as NSString).length)) {
            let ns = authority as NSString
            host = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let p = Int(ns.substring(with: m.range(at: 2))), (1...65535).contains(p) {
                parsedPort = p
            }
        }
        guard !host.isEmpty else { return nil }
        if isHttps || host.lowercased().hasSuffix(".ts.net") {
            return SmartPrinterAddress(
                mode: .funnel,
                hostOrUrl: SiapPrinterApiClient.normalizeFunnel(authority),
                port: parsedPort
            )
        }
        if isTailnetIpv4(host) {
            return SmartPrinterAddress(mode: .tailscale, hostOrUrl: host, port: parsedPort)
        }
        return SmartPrinterAddress(mode: .lan, hostOrUrl: host, port: parsedPort)
    }

    mutating func applySmartAddress(_ addr: SmartPrinterAddress) {
        switch addr.mode {
        case .funnel:
            funnelUrl = addr.hostOrUrl
        case .tailscale:
            tailscaleIp = addr.hostOrUrl
            port = addr.port
        case .lan:
            lanIp = addr.hostOrUrl
            port = addr.port
        case .auto:
            break
        }
    }

    static func load() -> PrinterConnectionConfig {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              var cfg = try? JSONDecoder().decode(PrinterConnectionConfig.self, from: data) else {
            return PrinterConnectionConfig()
        }
        if !cfg.isConfigured {
            cfg.funnelUrl = defaultFunnelUrl
        }
        return cfg
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    func candidateBaseUrls() -> [(mode: PrinterConnectionMode, url: String)] {
        var out: [(PrinterConnectionMode, String)] = []
        var seen = Set<String>()

        func append(_ m: PrinterConnectionMode, _ u: String) {
            let trimmed = u.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            out.append((m, trimmed))
        }

        let normFunnel = SiapPrinterApiClient.normalizeFunnel(funnelUrl)
        let normTs = SiapPrinterApiClient.normalizeHost(tailscaleIp, port: port)
        let normLan = SiapPrinterApiClient.normalizeHost(lanIp, port: port)

        switch mode {
        case .funnel:
            append(.funnel, normFunnel)
        case .tailscale:
            append(.tailscale, normTs)
        case .lan:
            append(.lan, normLan)
        case .auto:
            append(.funnel, normFunnel)
            append(.tailscale, normTs)
            append(.lan, normLan)
        }
        return out
    }
}

enum SiapPrintPaper: String, CaseIterable, Identifiable, Codable {
    case `default` = "DEFAULT"
    case a4 = "A4"
    case f4 = "F4"

    var id: String { rawValue }
    var code: String {
        switch self {
        case .default: return ""
        case .a4: return "A4"
        case .f4: return "F4"
        }
    }
    var label: String {
        switch self {
        case .default: return "Bawaan printer"
        case .a4: return "A4"
        case .f4: return "F4"
        }
    }
    var reminderText: String {
        switch self {
        case .default: return "Kertas mengikuti pengaturan bawaan printer PC"
        case .a4: return "Pastikan kertas di printer: A4 (210×297 mm)"
        case .f4: return "Pastikan kertas di printer: F4 (215×330 mm)"
        }
    }
}

struct SiapPrintOptions: Codable, Equatable {
    static let storageKey = "siapneo_ios_print_options_v1"
    static let minMarginMm = 0
    static let maxMarginMm = 60

    var paper: SiapPrintPaper = .default
    var marginMm: Int? = nil
    var pages: String = ""

    static func isMarginInvalid(_ spec: String) -> Bool {
        let t = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return false }
        guard let val = Int(t) else { return true }
        return !(minMarginMm...maxMarginMm).contains(val)
    }

    static func parseManualMarginMm(_ spec: String) -> Int? {
        let t = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let val = Int(t), (minMarginMm...maxMarginMm).contains(val) else { return nil }
        return val
    }

    static func isPagesRangeInvalid(_ spec: String) -> Bool {
        let t = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return false }
        let rx = try? NSRegularExpression(pattern: #"^\s*\d+\s*(-\s*\d+\s*)?(,\s*\d+\s*(-\s*\d+\s*)?)*$"#)
        return rx?.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) == nil
    }

    static func loadLast() -> SiapPrintOptions {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              var opts = try? JSONDecoder().decode(SiapPrintOptions.self, from: data) else {
            return SiapPrintOptions()
        }
        if let m = opts.marginMm, !(minMarginMm...maxMarginMm).contains(m) {
            opts.marginMm = nil
        }
        opts.pages = ""
        return opts
    }

    func saveLast() {
        var toSave = self
        toSave.pages = ""
        if let data = try? JSONEncoder().encode(toSave) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

struct SiapPrinterEntry: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let isDefault: Bool
    let status: String?
    let statusDescription: String?
    let isOffline: Bool?
}

struct SiapPrinterServerInfo {
    let port: Int?
    let tailscaleIp: String
    let tailscaleFunnelDomain: String
    let localIp: String
    let selectedPrinter: String
    let version: String
    let features: Set<String>

    var supportsFullV2Options: Bool {
        features.contains("paperSize") && features.contains("margins") && features.contains("pages")
    }

    func capabilitiesSummary() -> String {
        var out = version.isEmpty ? "SIAP Print PC" : "SIAP Print v\(version)"
        if !selectedPrinter.isEmpty {
            out += " • Default: \(selectedPrinter)"
        }
        if !features.isEmpty {
            out += " • Fitur: \(features.sorted().joined(separator: ", "))"
        }
        return out
    }
}

struct SiapPrintJobResult {
    let success: Bool
    let jobId: String
    let status: String
    let printer: String
    let pages: Int
    let message: String
}

// MARK: - Wire-Compatible SIAP Print PC Client (Port of Android PrinterApiClient.kt)

final class SiapPrinterApiClient {
    static let shared = SiapPrinterApiClient()

    private let probeSession: URLSession
    private let printSession: URLSession

    private init() {
        let pCfg = URLSessionConfiguration.default
        pCfg.timeoutIntervalForRequest = 6
        pCfg.timeoutIntervalForResource = 8
        self.probeSession = URLSession(configuration: pCfg)

        let prCfg = URLSessionConfiguration.default
        prCfg.timeoutIntervalForRequest = 45
        prCfg.timeoutIntervalForResource = 60
        self.printSession = URLSession(configuration: prCfg)
    }

    static func normalizeFunnel(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if s.isEmpty { return "" }
        if s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://") {
            return s
        }
        return "https://\(s)"
    }

    static func normalizeHost(_ raw: String, port: Int) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if s.isEmpty { return "" }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://\(s)"
        }
        let afterScheme = s.components(separatedBy: "://").dropFirst().joined(separator: "://")
        let hostPart = afterScheme.components(separatedBy: "/").first ?? afterScheme
        if hostPart.range(of: ":\\d{2,5}$", options: .regularExpression) != nil {
            return s
        }
        let usePort = port > 0 ? port : PrinterConnectionConfig.defaultPort
        return "\(s):\(usePort)"
    }

    static func sanitizePrinterName(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("{"), let data = s.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let name = obj["name"] as? String {
            return name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    func ping(baseUrl: String) async -> Bool {
        let res = await probeWithLatency(baseUrl: baseUrl)
        return res.ok
    }

    func probeWithLatency(baseUrl: String) async -> (ok: Bool, latencyMs: Int, message: String) {
        for suffix in ["/ping", "/"] {
            guard let url = URL(string: "\(baseUrl)\(suffix)") else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            let start = Date()
            do {
                let (data, resp) = try await probeSession.data(for: req)
                let elapsed = max(1, Int(Date().timeIntervalSince(start) * 1000))
                guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    continue
                }
                let body = String(data: data, encoding: .utf8) ?? ""
                if body.localizedCaseInsensitiveContains("SIAP Print") || (suffix == "/ping" && http.statusCode == 200) {
                    return (true, elapsed, "Terhubung (\(elapsed) ms)")
                }
            } catch {
                continue
            }
        }
        return (false, -1, "Tidak dapat terhubung ke \(baseUrl)")
    }

    static func parseSpoolerQueueArray(_ arr: [Any]) -> [SpoolerQueueJob] {
        var out: [SpoolerQueueJob] = []
        for item in arr {
            guard let obj = item as? [String: Any] else { continue }
            func firstNonBlank(_ keys: String...) -> String {
                for k in keys {
                    if let v = obj[k], !(v is NSNull) {
                        let s = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !s.isEmpty && s.lowercased() != "null" { return s }
                    }
                }
                return ""
            }
            let docName = firstNonBlank("document", "document_name", "filename", "pDocument")
            if docName.isEmpty { continue }
            let jobId = firstNonBlank("job_id", "jobId", "id")
            let rawStatus = firstNonBlank("status", "status_text")
            let status = rawStatus.isEmpty ? "spooling" : rawStatus
            let pagesPrinted = (obj["pages_printed"] as? Int) ?? (obj["pagesPrinted"] as? Int) ?? 0
            let totalPages = (obj["total_pages"] as? Int) ?? (obj["totalPages"] as? Int) ?? (obj["pages"] as? Int) ?? 0
            let submittedAt = firstNonBlank("submitted", "time", "submitted_at")
            out.append(SpoolerQueueJob(
                jobId: jobId,
                documentName: docName,
                status: status,
                pagesPrinted: pagesPrinted,
                totalPages: totalPages,
                submittedAt: submittedAt
            ))
        }
        return out
    }

    func getPrinterStatus(baseUrl: String, printerName: String? = nil) async throws -> SiapPrinterStatusInfo {
        let query: String
        if let name = printerName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let clean = Self.sanitizePrinterName(name)
            let enc = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? clean
            query = "?name=\(enc)"
        } else {
            query = ""
        }
        guard let url = URL(string: "\(baseUrl)/printer-status\(query)") else {
            throw SiapApiError.message("URL /printer-status tidak valid")
        }
        let (data, resp) = try await probeSession.data(from: url)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SiapApiError.message("Gagal membaca status printer")
        }
        func str(_ k: String, def: String = "") -> String {
            guard let v = obj[k], !(v is NSNull) else { return def }
            let s = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
            return (s.isEmpty || s.lowercased() == "null") ? def : s
        }
        let arr = (obj["spooler_jobs"] as? [Any]) ?? (obj["queue"] as? [Any])
        return SiapPrinterStatusInfo(
            name: str("name"),
            status: str("status", def: "idle"),
            statusDescription: str("status_description"),
            isOffline: (obj["is_offline"] as? Bool) ?? false,
            jobCount: (obj["job_count"] as? Int) ?? 0,
            port: str("port"),
            driver: str("driver"),
            isDefault: (obj["is_default"] as? Bool) ?? false,
            spoolerJobs: arr.map { Self.parseSpoolerQueueArray($0) } ?? [],
            queueSupported: arr != nil
        )
    }

    /// Exact port of Android v2.0.0 PrinterApiClient.getActiveQueue (GET /queue; returns nil on 404/405)
    func getActiveQueue(baseUrl: String, printerName: String? = nil) async throws -> [SpoolerQueueJob]? {
        let query: String
        if let name = printerName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let clean = Self.sanitizePrinterName(name)
            let enc = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? clean
            query = "?name=\(enc)"
        } else {
            query = ""
        }
        guard let url = URL(string: "\(baseUrl)/queue\(query)") else {
            throw SiapApiError.message("URL /queue tidak valid")
        }
        let (data, resp) = try await probeSession.data(from: url)
        guard let http = resp as? HTTPURLResponse else {
            throw SiapApiError.message("Respons server tidak valid")
        }
        if http.statusCode == 404 || http.statusCode == 405 {
            return nil
        }
        guard (200...299).contains(http.statusCode) else {
            throw SiapApiError.message("HTTP \(http.statusCode)")
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        if let arr = parsed as? [Any] {
            return Self.parseSpoolerQueueArray(arr)
        }
        if let dict = parsed as? [String: Any] {
            if let arr = dict["spooler_jobs"] as? [Any] { return Self.parseSpoolerQueueArray(arr) }
            if let arr = dict["queue"] as? [Any] { return Self.parseSpoolerQueueArray(arr) }
        }
        return []
    }

    func resolveReachableBaseUrl(config: PrinterConnectionConfig) async throws -> String {
        let candidates = config.candidateBaseUrls()
        guard !candidates.isEmpty else {
            throw SiapApiError.message("Alamat SIAP Print belum diisi. Buka Pengaturan Printer terlebih dahulu.")
        }
        for (_, baseUrl) in candidates {
            if await ping(baseUrl: baseUrl) {
                return baseUrl
            }
        }
        throw SiapApiError.message("Server SIAP Print di PC tidak dapat dijangkau. Pastikan SIAP Print PC sedang ONLINE.")
    }

    func getServerInfo(baseUrl: String) async throws -> SiapPrinterServerInfo {
        guard let url = URL(string: "\(baseUrl)/info") else {
            throw SiapApiError.message("URL server printer tidak valid")
        }
        let (data, resp) = try await probeSession.data(from: url)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SiapApiError.message("Gagal membaca info server SIAP Print")
        }
        func str(_ k: String) -> String {
            guard let v = obj[k], !(v is NSNull) else { return "" }
            let s = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
            return s.lowercased() == "null" ? "" : s
        }
        let portNum = (obj["port"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        let featArr = (obj["features"] as? [String]) ?? []
        return SiapPrinterServerInfo(
            port: portNum,
            tailscaleIp: str("tailscaleIp"),
            tailscaleFunnelDomain: str("tailscaleFunnelDomain"),
            localIp: str("localIp"),
            selectedPrinter: str("selectedPrinter"),
            version: str("version"),
            features: Set(featArr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        )
    }

    func getAvailablePrinters(baseUrl: String) async throws -> [SiapPrinterEntry] {
        guard let url = URL(string: "\(baseUrl)/printers") else {
            throw SiapApiError.message("URL /printers tidak valid")
        }
        let (data, resp) = try await probeSession.data(from: url)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw SiapApiError.message("Gagal mengambil daftar printer dari SIAP Print PC")
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        let rawList: [Any]
        if let arr = parsed as? [Any] {
            rawList = arr
        } else if let dict = parsed as? [String: Any], let arr = dict["printers"] as? [Any] {
            rawList = arr
        } else {
            return []
        }

        var entries: [SiapPrinterEntry] = []
        for item in rawList {
            if let dict = item as? [String: Any],
               let nameRaw = dict["name"] as? String {
                let name = nameRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                if name.isEmpty { continue }
                let isDef = (dict["is_default"] as? Bool) ?? (dict["isDefault"] as? Bool) ?? false
                let st = (dict["status"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let stDesc = (dict["status_description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let offline = dict["is_offline"] as? Bool
                entries.append(SiapPrinterEntry(
                    name: name,
                    isDefault: isDef,
                    status: (st?.isEmpty == false && st?.lowercased() != "null") ? st : nil,
                    statusDescription: (stDesc?.isEmpty == false && stDesc?.lowercased() != "null") ? stDesc : nil,
                    isOffline: offline
                ))
            } else if let s = item as? String {
                let name = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    entries.append(SiapPrinterEntry(name: name, isDefault: false, status: nil, statusDescription: nil, isOffline: nil))
                }
            }
        }
        return entries
    }

    func printDocumentPdf(
        baseUrl: String,
        printerName: String,
        pdfData: Data,
        documentTitle: String,
        options: SiapPrintOptions,
        forcePrint: Bool
    ) async throws -> SiapPrintJobResult {
        guard !pdfData.isEmpty else {
            throw SiapApiError.message("Berkas PDF kosong (0 byte)")
        }
        guard let url = URL(string: "\(baseUrl)/print-pdf") else {
            throw SiapApiError.message("URL /print-pdf tidak valid")
        }

        var safeName = documentTitle.replacingOccurrences(of: "[^a-zA-Z0-9._-]", with: "_", options: .regularExpression)
        if !safeName.lowercased().hasSuffix(".pdf") {
            safeName += ".pdf"
        }

        var payload: [String: Any] = [
            "printerName": Self.sanitizePrinterName(printerName),
            "filename": safeName,
            "pdfBase64": pdfData.base64EncodedString()
        ]
        if forcePrint {
            payload["forcePrint"] = true
        }
        if options.paper != .default {
            payload["paperSize"] = options.paper.code
        }
        if let m = options.marginMm {
            payload["marginsMm"] = ["top": m, "right": m, "bottom": m, "left": m]
        }
        let cleanPages = options.pages.replacingOccurrences(of: " ", with: "")
        if !cleanPages.isEmpty {
            payload["pages"] = cleanPages
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await printSession.data(for: req)
        let httpCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let rawBody = String(data: data, encoding: .utf8) ?? ""
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]

        let okFlag = (json?["success"] as? Bool) ?? (200...299).contains(httpCode)
        let msg = (json?["message"] as? String)
            ?? (json?["error"] as? String)
            ?? (rawBody.isEmpty ? "HTTP \(httpCode)" : String(rawBody.prefix(200)))

        if (200...299).contains(httpCode) && okFlag {
            let jobId = (json?["job_id"] as? String) ?? ""
            let status = (json?["status"] as? String) ?? "printed"
            let prName = (json?["printer"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (printerName.isEmpty ? "printer default PC" : printerName)
            let pages = (json?["pages"] as? Int) ?? 0
            return SiapPrintJobResult(success: true, jobId: jobId, status: status, printer: prName, pages: pages, message: msg)
        }
        throw SiapApiError.message(msg)
    }
}

// MARK: - Native iOS AirPrint Helper (UIPrintInteractionController)

enum AirPrintHelper {
    @MainActor
    static func present(fileURL: URL, jobName: String, onDone: @escaping (Bool, String?) -> Void) {
        guard UIPrintInteractionController.isPrintingAvailable else {
            onDone(false, "AirPrint tidak tersedia di perangkat ini.")
            return
        }
        guard UIPrintInteractionController.canPrint(fileURL) else {
            onDone(false, "Format berkas tidak didukung untuk AirPrint.")
            return
        }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = jobName
        info.duplex = .longEdge
        controller.printInfo = info
        controller.printingItem = fileURL
        controller.present(animated: true) { _, completed, error in
            if let error {
                onDone(false, error.localizedDescription)
            } else if completed {
                onDone(true, nil)
            } else {
                onDone(false, nil)
            }
        }
    }
}

// MARK: - BAP Print Preview & Options Sheet (SIAP Print PC + AirPrint iOS)

struct BapPrintSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let title: String
    let fileURL: URL
    let isImage: Bool
    let colors: SiapColors

    @State private var printTab = 0 // 0 = SIAP Print PC, 1 = AirPrint iOS
    @State private var config = PrinterConnectionConfig.load()
    @State private var options = SiapPrintOptions.loadLast()
    @State private var forcePrint = false
    @State private var isProbing = false
    @State private var activeBaseUrl: String?
    @State private var serverInfo: SiapPrinterServerInfo?
    @State private var printers: [SiapPrinterEntry] = []
    @State private var selectedPrinter = ""
    @State private var probeError: String?
    @State private var isPrinting = false
    @State private var printStatusMsg: String?
    @State private var printStatusSuccess = false
    @State private var showSettings = false
    @State private var showQueueMonitor = false
    @State private var totalPdfPages = 0
    @State private var useManualMargin = false
    @State private var manualMarginText = ""
    @State private var lastLatencyText: String = ""

    private var navyActionColor: Color {
        colors.isDark ? Color(hex: 0x1E4B8A) : Color(hex: 0x0A2D63)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Document summary card
                    HStack(spacing: 10) {
                        Image(systemName: "printer.filled.and.paper")
                            .font(.system(size: 22))
                            .foregroundStyle(SiapColors.brandAmber)
                            .frame(width: 40, height: 40)
                            .background(colors.primaryContainer)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(colors.textPrimary)
                                .lineLimit(2)
                            Text(totalPdfPages > 0 ? "Dokumen PDF • \(totalPdfPages) halaman" : (isImage ? "Dokumen Gambar" : "Dokumen PDF"))
                                .font(.system(size: 12))
                                .foregroundStyle(colors.textHint)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // Mode Switcher: SIAP Print PC vs AirPrint iOS
                    Picker("Metode Cetak", selection: $printTab) {
                        Text("SIAP Print PC").tag(0)
                        Text("AirPrint iOS").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if printTab == 0 {
                        siapPrintPcSection
                    } else {
                        airPrintSection
                    }

                    if let statusMsg = printStatusMsg {
                        HStack(spacing: 8) {
                            Image(systemName: printStatusSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(printStatusSuccess ? colors.success : colors.danger)
                            Text(statusMsg)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(printStatusSuccess ? colors.success : colors.danger)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background((printStatusSuccess ? colors.success : colors.danger).opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(14)
            }
            .background(colors.backdrop.ignoresSafeArea())
            .navigationTitle("Cetak BAP / Dokumen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Tutup") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 10) {
                        Button {
                            showQueueMonitor = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "list.bullet.rectangle.portrait")
                                    .font(.system(size: 12.5, weight: .bold))
                                Text("Antrean")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(colors.accentContainer)
                            .foregroundStyle(colors.onAccentContainer)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                                .foregroundStyle(colors.secondary)
                        }
                    }
                }
            }
            .sheet(isPresented: $showQueueMonitor) {
                PrintMonitorOverlaySheet(
                    documentTitle: title,
                    pageCount: totalPdfPages,
                    paperLabel: options.paper.label,
                    printerName: selectedPrinter.isEmpty ? "Default PC" : selectedPrinter,
                    baseUrl: activeBaseUrl,
                    isPrinting: isPrinting,
                    colors: colors
                )
                .preferredColorScheme(app.themeMode.preferredColorScheme)
            }
            .sheet(isPresented: $showSettings, onDismiss: {
                config = PrinterConnectionConfig.load()
                if !config.printerName.isEmpty { selectedPrinter = config.printerName }
                Task { await probeServer() }
            }) {
                PrinterSettingsSheet(colors: colors)
                    .environmentObject(app)
                    .preferredColorScheme(app.themeMode.preferredColorScheme)
            }
            .task {
                if !isImage, let pdf = PDFDocument(url: fileURL) {
                    totalPdfPages = pdf.pageCount
                }
                selectedPrinter = config.printerName
                if config.isConfigured {
                    await probeServer()
                }
            }
        }
    }

    private var siapPrintPcSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Connection status box
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Server SIAP Print PC")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(colors.textPrimary)
                    Spacer()
                    if isProbing {
                        ProgressView().scaleEffect(0.75)
                    } else if activeBaseUrl != nil {
                        Text("ONLINE")
                            .font(.system(size: 10.5, weight: .heavy))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(colors.success.opacity(0.18))
                            .foregroundStyle(colors.success)
                            .clipShape(Capsule())
                    } else {
                        Text("OFFLINE")
                            .font(.system(size: 10.5, weight: .heavy))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(colors.danger.opacity(0.16))
                            .foregroundStyle(colors.danger)
                            .clipShape(Capsule())
                    }
                }

                if let url = activeBaseUrl {
                    Text("\(url)\(serverInfo?.version.isEmpty == false ? " • v\(serverInfo!.version)" : "")")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(colors.textSecondary)
                    if let curPr = printers.first(where: { $0.name == selectedPrinter }) ?? printers.first,
                       let desc = curPr.statusDescription, !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle((curPr.isOffline == true) ? colors.danger : colors.success)
                    }
                } else if let err = probeError {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(colors.danger)
                } else {
                    Text("Belum terhubung ke SIAP Print PC. Tekan Atur Server untuk memasukkan IP PC / Tailscale / Funnel.")
                        .font(.system(size: 12))
                        .foregroundStyle(colors.textHint)
                }

                HStack(spacing: 8) {
                    SiapOutlinedButton("Atur Server", icon: "slider.horizontal.3", color: SiapColors.brandAmber, bg: colors.surfaceElevated) {
                        showSettings = true
                    }
                    SiapOutlinedButton("Cek Ulang", icon: "arrow.clockwise", color: colors.secondary, bg: colors.surfaceElevated) {
                        Task { await probeServer() }
                    }
                }
            }
            .padding(14)
            .background(colors.surface)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Print Options Card (Exact Android PrintOptions: Printer, Paper A4/F4, Margin mm, Pages, Force)
            VStack(alignment: .leading, spacing: 12) {
                Text("Pengaturan Cetak")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(colors.textPrimary)

                // Printer Picker
                VStack(alignment: .leading, spacing: 5) {
                    Text("Printer Tujuan").font(.system(size: 12, weight: .semibold)).foregroundStyle(colors.textHint)
                    if !printers.isEmpty {
                        Menu {
                            ForEach(printers) { pr in
                                Button {
                                    selectedPrinter = pr.name
                                } label: {
                                    Text(pr.isDefault ? "\(pr.name) (Default)" : pr.name)
                                }
                            }
                        } label: {
                            HStack {
                                Text(selectedPrinter.isEmpty ? "Printer Default PC" : selectedPrinter)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(colors.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(colors.textHint)
                            }
                            .padding(11)
                            .background(colors.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    } else {
                        TextField("Nama printer (kosong = default PC)", text: $selectedPrinter)
                            .font(.system(size: 13.5))
                            .padding(10)
                            .background(colors.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }

                // Paper Size Chips (Bawaan / A4 / F4)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ukuran Kertas").font(.system(size: 12, weight: .semibold)).foregroundStyle(colors.textHint)
                    HStack(spacing: 8) {
                        ForEach(SiapPrintPaper.allCases) { p in
                            let active = options.paper == p
                            Button { options.paper = p } label: {
                                Text(p.label)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(active ? navyActionColor : colors.surfaceElevated)
                                    .foregroundStyle(active ? .white : colors.textSecondary)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Paper reminder strip (Matches Android v2 PrintPreviewScreen)
                HStack(spacing: 6) {
                    Image(systemName: "doc.plaintext")
                        .font(.system(size: 12))
                        .foregroundStyle(colors.secondary)
                    Text(options.paper.reminderText)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(colors.inkMuted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.surfaceContainer)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                // Margin (v2: Bawaan vs Manual 0..60 mm)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Margin (mm)").font(.system(size: 12, weight: .semibold)).foregroundStyle(colors.textHint)
                    HStack(spacing: 8) {
                        Button {
                            useManualMargin = false
                            manualMarginText = ""
                            options.marginMm = nil
                        } label: {
                            Text("Bawaan")
                                .font(.system(size: 12, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(!useManualMargin ? navyActionColor : colors.surfaceElevated)
                                .foregroundStyle(!useManualMargin ? .white : colors.textSecondary)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            useManualMargin = true
                            if manualMarginText.isEmpty {
                                manualMarginText = options.marginMm.map(String.init) ?? "10"
                                options.marginMm = SiapPrintOptions.parseManualMarginMm(manualMarginText)
                            }
                        } label: {
                            Text("Manual (0–60 mm)")
                                .font(.system(size: 12, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(useManualMargin ? navyActionColor : colors.surfaceElevated)
                                .foregroundStyle(useManualMargin ? .white : colors.textSecondary)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    if useManualMargin {
                        HStack(spacing: 8) {
                            TextField("0 - 60", text: $manualMarginText)
                                .keyboardType(.numberPad)
                                .font(.system(size: 13.5, design: .monospaced))
                                .padding(9)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .onChange(of: manualMarginText) { val in
                                    let trimmed = String(val.prefix(3))
                                    if trimmed != val { manualMarginText = trimmed }
                                    options.marginMm = SiapPrintOptions.parseManualMarginMm(trimmed)
                                }
                            Text("mm")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(colors.inkMuted)
                        }
                        if SiapPrintOptions.isMarginInvalid(manualMarginText) {
                            Text("Margin harus angka 0 sampai 60 mm")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(colors.danger)
                        }
                    }
                }

                // Pages input
                VStack(alignment: .leading, spacing: 5) {
                    Text("Halaman (kosong = semua halaman)").font(.system(size: 12, weight: .semibold)).foregroundStyle(colors.textHint)
                    TextField("Contoh: 1-3,5", text: $options.pages)
                        .font(.system(size: 13.5))
                        .padding(10)
                        .background(colors.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    if SiapPrintOptions.isPagesRangeInvalid(options.pages) {
                        Text("Rentang halaman tidak valid. Contoh: 1-3,5\(totalPdfPages > 0 ? " (dokumen ini \(totalPdfPages) halaman)" : "")")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(colors.danger)
                    }
                }

                Toggle("Paksa Cetak (abaikan peringatan status printer)", isOn: $forcePrint)
                    .font(.system(size: 12.5, weight: .medium))
                    .tint(SiapColors.brandAmber)

                Button {
                    Task { await sendToSiapPrintPc() }
                } label: {
                    HStack(spacing: 8) {
                        if isPrinting {
                            ProgressView().tint(.white).scaleEffect(0.85)
                        } else {
                            Image(systemName: "printer.fill")
                        }
                        Text(isPrinting ? "MENGIRIM KE PRINTER..." : "CETAK VIA SIAP PRINT PC")
                            .font(.system(size: 13.5, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(activeBaseUrl != nil ? Color(hex: 0x4BD367) : colors.outline)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isPrinting || activeBaseUrl == nil)
            }
            .padding(14)
            .background(colors.surface)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var airPrintSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cetak Langsung via AirPrint iOS")
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(colors.textPrimary)
            Text("Gunakan dialog cetak bawaan iPhone untuk mencetak BAP langsung ke printer Wi-Fi AirPrint yang terhubung di jaringan yang sama (mendukung pilihan jumlah salinan, rentang halaman, dan bolak-balik).")
                .font(.system(size: 12.5))
                .foregroundStyle(colors.textSecondary)

            Button {
                AirPrintHelper.present(fileURL: fileURL, jobName: title) { ok, err in
                    if ok {
                        printStatusSuccess = true
                        printStatusMsg = "Dokumen dikirim ke AirPrint iOS!"
                        app.showToast("BAP dikirim ke AirPrint")
                    } else if let err {
                        printStatusSuccess = false
                        printStatusMsg = err
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "printer.fill")
                    Text("BUKA DIALOG AIRPRINT iOS")
                        .font(.system(size: 13.5, weight: .bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(navyActionColor)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(colors.surface)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func probeServer() async {
        isProbing = true
        probeError = nil
        defer { isProbing = false }
        do {
            let base = try await SiapPrinterApiClient.shared.resolveReachableBaseUrl(config: config)
            activeBaseUrl = base
            if let info = try? await SiapPrinterApiClient.shared.getServerInfo(baseUrl: base) {
                serverInfo = info
                if selectedPrinter.isEmpty && !info.selectedPrinter.isEmpty {
                    selectedPrinter = info.selectedPrinter
                }
            }
            if let list = try? await SiapPrinterApiClient.shared.getAvailablePrinters(baseUrl: base) {
                printers = list
                if selectedPrinter.isEmpty, let def = list.first(where: \.isDefault) ?? list.first {
                    selectedPrinter = def.name
                }
            }
        } catch {
            activeBaseUrl = nil
            probeError = error.localizedDescription
        }
    }

    private func sendToSiapPrintPc() async {
        guard let base = activeBaseUrl else {
            probeError = "Server SIAP Print PC belum terhubung."
            return
        }
        isPrinting = true
        printStatusMsg = nil
        defer { isPrinting = false }
        options.saveLast()

        do {
            let pdfData: Data
            if isImage, let img = UIImage(contentsOfFile: fileURL.path) {
                let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842)
                let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
                pdfData = renderer.pdfData { ctx in
                    ctx.beginPage()
                    let aspect = min((pageRect.width - 40) / max(img.size.width, 1), (pageRect.height - 40) / max(img.size.height, 1))
                    let w = img.size.width * aspect
                    let h = img.size.height * aspect
                    img.draw(in: CGRect(x: (pageRect.width - w) / 2, y: (pageRect.height - h) / 2, width: w, height: h))
                }
            } else {
                pdfData = try Data(contentsOf: fileURL)
            }

            let res = try await SiapPrinterApiClient.shared.printDocumentPdf(
                baseUrl: base,
                printerName: selectedPrinter,
                pdfData: pdfData,
                documentTitle: title,
                options: options,
                forcePrint: forcePrint
            )
            var updatedCfg = config
            updatedCfg.printerName = selectedPrinter
            updatedCfg.save()
            printStatusSuccess = true
            printStatusMsg = "Berhasil dikirim ke \(res.printer) (\(res.pages > 0 ? "\(res.pages) hal • " : "")\(res.status))"
            app.showToast("BAP berhasil dikirim ke printer \(res.printer)!")
        } catch {
            printStatusSuccess = false
            printStatusMsg = "Gagal cetak: \(error.localizedDescription)"
        }
    }
}

// MARK: - Printer Settings Sheet (Matches Android Akun > PrinterSettingsDialogKt)

struct PrinterSettingsSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let colors: SiapColors

    @State private var config = PrinterConnectionConfig.load()
    @State private var portText = "1234"
    @State private var isTesting = false
    @State private var testMessage: String?
    @State private var testSuccess = false
    @State private var discoveredPrinters: [SiapPrinterEntry] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 11) {
                        Text("Mode Koneksi SIAP Print PC")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(colors.textPrimary)

                        Picker("Mode", selection: $config.mode) {
                            ForEach(PrinterConnectionMode.allCases) { m in
                                Text(m.label).tag(m)
                            }
                        }
                        .pickerStyle(.menu)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colors.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text("IP Lokal / Wi-Fi Kantor (contoh: 172.16.4.253)").font(.system(size: 11.5)).foregroundStyle(colors.textHint)
                            TextField("172.16.x.x atau 192.168.x.x", text: $config.lanIp)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(size: 13.5, design: .monospaced))
                                .padding(10)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Tailscale IP (contoh: 100.90.255.113)").font(.system(size: 11.5)).foregroundStyle(colors.textHint)
                            TextField("100.x.x.x", text: $config.tailscaleIp)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(size: 13.5, design: .monospaced))
                                .padding(10)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Tailscale Funnel URL (Default Android: https://fqrbc.taile81f15.ts.net)").font(.system(size: 11.5)).foregroundStyle(colors.textHint)
                            TextField("https://fqrbc.taile81f15.ts.net", text: $config.funnelUrl)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(size: 13.5, design: .monospaced))
                                .padding(10)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Port SIAP Print (default: 1234)").font(.system(size: 11.5)).foregroundStyle(colors.textHint)
                            TextField("1234", text: $portText)
                                .keyboardType(.numberPad)
                                .font(.system(size: 13.5, design: .monospaced))
                                .padding(10)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }

                        if !discoveredPrinters.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Printer Default").font(.system(size: 11.5)).foregroundStyle(colors.textHint)
                                Picker("Printer", selection: $config.printerName) {
                                    Text("Printer Default PC").tag("")
                                    ForEach(discoveredPrinters) { pr in
                                        Text(pr.name).tag(pr.name)
                                    }
                                }
                                .pickerStyle(.menu)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(colors.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                        }

                        if let msg = testMessage {
                            Text(msg)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(testSuccess ? colors.success : colors.danger)
                        }

                        HStack(spacing: 8) {
                            SiapOutlinedButton(
                                isTesting ? "Menguji..." : "Tes Koneksi",
                                icon: "wifi",
                                color: colors.secondary,
                                bg: colors.surfaceElevated
                            ) {
                                Task { await testConnection() }
                            }
                            .disabled(isTesting)

                            SiapFilledButton(
                                "Simpan",
                                icon: "checkmark.circle.fill",
                                bg: colors.primaryAction,
                                fg: colors.onPrimaryAction
                            ) {
                                config.port = Int(portText) ?? PrinterConnectionConfig.defaultPort
                                if !config.isConfigured {
                                    config.funnelUrl = PrinterConnectionConfig.defaultFunnelUrl
                                }
                                config.save()
                                app.showToast("Pengaturan SIAP Print disimpan")
                                dismiss()
                            }
                        }

                        SiapOutlinedButton(
                            "Reset ke Server Default Android (FQRBC)",
                            icon: "arrow.counterclockwise",
                            color: SiapColors.brandAmber,
                            bg: colors.surfaceElevated
                        ) {
                            config = PrinterConnectionConfig()
                            portText = "\(PrinterConnectionConfig.defaultPort)"
                            config.save()
                            Task { await testConnection() }
                        }
                    }
                    .padding(14)
                    .background(colors.surface)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.cardBorder, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(14)
            }
            .background(colors.backdrop.ignoresSafeArea())
            .navigationTitle("Pengaturan Printer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Tutup") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        pasteSmartClipboard()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 12, weight: .bold))
                            Text("Tempel")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(colors.accentContainer)
                        .foregroundStyle(colors.onAccentContainer)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .onAppear {
                portText = "\(config.port)"
            }
        }
    }

    private func pasteSmartClipboard() {
        let raw = UIPasteboard.general.string ?? ""
        guard let parsed = PrinterConnectionConfig.parseSmartUrl(raw, defaultPort: Int(portText) ?? PrinterConnectionConfig.defaultPort) else {
            app.showToast("Clipboard tidak berisi alamat printer yang valid")
            return
        }
        config.applySmartAddress(parsed)
        portText = "\(config.port)"
        app.showToast("Alamat \(parsed.mode.shortLabel) ditempel: \(parsed.hostOrUrl)")
    }

    private func testConnection() async {
        isTesting = true
        testMessage = nil
        defer { isTesting = false }
        config.port = Int(portText) ?? PrinterConnectionConfig.defaultPort
        do {
            let base = try await SiapPrinterApiClient.shared.resolveReachableBaseUrl(config: config)
            let probe = await SiapPrinterApiClient.shared.probeWithLatency(baseUrl: base)
            let info = try? await SiapPrinterApiClient.shared.getServerInfo(baseUrl: base)
            let list = (try? await SiapPrinterApiClient.shared.getAvailablePrinters(baseUrl: base)) ?? []
            discoveredPrinters = list
            if let info {
                if config.tailscaleIp.isEmpty && !info.tailscaleIp.isEmpty { config.tailscaleIp = info.tailscaleIp }
                if config.lanIp.isEmpty && !info.localIp.isEmpty { config.lanIp = info.localIp }
                if config.funnelUrl.isEmpty && !info.tailscaleFunnelDomain.isEmpty { config.funnelUrl = info.tailscaleFunnelDomain }
                if config.printerName.isEmpty && !info.selectedPrinter.isEmpty { config.printerName = info.selectedPrinter }
            }
            config.save()
            testSuccess = true
            let cap = info?.capabilitiesSummary() ?? base
            let latText = probe.latencyMs > 0 ? " • \(probe.latencyMs) ms" : ""
            testMessage = "✓ Terhubung (\(cap)\(latText)) • \(list.count) printer terdeteksi"
        } catch {
            testSuccess = false
            testMessage = error.localizedDescription
        }
    }
}

// MARK: - Live Windows Spooler Queue Monitor (Exact Port of Android v2.0.0 PrintMonitorOverlayDialog)

struct PrintMonitorOverlaySheet: View {
    @Environment(\.dismiss) private var dismiss

    let documentTitle: String
    let pageCount: Int
    let paperLabel: String
    let printerName: String
    let baseUrl: String?
    let isPrinting: Bool
    let colors: SiapColors

    @State private var selectedTab = 0 // 0 = Dokumen Saya, 1 = Semua Antrean
    @State private var isRefreshing = false
    @State private var printerStatus: SiapPrinterStatusInfo?
    @State private var spoolerJobs: [SpoolerQueueJob] = []
    @State private var queueSupported = true
    @State private var errorText: String?

    private var activeQueueCount: Int {
        max(spoolerJobs.count, printerStatus?.jobCount ?? 0)
    }

    private var statusBadge: (label: String, tone: V2StatusTone) {
        if let err = errorText, !err.isEmpty { return ("Gagal", .siap) }
        if isPrinting { return ("Spooling", .pending) }
        if let st = printerStatus {
            if st.isOffline { return ("Offline", .siap) }
            let low = st.status.lowercased()
            if low.contains("error") { return ("Error", .siap) }
            if low.contains("print") || low.contains("aktif") { return ("Mencetak", .selesai) }
            if low.contains("idle") || low.contains("ready") { return ("Siap", .proses) }
            return (st.status.capitalized, .selesai)
        }
        return ("Cek Status", .neutral)
    }

    var body: some View {
        VStack(spacing: 0) {
            V2TonalTopBar(
                title: "Status & Antrean Printer",
                subtitle: printerName,
                colors: colors,
                onBack: { dismiss() },
                backIcon: "xmark"
            )

            Picker("Tab Antrean", selection: $selectedTab) {
                Text("Dokumen Saya").tag(0)
                Text("Semua Antrean (\(activeQueueCount))").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if selectedTab == 0 {
                        myDocumentCard
                    } else {
                        allQueueSection
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }

            HStack(spacing: 10) {
                SiapOutlinedButton(
                    isRefreshing ? "Menyegarkan..." : "Segarkan",
                    icon: "arrow.clockwise",
                    color: colors.secondary,
                    bg: colors.surfaceContainer
                ) {
                    Task { await refreshSpooler() }
                }
                .disabled(isRefreshing)

                SiapFilledButton(
                    isPrinting ? "Memproses..." : "Tutup",
                    bg: colors.primary,
                    fg: colors.onPrimary
                ) {
                    dismiss()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(colors.surface)
            .overlay(alignment: .top) { Rectangle().fill(colors.border).frame(height: 1) }
        }
        .background(colors.canvas.ignoresSafeArea())
        .task {
            await refreshSpooler()
        }
    }

    private var myDocumentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(documentTitle)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(colors.ink)
                    .lineLimit(2)
                Spacer()
                V2StatusChip(text: statusBadge.label, tone: statusBadge.tone, colors: colors)
            }

            Text("\(pageCount > 0 ? "\(pageCount) hal" : "PDF") · Kertas: \(paperLabel) · \(printerName)")
                .font(.system(size: 12))
                .foregroundStyle(colors.inkMuted)

            HStack(spacing: 8) {
                if isPrinting || isRefreshing {
                    ProgressView().tint(colors.secondary).scaleEffect(0.85)
                } else {
                    Image(systemName: errorText != nil ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(errorText != nil ? colors.danger : colors.statusProsesFg)
                }
                Text(statusBoxText)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(errorText != nil ? colors.danger : colors.ink)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colors.surfaceContainer)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(14)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(colors.border, lineWidth: 1))
    }

    private var statusBoxText: String {
        if let err = errorText, !err.isEmpty { return err }
        if isPrinting { return "Mengirim dokumen ke antrean Windows Spooler..." }
        if isRefreshing { return "Memeriksa status printer kantor..." }
        return "Printer siap menerima perintah cetak (antrean aktif: \(activeQueueCount))."
    }

    private var allQueueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Antrean Windows Spooler")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(colors.ink)
                Spacer()
                V2StatusChip(
                    text: "\(activeQueueCount) aktif",
                    tone: activeQueueCount > 0 ? .pending : .neutral,
                    colors: colors
                )
            }

            if isPrinting {
                HStack {
                    Text("\(documentTitle) (Anda)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(colors.onAccentContainer)
                        .lineLimit(1)
                    Spacer()
                    V2StatusChip(text: "Spooling", tone: .pending, colors: colors)
                }
                .padding(10)
                .background(colors.accentContainer)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !spoolerJobs.isEmpty {
                ForEach(Array(spoolerJobs.enumerated()), id: \.element.id) { idx, job in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("#\(idx + 1) \(job.documentName)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(colors.ink)
                                .lineLimit(2)
                            let pageInfo = job.totalPages > 0 ? "\(job.pagesPrinted)/\(job.totalPages) hal" : ""
                            let meta = [pageInfo, job.submittedAt].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !meta.isEmpty {
                                Text(meta)
                                    .font(.system(size: 11))
                                    .foregroundStyle(colors.inkMuted)
                            }
                        }
                        Spacer()
                        V2StatusChip(
                            text: job.status.capitalized,
                            tone: job.status.lowercased().contains("print") ? .selesai : .pending,
                            colors: colors
                        )
                    }
                    .padding(11)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(colors.border, lineWidth: 1))
                }
            } else if queueSupported {
                Text("Tidak ada dokumen lain dalam antrean aktif printer saat ini.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(colors.inkMuted)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.border, lineWidth: 1))
            } else {
                Text("Server SIAP Print di PC belum menyediakan daftar rincian semua antrean aktif (GET /queue). Menampilkan jumlah job_count real-time saja agar tidak tercampur dengan riwayat cetak (/jobs).")
                    .font(.system(size: 12))
                    .foregroundStyle(colors.inkMuted)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(colors.border, lineWidth: 1))
            }
        }
    }

    private func refreshSpooler() async {
        guard let base = baseUrl else {
            errorText = "Server SIAP Print PC belum terhubung."
            return
        }
        isRefreshing = true
        errorText = nil
        defer { isRefreshing = false }

        let pName = printerName == "Default PC" ? nil : printerName
        do {
            let st = try await SiapPrinterApiClient.shared.getPrinterStatus(baseUrl: base, printerName: pName)
            printerStatus = st
            if st.queueSupported {
                spoolerJobs = st.spoolerJobs
                queueSupported = true
                return
            }
            if let q = try await SiapPrinterApiClient.shared.getActiveQueue(baseUrl: base, printerName: pName) {
                spoolerJobs = q
                queueSupported = true
            } else {
                spoolerJobs = []
                queueSupported = false
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
