import SwiftUI
import WebKit
import UIKit

// MARK: - Android-Parity Barcon & Kendala/Temuan Google Form Models
// Exact Swift port of:
// - BarconFormFieldType.kt / BarconFieldOption.kt / BarconFormField.kt
// - BarconFormSchema.kt / BarconOfficerMatcher.kt
// - BarconFormClient.kt (buildPrefilledViewFormUrl)
// - HomeViewModel.prefillBarconAnswers + HomeViewModelHelpersKt.inferInspectionClusterHelper
// - MaskedGoogleFormScreenKt (buildGoogleFormMaskingJs + submission detection)

enum BarconFormConstants {
    static let barconFormId = "1FAIpQLSfqSZrmToIvHdus4wQ_8JNGY50MEjIkZirqM2CSbdVdIQ0zHA"
    static let kendalaTemuanFormId = "1FAIpQLSekG2MQzmbuTxR8d2CRs-QjqDoipBn8CRK2ptGRGv2jZqAZ0Q"
    static let closedMessage = "Form sudah ditutup oleh Loket PKB, silahkan aju barcon ke Loket PKB"
    static let closedIndicatorPattern = "no longer accepting|tidak lagi menerima|sudah ditutup|tidak menerima respons|tidak menerima tanggapan"

    /// Genuine iOS Mobile Safari UA so accounts.google.com Sign-In & Google Drive Picker never block WKWebView.
    static let safariMobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"

    static let trustedGoogleHostSuffixes = [
        "google.com",
        "google.co.id",
        "gstatic.com",
        "googleusercontent.com",
        "googleapis.com",
        "youtube.com"
    ]

    static func viewFormUrlString(formId: String) -> String {
        "https://docs.google.com/forms/d/e/\(formId)/viewform"
    }

    static func viewFormUrl(formId: String) -> URL {
        URL(string: viewFormUrlString(formId: formId))!
    }

    static func isTrustedGoogleHost(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "about" || scheme == "blob" || scheme == "data" { return true }
        guard scheme == "https" || scheme == "http", let rawHost = url.host?.lowercased() else { return false }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        for suffix in trustedGoogleHostSuffixes {
            if host == suffix || host.hasSuffix(".\(suffix)") {
                return true
            }
        }
        return false
    }
}

enum BarconFormFieldType: String, Codable, Equatable {
    case shortText
    case paragraph
    case dropdown
    case radio
    case checkbox
    case date
    case time
    case fileUpload
    case sectionHeader
    case unsupported
}

struct BarconFieldOption: Codable, Equatable {
    let label: String
    let isOther: Bool
    let goToSectionId: Int64?
    let rawValue: String
}

struct BarconFormField: Codable, Equatable {
    let questionId: Int64
    let subId: Int64
    let title: String
    let description: String
    let type: BarconFormFieldType
    let required: Bool
    let options: [BarconFieldOption]
    let sectionIndex: Int
    let sectionEndAction: Int?

    var entryKey: String { "entry.\(subId)" }

    var hasOtherOption: Bool {
        options.contains(where: \.isOther)
    }

    var selectableOptions: [String] {
        options.filter { !$0.isOther }.map(\.label)
    }

    // Exact port of BarconFormField.kt field classifiers
    var isPibField: Bool {
        (type == .shortText || type == .paragraph)
            && title.range(of: "pib", options: .caseInsensitive) != nil
    }

    var isTanggalPibField: Bool {
        if type == .date { return true }
        return type == .shortText && (
            title.range(of: "tgl", options: .caseInsensitive) != nil
            || title.range(of: "tanggal", options: .caseInsensitive) != nil
        )
    }

    var isOfficerField: Bool {
        (type == .dropdown || type == .radio)
            && (title.range(of: "pemeriksa", options: .caseInsensitive) != nil
                || title.range(of: "ppf", options: .caseInsensitive) != nil)
            && title.range(of: "bko", options: .caseInsensitive) == nil
    }

    var isOfficerBkoField: Bool {
        (type == .shortText || type == .paragraph)
            && title.range(of: "bko", options: .caseInsensitive) != nil
    }

    var isNipField: Bool {
        guard type == .shortText || type == .paragraph else { return false }
        return title.range(of: "\\bnip\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    var isCompanyField: Bool {
        (type == .shortText || type == .paragraph)
            && (title.range(of: "perusahaan", options: .caseInsensitive) != nil
                || title.range(of: "importir", options: .caseInsensitive) != nil)
    }

    var isClusterField: Bool {
        (type == .radio || type == .dropdown || type == .checkbox)
            && title.range(of: "cluster", options: .caseInsensitive) != nil
    }

    var isLokasiField: Bool {
        (type == .radio || type == .dropdown)
            && title.range(of: "lokasi", options: .caseInsensitive) != nil
    }

    func resolveRawOptionValue(_ selectedLabel: String) -> String {
        let trimmed = selectedLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let exact = options.first(where: { !$0.isOther && $0.label == trimmed }) {
            return exact.rawValue
        }
        if let ci = options.first(where: { !$0.isOther && $0.label.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return ci.rawValue
        }
        return trimmed
    }
}

struct BarconFieldAnswer: Equatable {
    var textValue: String = ""
    var otherText: String = ""
    var multiValues: [String] = []
}

struct BarconFormSchema: Codable, Equatable {
    let formTitle: String
    let formDescription: String
    let formId: String
    let fields: [BarconFormField]
    let updatedAt: TimeInterval

    /// Exact port of Android BarconFormSchema.Companion.parseFromPublicJson + parseQuestion
    static func parseFromPublicJson(_ rawJson: String, formId: String) -> BarconFormSchema? {
        guard let data = rawJson.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              root.count > 1,
              let formInfo = root[1] as? [Any] else {
            return nil
        }

        let formDescription = cleanMetaString(formInfo.count > 0 ? formInfo[0] : nil)
        var formTitle = cleanMetaString(formInfo.count > 8 ? formInfo[8] : nil)
        if formTitle.isEmpty {
            formTitle = formId == BarconFormConstants.kendalaTemuanFormId
                ? "LAPORAN KENDALA DAN TEMUAN"
                : "REKAPITULASI DATA BARCON"
        }

        let rawQuestions = (formInfo.count > 1 ? formInfo[1] as? [Any] : nil) ?? []
        var parsedFields: [BarconFormField] = []
        var sectionIndex = 0

        for item in rawQuestions {
            guard let qArr = item as? [Any] else { continue }
            let rawType = intValue(qArr.count > 3 ? qArr[3] : nil) ?? -1
            if rawType == 8 {
                sectionIndex += 1
            }
            if let field = parseQuestion(qArr, sectionIndex: sectionIndex) {
                parsedFields.append(field)
            }
        }

        guard !parsedFields.isEmpty else { return nil }
        return BarconFormSchema(
            formTitle: formTitle,
            formDescription: formDescription,
            formId: formId,
            fields: parsedFields,
            updatedAt: Date().timeIntervalSince1970
        )
    }

    private static func parseQuestion(_ qArr: [Any], sectionIndex: Int) -> BarconFormField? {
        let questionId = int64Value(qArr.count > 0 ? qArr[0] : nil) ?? 0
        let title = cleanMetaString(qArr.count > 1 ? qArr[1] : nil)
        let description = cleanMetaString(qArr.count > 2 ? qArr[2] : nil)
        let rawType = intValue(qArr.count > 3 ? qArr[3] : nil) ?? -1

        let fieldType: BarconFormFieldType
        switch rawType {
        case 0: fieldType = .shortText
        case 1: fieldType = .paragraph
        case 2: fieldType = .radio
        case 3: fieldType = .dropdown
        case 4: fieldType = .checkbox
        case 6, 8: fieldType = .sectionHeader
        case 9: fieldType = .date
        case 10: fieldType = .time
        case 13: fieldType = .fileUpload
        default: fieldType = .unsupported
        }

        if fieldType == .unsupported { return nil }

        if fieldType == .sectionHeader {
            var endAction: Int?
            if qArr.count > 5 {
                if let actionArr = qArr[5] as? [Any], !actionArr.isEmpty {
                    endAction = intValue(actionArr[0])
                } else {
                    endAction = intValue(qArr[5])
                }
            }
            if rawType == 8 && title.isEmpty && description.isEmpty {
                return nil
            }
            return BarconFormField(
                questionId: questionId,
                subId: questionId,
                title: title,
                description: description,
                type: .sectionHeader,
                required: false,
                options: [],
                sectionIndex: sectionIndex,
                sectionEndAction: endAction
            )
        }

        guard qArr.count > 4,
              let entries = qArr[4] as? [Any],
              let firstEntry = entries.first as? [Any],
              let subId = int64Value(firstEntry.count > 0 ? firstEntry[0] : nil),
              subId > 0 else {
            return nil
        }

        let isRequired = (intValue(firstEntry.count > 2 ? firstEntry[2] : nil) ?? 0) == 1
        var options: [BarconFieldOption] = []

        if firstEntry.count > 1, let rawOpts = firstEntry[1] as? [Any] {
            for rawOpt in rawOpts {
                guard let optArr = rawOpt as? [Any] else { continue }
                let rawVal = rawStringPreservingSpaces(optArr.count > 0 ? optArr[0] : nil)
                let label = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
                let goToRaw = optArr.count > 2 ? int64Value(optArr[2]) : nil
                let goToSectionId: Int64? = (goToRaw != nil && goToRaw != 0) ? goToRaw : nil
                let isOther = (optArr.count > 4 ? (intValue(optArr[4]) ?? 0) : 0) == 1

                if isOther {
                    options.append(BarconFieldOption(
                        label: label.isEmpty ? "Lainnya" : label,
                        isOther: true,
                        goToSectionId: goToSectionId,
                        rawValue: rawVal
                    ))
                } else if !label.isEmpty {
                    options.append(BarconFieldOption(
                        label: label,
                        isOther: false,
                        goToSectionId: goToSectionId,
                        rawValue: rawVal
                    ))
                }
            }
        }

        return BarconFormField(
            questionId: questionId,
            subId: subId,
            title: title,
            description: description,
            type: fieldType,
            required: isRequired,
            options: options,
            sectionIndex: sectionIndex,
            sectionEndAction: nil
        )
    }

    private static func cleanMetaString(_ any: Any?) -> String {
        guard let any, !(any is NSNull) else { return "" }
        let s = String(describing: any).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.lowercased() == "null" ? "" : s
    }

    private static func rawStringPreservingSpaces(_ any: Any?) -> String {
        guard let any, !(any is NSNull) else { return "" }
        let s = String(describing: any)
        return s == "null" ? "" : s
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func int64Value(_ any: Any?) -> Int64? {
        if let n = any as? Int64 { return n }
        if let n = any as? Int { return Int64(n) }
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String { return Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    /// Extracts balanced JSON array from `FB_PUBLIC_LOAD_DATA_ = [...]` in raw Google Form HTML.
    static func extractPublicLoadDataJson(from html: String) -> String? {
        guard let marker = html.range(of: "FB_PUBLIC_LOAD_DATA_") else { return nil }
        guard let eqIdx = html[marker.upperBound...].firstIndex(of: "=") else { return nil }
        guard let startIdx = html[eqIdx...].firstIndex(of: "[") else { return nil }

        var inString = false
        var escaped = false
        var depth = 0
        var idx = startIdx
        while idx < html.endIndex {
            let ch = html[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "[" {
                    depth += 1
                } else if ch == "]" {
                    depth -= 1
                    if depth == 0 {
                        return String(html[startIdx...idx])
                    }
                }
            }
            idx = html.index(after: idx)
        }
        return nil
    }
}

// MARK: - Persistent Schema Cache (Per Form ID)

enum BarconSchemaCache {
    private static func key(for formId: String) -> String {
        "siapneo_ios_barcon_schema_v1_\(formId)"
    }

    static func load(formId: String) -> BarconFormSchema? {
        guard let data = UserDefaults.standard.data(forKey: key(for: formId)) else { return nil }
        return try? JSONDecoder().decode(BarconFormSchema.self, from: data)
    }

    static func save(_ schema: BarconFormSchema) {
        if let data = try? JSONEncoder().encode(schema) {
            UserDefaults.standard.set(data, forKey: key(for: schema.formId))
        }
    }

    /// Best-effort fetch for public Google Forms (e.g. Kendala/Temuan) so first open is instantly prefilled.
    static func fetchPublicSchemaIfAccessible(formId: String) async -> BarconFormSchema? {
        let url = BarconFormConstants.viewFormUrl(formId: formId)
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue(BarconFormConstants.safariMobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8),
              let rawJson = BarconFormSchema.extractPublicLoadDataJson(from: html),
              let schema = BarconFormSchema.parseFromPublicJson(rawJson, formId: formId) else {
            return nil
        }
        save(schema)
        return schema
    }
}

// MARK: - Exact Port of Android BarconOfficerMatcher.kt

enum BarconOfficerMatcher {
    private static let titles: Set<String> = [
        "AMD", "AM", "SE", "SH", "SSOS", "SAK", "SAB", "SAP", "SSI", "SKOM",
        "ST", "MM", "MSI", "MH", "STR", "AP", "AK", "DRS", "DRA", "DR", "IR",
        "H", "HJ", "SPD", "SAKT", "SPSI", "SIP", "STP", "SST", "MT", "MA",
        "ME", "MSC", "MBA", "PHD", "PROF", "PPF", "BKO", "NIP", "CPNS"
    ]

    private static let commonAbbrPrefixes: [String: [String]] = [
        "M": ["MUH", "MOCH", "MOH", "MUHAMMAD", "MUHAMAD", "MOCHAMAD", "MOHAMMAD", "MOHAMAD"],
        "MUH": ["MUHAMMAD", "MUHAMAD"],
        "MOCH": ["MOCHAMAD", "MOCHAMMAD"],
        "MOH": ["MOHAMMAD", "MOHAMAD"],
        "A": ["ABDUL", "ACHMAD", "AHMAD"],
        "ABD": ["ABDUL", "ABDUR"],
        "ACH": ["ACHMAD"],
        "R": ["RADEN", "RAHMAT", "RIZKY", "RIZKI"]
    ]

    static func matchOfficer(userName: String, options: [String]) -> String? {
        let trimmed = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !options.isEmpty else { return nil }

        let targetNorm = collapseUpper(trimmed)
        if let exact = options.first(where: { collapseUpper($0) == targetNorm }) {
            return exact
        }

        let userTokens = tokenizeWithoutTitles(trimmed)
        guard !userTokens.isEmpty else { return nil }

        var bestScore = 0.0
        var secondBest = 0.0
        var bestOption: String?

        for option in options {
            let optTokens = tokenizeWithoutTitles(option)
            guard !optTokens.isEmpty else { continue }
            let score = scoreTokenLists(userTokens, optTokens)
            if score > bestScore {
                secondBest = bestScore
                bestScore = score
                bestOption = option
            } else if score > secondBest {
                secondBest = score
            }
        }

        guard let best = bestOption else { return nil }
        if bestScore >= 0.74 { return best }
        if bestScore >= 0.66 && (bestScore - secondBest) >= 0.18 { return best }
        return nil
    }

    static func tokenizeWithoutTitles(_ name: String) -> [String] {
        var s = name.uppercased()
        s = s.replacingOccurrences(of: "[,;/|()\\[\\]]", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: ".", with: " ")
        s = s.replacingOccurrences(of: "-", with: " ")
        s = s.replacingOccurrences(of: "'", with: "")
        s = s.replacingOccurrences(of: "\"", with: "")
        return s
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !titles.contains($0) }
    }

    private static func collapseUpper(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    private static func scoreTokenLists(_ list1: [String], _ list2: [String]) -> Double {
        if list1 == list2 { return 1.0 }
        let joined1 = list1.joined()
        let joined2 = list2.joined()
        if joined1 == joined2 && joined1.count >= 4 { return 0.98 }

        var used = Array(repeating: false, count: list2.count)
        var matchedCount = 0
        var substantiveMatches = 0
        var totalSim = 0.0

        for t1 in list1 {
            var bestIdx = -1
            var bestSim = 0.0
            for i in 0..<list2.count where !used[i] {
                let sim = tokenSimilarity(t1, list2[i])
                if sim > bestSim {
                    bestSim = sim
                    bestIdx = i
                }
            }
            if bestIdx >= 0 && bestSim >= 0.68 {
                used[bestIdx] = true
                totalSim += bestSim
                matchedCount += 1
                if t1.count >= 3 && list2[bestIdx].count >= 3 && bestSim >= 0.78 {
                    substantiveMatches += 1
                }
            }
        }

        if matchedCount == 0 {
            let lev = normalizedLevenshtein(joined1, joined2)
            return lev >= 0.84 ? lev * 0.9 : 0.0
        }
        if substantiveMatches == 0 {
            return 0.0
        }

        let dMin = Double(min(list1.count, list2.count))
        let dMax = Double(max(list1.count, list2.count))
        let dMatch = Double(matchedCount)
        let score = (((dMatch / dMax) * 0.45) + ((dMatch / dMin) * 0.55)) * (totalSim / dMatch)
        return (matchedCount == 1 && dMax >= 3.0) ? score * 0.78 : score
    }

    private static func tokenSimilarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1.0 }
        if a.isEmpty || b.isEmpty { return 0.0 }

        if isAbbreviationMatch(a, b) || isAbbreviationMatch(b, a) {
            return 0.90
        }

        if (a.count == 1 && b.count >= 2 && b.hasPrefix(a))
            || (b.count == 1 && a.count >= 2 && a.hasPrefix(b)) {
            return 0.78
        }

        let minLen = min(a.count, b.count)
        if minLen >= 3 && (a.hasPrefix(b) || b.hasPrefix(a)) {
            return 0.88
        }

        return normalizedLevenshtein(a, b)
    }

    private static func isAbbreviationMatch(_ shortToken: String, _ longToken: String) -> Bool {
        guard let expansions = commonAbbrPrefixes[shortToken] else { return false }
        for exp in expansions {
            if longToken == exp || longToken.hasPrefix(exp) || exp.hasPrefix(longToken) {
                return true
            }
        }
        return false
    }

    static func normalizedLevenshtein(_ s1: String, _ s2: String) -> Double {
        let a = Array(s1)
        let b = Array(s2)
        if a.isEmpty && b.isEmpty { return 1.0 }
        if a.isEmpty || b.isEmpty { return 0.0 }

        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]
            row[0] = i
            for j in 1...b.count {
                let temp = row[j]
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                row[j] = min(row[j] + 1, min(row[j - 1] + 1, prev + cost))
                prev = temp
            }
        }
        return 1.0 - (Double(row[b.count]) / Double(max(a.count, b.count)))
    }
}

// MARK: - Exact Port of Android Prefill & URL Builder (HomeViewModel + BarconFormClient)

struct BarconPrefillResult {
    let answers: [Int64: BarconFieldAnswer]
    let filledFieldLabels: [String]
    let url: URL
}

enum BarconPrefillEngine {
    /// Exact port of Android PibTicketDropdownItem.Companion.parseIsoOrSlashYmd
    static func parseIsoOrSlashYmd(_ raw: String) -> (year: Int, month: Int, day: Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let dateToken = trimmed.split(whereSeparator: { $0 == " " || $0 == "T" }).first.map(String.init) ?? trimmed
        guard !dateToken.isEmpty else { return nil }

        let parts = dateToken.split(whereSeparator: { $0 == "-" || $0 == "/" }).map(String.init)
        guard parts.count == 3,
              let p0 = Int(parts[0]),
              let p1 = Int(parts[1]),
              let p2 = Int(parts[2]) else {
            return nil
        }

        if parts[0].count == 4 {
            return (p0, p1, p2)
        } else if parts[2].count == 4 {
            return (p2, p1, p0)
        } else if parts[2].count == 2 {
            return (2000 + p2, p1, p0)
        }
        return nil
    }

    static func formatDateIso(_ raw: String) -> String {
        guard let d = parseIsoOrSlashYmd(raw) else { return "" }
        return String(format: "%04d-%02d-%02d", d.year, d.month, d.day)
    }

    static func formatDateDdMmYyyy(_ raw: String) -> String {
        guard let d = parseIsoOrSlashYmd(raw) else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(format: "%02d/%02d/%04d", d.day, d.month, d.year)
    }

    static func cleanServerField(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == "-" || t.lowercased() == "null" { return "" }
        return t
    }

    /// Exact port of Android HomeViewModelHelpersKt.inferInspectionClusterHelper
    static func inferInspectionCluster(clusterText: String, tpsText: String, options: [String]) -> String? {
        let combined = "\(clusterText) \(tpsText)".uppercased()
        if combined.contains("GRAHA") {
            return options.first(where: { $0.range(of: "GRAHA", options: .caseInsensitive) != nil })
        }
        if combined.contains("NPCT") {
            return options.first(where: { $0.range(of: "NPCT", options: .caseInsensitive) != nil })
        }
        if combined.contains("TER3") || combined.contains("TERMINAL 3") || combined.contains("T3") {
            return options.first(where: { $0.range(of: "TER3", options: .caseInsensitive) != nil })
        }
        if cleanServerField(tpsText).isEmpty && cleanServerField(clusterText).isEmpty {
            return nil
        }
        return options.first(where: { $0.range(of: "LAINNYA", options: .caseInsensitive) != nil })
    }

    /// Safe location inference for LOKASI BARCON: only selects when TPS/cluster uniquely matches 1 option
    /// (e.g. NPCT -> "POSKO NPCT 1"; never guesses between multiple Graha floors).
    private static func inferUnambiguousLokasi(clusterText: String, tpsText: String, options: [String]) -> String? {
        let combined = "\(clusterText) \(tpsText)".uppercased()
        if combined.contains("NPCT") {
            let hits = options.filter { $0.range(of: "NPCT", options: .caseInsensitive) != nil }
            if hits.count == 1 { return hits[0] }
        }
        if combined.contains("GRAHA") {
            let hits = options.filter { $0.range(of: "GRAHA", options: .caseInsensitive) != nil }
            if hits.count == 1 { return hits[0] }
        }
        if combined.contains("TER3") || combined.contains("TERMINAL 3") {
            let hits = options.filter {
                $0.range(of: "TER3", options: .caseInsensitive) != nil
                || $0.range(of: "TERMINAL 3", options: .caseInsensitive) != nil
            }
            if hits.count == 1 { return hits[0] }
        }
        return nil
    }

    /// Exact port of Android HomeViewModel.prefillBarconAnswers + buildPrefilledViewFormUrl
    static func prefill(
        schema: BarconFormSchema,
        pib: PibDocument,
        session: UserSession?,
        isKendalaTemuan: Bool
    ) -> BarconPrefillResult {
        var answers: [Int64: BarconFieldAnswer] = [:]
        var filledLabels: [String] = []
        var seenLabels: Set<String> = []

        func recordLabel(_ label: String) {
            let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && !seenLabels.contains(clean.lowercased()) {
                seenLabels.insert(clean.lowercased())
                filledLabels.append(clean)
            }
        }

        let namaPemeriksa = cleanServerField(session?.namaPemeriksa ?? session?.displayName ?? "")
        let nip = cleanServerField(session?.nip ?? "")
        let noPib = cleanServerField(pib.noPib)
        let tglIso = formatDateIso(pib.tglPib)
        let tglDdMmYyyy = formatDateDdMmYyyy(pib.tglPib)
        let importir = cleanServerField(pib.importir)
        let cluster = cleanServerField(pib.cluster)
        let tps = cleanServerField(pib.kodeTps)

        let officerField = schema.fields.first(where: \.isOfficerField)
        let matchedOfficer: String? = officerField.flatMap { field in
            BarconOfficerMatcher.matchOfficer(userName: namaPemeriksa, options: field.selectableOptions)
        }

        for field in schema.fields {
            if field.isPibField {
                if !noPib.isEmpty {
                    answers[field.subId] = BarconFieldAnswer(textValue: noPib)
                    recordLabel("No PIB")
                }
            } else if field.isTanggalPibField {
                let val = field.type == .date ? tglIso : tglDdMmYyyy
                if !val.isEmpty {
                    answers[field.subId] = BarconFieldAnswer(textValue: val)
                    recordLabel("Tgl PIB")
                }
            } else if field.isOfficerField {
                var selected: String? = matchedOfficer
                if selected == nil && isKendalaTemuan {
                    selected = field.selectableOptions.first(where: {
                        $0.caseInsensitiveCompare("BKO") == .orderedSame
                    })
                }
                if let selected, !selected.isEmpty {
                    answers[field.subId] = BarconFieldAnswer(textValue: selected)
                    recordLabel("Pemeriksa")
                }
            } else if field.isOfficerBkoField {
                if isKendalaTemuan {
                    let bkoVal = (matchedOfficer == nil && !namaPemeriksa.isEmpty) ? namaPemeriksa : "-"
                    answers[field.subId] = BarconFieldAnswer(textValue: bkoVal)
                    recordLabel("PPF BKO")
                } else if matchedOfficer == nil && !namaPemeriksa.isEmpty {
                    answers[field.subId] = BarconFieldAnswer(textValue: namaPemeriksa)
                    recordLabel("PPF BKO")
                }
            } else if field.isNipField {
                if !nip.isEmpty {
                    answers[field.subId] = BarconFieldAnswer(textValue: nip)
                    recordLabel("NIP")
                }
            } else if field.isCompanyField {
                if !importir.isEmpty {
                    answers[field.subId] = BarconFieldAnswer(textValue: importir)
                    recordLabel("Importir")
                }
            } else if field.isClusterField && !isKendalaTemuan {
                if let inferred = inferInspectionCluster(clusterText: cluster, tpsText: tps, options: field.selectableOptions),
                   !inferred.isEmpty {
                    if field.type == .checkbox {
                        answers[field.subId] = BarconFieldAnswer(multiValues: [inferred])
                    } else {
                        answers[field.subId] = BarconFieldAnswer(textValue: inferred)
                    }
                    recordLabel("Cluster")
                }
            } else if field.isClusterField && isKendalaTemuan {
                // On Kendala/Temuan web form, pre-checking Cluster on Section 1 is harmless if user picks Section 2
                if let inferred = inferInspectionCluster(clusterText: cluster, tpsText: tps, options: field.selectableOptions),
                   !inferred.isEmpty {
                    if field.type == .checkbox {
                        answers[field.subId] = BarconFieldAnswer(multiValues: [inferred])
                    } else {
                        answers[field.subId] = BarconFieldAnswer(textValue: inferred)
                    }
                    recordLabel("Cluster")
                }
            } else if field.isLokasiField && !isKendalaTemuan {
                if let lokasi = inferUnambiguousLokasi(clusterText: cluster, tpsText: tps, options: field.selectableOptions),
                   !lokasi.isEmpty {
                    answers[field.subId] = BarconFieldAnswer(textValue: lokasi)
                    recordLabel("Lokasi")
                }
            }
        }

        let url = buildPrefilledViewFormUrl(schema: schema, answers: answers)
        return BarconPrefillResult(answers: answers, filledFieldLabels: filledLabels, url: url)
    }

    /// Exact port of Android BarconFormClient.Companion.buildPrefilledViewFormUrl
    static func buildPrefilledViewFormUrl(schema: BarconFormSchema, answers: [Int64: BarconFieldAnswer]) -> URL {
        let base = BarconFormConstants.viewFormUrlString(formId: schema.formId)
        var pairs: [(String, String)] = [("usp", "pp_url")]

        for field in schema.fields {
            guard let ans = answers[field.subId] else { continue }
            switch field.type {
            case .shortText, .paragraph:
                let v = ans.textValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty {
                    pairs.append((field.entryKey, v))
                }
            case .dropdown, .radio:
                var v = ans.textValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let other = ans.otherText.trimmingCharacters(in: .whitespacesAndNewlines)
                let isOtherSelection = (v == "__other_option__")
                    || (field.hasOtherOption && !v.isEmpty && !field.selectableOptions.contains(v))
                if isOtherSelection {
                    if v == "__other_option__" { v = other }
                    if !v.isEmpty {
                        pairs.append((field.entryKey, "__other_option__"))
                        pairs.append(("\(field.entryKey).other_option_response", v))
                    }
                } else if !v.isEmpty {
                    pairs.append((field.entryKey, field.resolveRawOptionValue(v)))
                }
            case .checkbox:
                let cleaned = ans.multiValues
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                for val in cleaned {
                    if val == "__other_option__" {
                        let other = ans.otherText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !other.isEmpty {
                            pairs.append((field.entryKey, "__other_option__"))
                            pairs.append(("\(field.entryKey).other_option_response", other))
                        }
                    } else {
                        pairs.append((field.entryKey, field.resolveRawOptionValue(val)))
                    }
                }
            case .date:
                let iso = formatDateIso(ans.textValue)
                if !iso.isEmpty {
                    pairs.append((field.entryKey, iso))
                }
            case .time:
                let parts = ans.textValue.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
                if parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]) {
                    pairs.append((field.entryKey, String(format: "%02d:%02d", h, m)))
                }
            case .fileUpload, .sectionHeader, .unsupported:
                break
            }
        }

        if pairs.count <= 1 {
            return URL(string: base)!
        }
        let query = pairs
            .map { "\(urlFormEncode($0.0))=\(urlFormEncode($0.1))" }
            .joined(separator: "&")
        return URL(string: "\(base)?\(query)") ?? URL(string: base)!
    }

    private static let queryAllowedChars = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func urlFormEncode(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: queryAllowedChars) ?? raw
    }
}

// MARK: - Android-Parity Google Form Masking, Verified Email Auto-Check & Submission Detector JS

enum BarconFormJsBuilder {
    static func buildMaskAndAutoCheckJs(isDark: Bool, textFallbacks: [String: String] = [:]) -> String {
        let bgHex = isDark ? "#0A1118" : "#F2F4F7"
        let surfaceHex = isDark ? "#121E2A" : "#FFFFFF"
        let elevatedHex = isDark ? "#1B2B3C" : "#EBF0F4"
        let textHex = isDark ? "#FFFFFF" : "#14181C"
        let mutedHex = isDark ? "#94A3B8" : "#4B5563"
        let borderHex = isDark ? "#1E2D3D" : "#D5DDE5"
        let accentHex = isDark ? "#F59E0B" : "#1F3D52"
        let onAccentHex = isDark ? "#0B131D" : "#FFFFFF"
        let errBg = isDark ? "#450A0A" : "#FEF2F2"
        let errText = isDark ? "#FECACA" : "#991B1B"
        let selBg = isDark ? "#1E3A5F" : "#E0F2FE"
        let scheme = isDark ? "dark" : "light"
        let dateScheme = isDark ? "input[type='date'], input[type='time'] { color-scheme: dark !important; }" : ""

        let css = """
        :root { color-scheme: \(scheme) !important; }
        html, body, .D9Bubble, .teQAzf {
            background-color: \(bgHex) !important;
            color: \(textHex) !important;
            margin: 0 !important;
            padding: 0 !important;
            font-size: 15px !important;
            line-height: 1.5 !important;
        }
        .Uc2NEf {
            padding: 10px 12px 32px 12px !important;
            max-width: 100% !important;
            width: 100% !important;
            box-sizing: border-box !important;
        }
        .RVEQke, .vTJ2ae, .I3zNcc, .T2dUTF,
        .freebirdFormviewerViewFooterDisclaimer,
        .freebirdFormviewerViewFooterImageContainer,
        [role="contentinfo"] {
            display: none !important;
        }
        .geS5n, .z12JJ, .m7w29c, .N0gd6, [role="listitem"] > div {
            background-color: \(surfaceHex) !important;
            border: 1.5px solid \(borderHex) !important;
            border-radius: 12px !important;
            color: \(textHex) !important;
            box-shadow: none !important;
        }
        .M7eMe, .OIC90c, .aDTYNe, .F9yp7e, .cBGGJ, .vHW8K, .c2gzEf, h1, h2, h3, label, span {
            color: \(textHex) !important;
        }
        .gubaDc, .md0UAd, .ndJi5d, .OabDMe {
            color: \(mutedHex) !important;
        }
        input, textarea, select, .whsOnd, .KHxj8b, .Hvn9fb, .jgvuAb, .MocG8c,
        [role="listbox"], .OA0qNb, .ncFHed {
            background-color: \(elevatedHex) !important;
            color: \(textHex) !important;
            border-color: \(borderHex) !important;
            border-radius: 8px !important;
            font-size: 15px !important;
        }
        .OA0qNb, .ncFHed, [role="listbox"] {
            border: 1.5px solid \(borderHex) !important;
            box-shadow: 0 8px 24px rgba(0,0,0,0.45) !important;
        }
        [role="option"], .MocG8c {
            min-height: 46px !important;
            color: \(textHex) !important;
            background-color: \(elevatedHex) !important;
        }
        [role="option"][aria-selected="true"], .KKjvXb {
            background-color: \(selBg) !important;
            color: \(textHex) !important;
            font-weight: 700 !important;
        }
        [role="radio"], [role="checkbox"], .docssharedWizToggleLabeledContainer {
            min-height: 44px !important;
            color: \(textHex) !important;
        }
        .Od2TWd, .uHMk6b, .AB7Lab {
            border-color: \(borderHex) !important;
        }
        [role="radio"][aria-checked="true"] .Od2TWd,
        [role="checkbox"][aria-checked="true"] .uHMk6b {
            border-color: \(accentHex) !important;
        }
        [role="alert"], .RHiElb {
            color: \(errText) !important;
            background-color: \(errBg) !important;
            border-radius: 8px !important;
            padding: 4px 8px !important;
            font-weight: 600 !important;
        }
        [role="alert"] * { color: \(errText) !important; }
        .uArJ5e.UQuaGc.Y5sE8d, [jsname="M2UYVd"], [jsname="OCpkoe"] {
            background-color: \(accentHex) !important;
            color: \(onAccentHex) !important;
            border-radius: 10px !important;
            min-height: 46px !important;
            padding: 0 20px !important;
        }
        .uArJ5e.UQuaGc.Y5sE8d *, [jsname="M2UYVd"] *, [jsname="OCpkoe"] * {
            color: \(onAccentHex) !important;
            font-weight: 700 !important;
        }
        .uArJ5e.UQuaGc.kCyAyd:not([jsname="M2UYVd"]):not([jsname="OCpkoe"]),
        [jsname="X5DuWc"], [jsname="l4eHX"] {
            background-color: \(surfaceHex) !important;
            color: \(textHex) !important;
            border: 1.5px solid \(borderHex) !important;
            border-radius: 10px !important;
            min-height: 46px !important;
        }
        .uArJ5e.UQuaGc.kCyAyd:not([jsname="M2UYVd"]):not([jsname="OCpkoe"]) *,
        [jsname="X5DuWc"] *, [jsname="l4eHX"] * {
            color: \(textHex) !important;
            font-weight: 600 !important;
        }
        \(dateScheme)
        """

        let escapedCss = css
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: " ")

        let fallbacksJson: String = {
            guard !textFallbacks.isEmpty,
                  let data = try? JSONSerialization.data(withJSONObject: textFallbacks, options: []),
                  let str = String(data: data, encoding: .utf8) else {
                return "{}"
            }
            return str
        }()

        return """
        (function() {
            try {
                var styleId = 'siap-neo-mask-style';
                var existing = document.getElementById(styleId);
                if (!existing) {
                    existing = document.createElement('style');
                    existing.id = styleId;
                    (document.head || document.documentElement).appendChild(existing);
                }
                if (existing.textContent !== '\(escapedCss)') {
                    existing.textContent = '\(escapedCss)';
                }

                // Auto-check Google Forms verified Gmail email recording checkbox (matches Android default includeVerifiedEmail = true)
                function autoCheckEmailRecord() {
                    if (window.__siapEmailAutoChecked) return;
                    var boxes = document.querySelectorAll('[role="checkbox"]');
                    for (var i = 0; i < boxes.length; i++) {
                        var cb = boxes[i];
                        var label = (cb.getAttribute('aria-label') || '').toLowerCase();
                        var card = cb.closest('[data-user-email-address], .geS5n, .Qr7Oae, .R6mF8b, .m7w29c') || cb.parentElement;
                        var txt = card ? (card.innerText || '').toLowerCase() : '';
                        var looksLikeEmailRecord =
                            txt.indexOf('sebagai email') !== -1 ||
                            txt.indexOf('as the email') !== -1 ||
                            (txt.indexOf('rekam ') !== -1 && txt.indexOf('@') !== -1) ||
                            (txt.indexOf('record ') !== -1 && txt.indexOf('@') !== -1) ||
                            (label.indexOf('email') !== -1 && txt.indexOf('@') !== -1);
                        if (looksLikeEmailRecord) {
                            window.__siapEmailAutoChecked = true;
                            if (cb.getAttribute('aria-checked') !== 'true') {
                                cb.click();
                            }
                            break;
                        }
                    }
                }
                autoCheckEmailRecord();
                setTimeout(autoCheckEmailRecord, 450);

                // Layer-2 DOM fallback: if Google Forms hydration/draft left a prefilled text/date input empty, populate it safely
                var fallbacks = \(fallbacksJson);
                function applyEmptyTextFallbacks() {
                    var keys = Object.keys(fallbacks);
                    if (!keys.length) return;
                    var blocks = document.querySelectorAll('[data-params]');
                    var inputSetter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value');
                    var areaSetter = Object.getOwnPropertyDescriptor(window.HTMLTextAreaElement.prototype, 'value');
                    for (var i = 0; i < blocks.length; i++) {
                        var block = blocks[i];
                        var dp = block.getAttribute('data-params') || '';
                        for (var k = 0; k < keys.length; k++) {
                            var subId = keys[k];
                            if (dp.indexOf('[[' + subId + ',') === -1 && dp.indexOf(',' + subId + ',') === -1) continue;
                            var want = fallbacks[subId];
                            if (!want) continue;
                            var inp = block.querySelector('input[type="text"], input[type="date"], textarea');
                            if (inp && (!inp.value || !inp.value.trim())) {
                                var setter = (inp.tagName === 'TEXTAREA' ? areaSetter : inputSetter);
                                if (setter && setter.set) setter.set.call(inp, want);
                                else inp.value = want;
                                inp.dispatchEvent(new Event('input', { bubbles: true }));
                                inp.dispatchEvent(new Event('change', { bubbles: true }));
                            }
                        }
                    }
                }
                setTimeout(applyEmptyTextFallbacks, 350);

                // Detect submission confirmation or closed form (exact Android MaskedGoogleFormScreenKt logic)
                var bodyText = (document.body && document.body.innerText) ? document.body.innerText : '';
                var hasForm = !!document.querySelector('form#mG61Hd');
                var isConfirmed = !hasForm && (
                    document.querySelector('.vHW8K') !== null ||
                    /jawaban anda telah direkam|tanggapan anda telah direkam|your response has been recorded/i.test(bodyText)
                );
                var isClosed = !hasForm && (
                    window.location.href.toLowerCase().indexOf('/closedform') !== -1 ||
                    /\(BarconFormConstants.closedIndicatorPattern)/i.test(bodyText)
                );

                var bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.SiapFormBridge;
                if (bridge) {
                    if (isConfirmed) {
                        bridge.postMessage({ type: 'submitted' });
                    } else if (isClosed) {
                        bridge.postMessage({ type: 'closed' });
                    }
                }
            } catch (e) {}
        })();
        """
    }

    static let extractSchemaAndEmailJs = """
    (function() {
        try {
            var fb = (typeof FB_PUBLIC_LOAD_DATA_ !== 'undefined' && FB_PUBLIC_LOAD_DATA_)
                ? JSON.stringify(FB_PUBLIC_LOAD_DATA_) : '';
            var emailEl = document.querySelector('[data-user-email-address]');
            var email = emailEl ? (emailEl.getAttribute('data-user-email-address') || '') : '';
            var hasForm = !!document.querySelector('form#mG61Hd');
            return JSON.stringify({ fb: fb, email: email, hasForm: hasForm });
        } catch (e) {
            return JSON.stringify({ fb: '', email: '', hasForm: false });
        }
    })();
    """
}

// MARK: - Weak WKScriptMessageHandler Proxy (Prevents Retain Cycles)

private final class WeakBarconScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Auto-Filling Google Form WKWebView for Barcon & Kendala/Temuan

enum BarconWebStatus: Equatable {
    case loading
    case needsGoogleLogin
    case applyingPrefill
    case prefilled(fields: [String], userEmail: String)
    case readyNoPrefill
    case submitted
    case closed(String)
    case error(String)
}

struct BarconGoogleFormWebView: UIViewRepresentable {
    let formId: String
    let pib: PibDocument
    let session: UserSession?
    let isKendalaTemuan: Bool
    let isDark: Bool
    let reloadTrigger: Int

    @Binding var status: BarconWebStatus
    @Binding var activeUrl: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let ucc = WKUserContentController()
        ucc.add(WeakBarconScriptHandler(context.coordinator), name: "SiapFormBridge")
        config.userContentController = ucc

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = BarconFormConstants.safariMobileUserAgent
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        wv.isOpaque = false
        wv.backgroundColor = isDark
            ? UIColor(red: 0.04, green: 0.07, blue: 0.09, alpha: 1.0)
            : UIColor(red: 0.95, green: 0.96, blue: 0.97, alpha: 1.0)
        wv.scrollView.backgroundColor = wv.backgroundColor

        context.coordinator.webView = wv
        context.coordinator.startInitialLoad()
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        let coord = context.coordinator
        let darkChanged = coord.parent.isDark != isDark
        let reloadChanged = coord.lastReloadTrigger != reloadTrigger
        coord.parent = self

        if darkChanged {
            uiView.backgroundColor = isDark
                ? UIColor(red: 0.04, green: 0.07, blue: 0.09, alpha: 1.0)
                : UIColor(red: 0.95, green: 0.96, blue: 0.97, alpha: 1.0)
            uiView.scrollView.backgroundColor = uiView.backgroundColor
            if let cur = uiView.url?.absoluteString.lowercased(), cur.contains("docs.google.com/forms") {
                uiView.evaluateJavaScript(BarconFormJsBuilder.buildMaskAndAutoCheckJs(isDark: isDark), completionHandler: nil)
            }
        }

        if reloadChanged {
            coord.lastReloadTrigger = reloadTrigger
            coord.forceReloadWithAutofill()
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "SiapFormBridge")
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
        uiView.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: BarconGoogleFormWebView
        weak var webView: WKWebView?
        var lastReloadTrigger: Int
        private var lastAppliedPrefillUrlString: String?
        private var prefillRedirectCount = 0
        private var submissionReported = false

        init(parent: BarconGoogleFormWebView) {
            self.parent = parent
            self.lastReloadTrigger = parent.reloadTrigger
        }

        func startInitialLoad() {
            prefillRedirectCount = 0
            lastAppliedPrefillUrlString = nil
            submissionReported = false

            if let cached = BarconSchemaCache.load(formId: parent.formId) {
                let res = BarconPrefillEngine.prefill(
                    schema: cached,
                    pib: parent.pib,
                    session: parent.session,
                    isKendalaTemuan: parent.isKendalaTemuan
                )
                lastAppliedPrefillUrlString = res.url.absoluteString
                DispatchQueue.main.async {
                    self.parent.activeUrl = res.url
                    self.parent.status = .applyingPrefill
                }
                webView?.load(URLRequest(url: res.url))
                return
            }

            // If Kendala/Temuan (public) or uncached, try fast public schema fetch before falling back to live WebView load
            let formId = parent.formId
            if parent.isKendalaTemuan {
                DispatchQueue.main.async { self.parent.status = .loading }
                Task { [weak self] in
                    guard let self else { return }
                    if let schema = await BarconSchemaCache.fetchPublicSchemaIfAccessible(formId: formId) {
                        let res = BarconPrefillEngine.prefill(
                            schema: schema,
                            pib: self.parent.pib,
                            session: self.parent.session,
                            isKendalaTemuan: self.parent.isKendalaTemuan
                        )
                        await MainActor.run {
                            self.lastAppliedPrefillUrlString = res.url.absoluteString
                            self.parent.activeUrl = res.url
                            self.parent.status = .applyingPrefill
                            self.webView?.load(URLRequest(url: res.url))
                        }
                    } else {
                        await MainActor.run {
                            let bare = BarconFormConstants.viewFormUrl(formId: formId)
                            self.parent.activeUrl = bare
                            self.webView?.load(URLRequest(url: bare))
                        }
                    }
                }
            } else {
                let bare = BarconFormConstants.viewFormUrl(formId: formId)
                DispatchQueue.main.async {
                    self.parent.activeUrl = bare
                    self.parent.status = .loading
                }
                webView?.load(URLRequest(url: bare))
            }
        }

        func forceReloadWithAutofill() {
            prefillRedirectCount = 0
            lastAppliedPrefillUrlString = nil
            submissionReported = false
            startInitialLoad()
        }

        // MARK: WKNavigationDelegate

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if BarconFormConstants.isTrustedGoogleHost(url) {
                decisionHandler(.allow)
            } else if navigationAction.navigationType == .linkActivated {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            guard let urlStr = webView.url?.absoluteString.lowercased() else { return }
            if urlStr.contains("accounts.google.com") {
                DispatchQueue.main.async {
                    self.parent.status = .needsGoogleLogin
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let currentUrl = webView.url else { return }
            let urlLower = currentUrl.absoluteString.lowercased()

            if urlLower.contains("accounts.google.com") {
                DispatchQueue.main.async {
                    self.parent.status = .needsGoogleLogin
                }
                return
            }

            guard urlLower.contains("docs.google.com/forms") else { return }

            if urlLower.contains("/closedform") {
                webView.evaluateJavaScript(BarconFormJsBuilder.buildMaskAndAutoCheckJs(isDark: parent.isDark), completionHandler: nil)
                DispatchQueue.main.async {
                    self.parent.status = .closed(BarconFormConstants.closedMessage)
                }
                return
            }

            // Read live FB_PUBLIC_LOAD_DATA_ from the authenticated DOM so prefill is ALWAYS up to date
            webView.evaluateJavaScript(BarconFormJsBuilder.extractSchemaAndEmailJs) { [weak self] result, _ in
                guard let self else { return }
                let raw = (result as? String) ?? ""
                var fbJson = ""
                var userEmail = ""
                var hasForm = false

                if let data = raw.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    fbJson = (obj["fb"] as? String) ?? ""
                    userEmail = (obj["email"] as? String) ?? ""
                    hasForm = (obj["hasForm"] as? Bool) ?? false
                }

                // If form#mG61Hd is not present (e.g. submission confirmation, closed form, or Google sign-in interstitial),
                // clear any loading overlay and run confirmation/closed detection script.
                if !hasForm {
                    DispatchQueue.main.async {
                        if self.parent.status == .loading || self.parent.status == .applyingPrefill {
                            self.parent.status = .readyNoPrefill
                        }
                    }
                    webView.evaluateJavaScript(BarconFormJsBuilder.buildMaskAndAutoCheckJs(isDark: self.parent.isDark), completionHandler: nil)
                    return
                }

                // Parse live schema, refresh cache, compute Android-parity prefill URL
                if !fbJson.isEmpty,
                   let liveSchema = BarconFormSchema.parseFromPublicJson(fbJson, formId: self.parent.formId) {
                    BarconSchemaCache.save(liveSchema)
                    let prefill = BarconPrefillEngine.prefill(
                        schema: liveSchema,
                        pib: self.parent.pib,
                        session: self.parent.session,
                        isKendalaTemuan: self.parent.isKendalaTemuan
                    )
                    let targetStr = prefill.url.absoluteString
                    let isViewFormPage = urlLower.contains("/viewform")
                    let currentHasPrefill = urlLower.contains("usp=pp_url") && urlLower.contains("entry.")
                    let alreadyAppliedExact = (self.lastAppliedPrefillUrlString == targetStr) && currentHasPrefill

                    DispatchQueue.main.async {
                        self.parent.activeUrl = prefill.url
                    }

                    // Redirect once to Google Forms official prefilled URL ONLY on /viewform (never interrupt multi-page /formResponse!)
                    if isViewFormPage && !prefill.filledFieldLabels.isEmpty && !alreadyAppliedExact && self.prefillRedirectCount < 2 {
                        self.prefillRedirectCount += 1
                        self.lastAppliedPrefillUrlString = targetStr
                        DispatchQueue.main.async {
                            self.parent.status = .applyingPrefill
                        }
                        webView.load(URLRequest(url: prefill.url))
                        return
                    }

                    // Build Layer-2 text/date fallbacks (helps both /viewform draft recovery & multi-page /formResponse sections)
                    var textFallbacks: [String: String] = [:]
                    for field in liveSchema.fields {
                        if field.type == .shortText || field.type == .paragraph || field.type == .date,
                           let ans = prefill.answers[field.subId] {
                            let v = ans.textValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !v.isEmpty {
                                textFallbacks["\(field.subId)"] = v
                            }
                        }
                    }

                    // Page IS now loaded with prefilled fields: apply Android masking + auto-check verified Gmail checkbox
                    webView.evaluateJavaScript(
                        BarconFormJsBuilder.buildMaskAndAutoCheckJs(isDark: self.parent.isDark, textFallbacks: textFallbacks),
                        completionHandler: nil
                    )
                    DispatchQueue.main.async {
                        if prefill.filledFieldLabels.isEmpty {
                            self.parent.status = .readyNoPrefill
                        } else {
                            self.parent.status = .prefilled(fields: prefill.filledFieldLabels, userEmail: userEmail)
                        }
                    }
                } else {
                    webView.evaluateJavaScript(BarconFormJsBuilder.buildMaskAndAutoCheckJs(isDark: self.parent.isDark), completionHandler: nil)
                    DispatchQueue.main.async {
                        self.parent.status = .readyNoPrefill
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.parent.status = .error("Gagal memuat formulir Google: \(error.localizedDescription)")
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.parent.status = .error("Gagal memuat formulir Google: \(error.localizedDescription)")
            }
        }

        // MARK: WKUIDelegate (Support Google Drive Picker / OAuth target="_blank" & JS alerts)

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                if BarconFormConstants.isTrustedGoogleHost(url) {
                    webView.load(navigationAction.request)
                } else {
                    UIApplication.shared.open(url)
                }
            }
            return nil
        }

        // MARK: WKScriptMessageHandler (SiapFormBridge)

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "SiapFormBridge",
                  let dict = message.body as? [String: Any],
                  let kind = dict["type"] as? String else { return }

            if kind == "submitted" && !submissionReported {
                submissionReported = true
                DispatchQueue.main.async {
                    self.parent.status = .submitted
                }
            } else if kind == "closed" {
                DispatchQueue.main.async {
                    self.parent.status = .closed(BarconFormConstants.closedMessage)
                }
            }
        }
    }
}
