import Foundation

// MARK: - Android-Parity BAP Status Helpers (Exact port of SiapModelsKt.java)

enum SiapBapStatusHelper {
    static func isLockedInspectionStatus(_ status: String) -> Bool {
        let upper = status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !upper.isEmpty else { return false }
        return upper.contains("SELESAI") || upper.contains("BAP")
    }

    static func isBapBuildableStatus(_ status: String) -> Bool {
        let upper = status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return upper.contains("SELESAI") || upper.contains("BELUM BAP")
    }

    static func bapBuilderLockedMessage(status: String) -> String {
        let trimmed = status.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = trimmed.isEmpty ? "-" : trimmed
        return "BAP belum dapat dibuat untuk status \"\(display)\". BAP hanya bisa dibuat setelah Selesai Periksa / Belum BAP. Tekan Perbarui untuk memuat status terbaru."
    }

    static func matchesAssignedItem(pib: PibDocument, assigned: AssignedIpItem) -> Bool {
        let pt = pib.kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        let at = assigned.kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pt.isEmpty && pt != "-" && pt.caseInsensitiveCompare(at) == .orderedSame {
            return true
        }
        let pn = normalizeNumericKey(pib.noPib)
        let an = normalizeNumericKey(assigned.noPib)
        return !pn.isEmpty && pn == an
    }

    static func normalizeNumericKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = String(trimmed.drop(while: { $0 == "0" }))
        return stripped.isEmpty && !trimmed.isEmpty ? "0" : stripped
    }
}

// MARK: - BAP Form Data Models (Exact port of BapFieldType, BapFormOption, BapFormField, BapWebForm, BapSubmitOutcome)

enum BapFieldType: String, Equatable, Hashable {
    case hidden
    case text
    case textarea
    case select
    case multiselect
}

struct BapFormOption: Identifiable, Equatable, Hashable {
    var id: String { value }
    let value: String
    let label: String
}

struct BapFormField: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let label: String
    let type: BapFieldType
    let value: String
    let options: [BapFormOption]
    let placeholder: String
    let group: String?

    init(
        name: String,
        label: String,
        type: BapFieldType,
        value: String = "",
        options: [BapFormOption] = [],
        placeholder: String = "",
        group: String? = nil
    ) {
        self.name = name
        self.label = label
        self.type = type
        self.value = value
        self.options = options
        self.placeholder = placeholder
        self.group = group
    }
}

struct BapDisplayInfoItem: Identifiable, Equatable {
    let id = UUID()
    let label: String
    let value: String
}

struct BapWebForm: Equatable {
    static let multiSep: String = "\u{0001}"

    let hash: String
    let fields: [BapFormField]
    let displayInfo: [BapDisplayInfoItem]
    let ttdPjUrl: String
    let ttdPpfUrl: String
    var ttdPjBytes: Data?
    var ttdPpfBytes: Data?
    var noplOptions: [BapFormOption]
    let noplUrl: String
    let submitPath: String
    let title: String

    static func splitMulti(_ raw: String) -> [String] {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return raw.components(separatedBy: multiSep).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func joinMulti(_ items: [String]) -> String {
        items.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: multiSep)
    }

    func field(_ name: String) -> BapFormField? {
        fields.first(where: { $0.name == name })
    }

    func initialValues() -> [String: String] {
        var out: [String: String] = [:]
        for f in fields {
            out[f.name] = f.value
        }
        return out
    }

    /// Exact port of BapWebForm.serialize(values)
    /// Emits repeated (name, item) pairs for MULTISELECT fields and (name, value) for all other fields.
    func serialize(values: [String: String]) -> [(String, String)] {
        var out: [(String, String)] = []
        for f in fields {
            let v = values[f.name] ?? f.value
            if f.type == .multiselect {
                for item in Self.splitMulti(v) {
                    out.append((f.name, item))
                }
            } else {
                out.append((f.name, v))
            }
        }
        return out
    }
}

enum BapSubmitOutcome: Equatable {
    case success
    case rejected(String)
}

// MARK: - BAP Form HTML Parser (Exact 1:1 port of Android BapFormParser.java)

enum BapFormParser {
    static let defaultSubmitPath = "siapfb_pemeriksa/simpan_bapp_new_ekspor"

    private static let groupOf: [String: String] = [
        "jumlah_barcon": "barcon",
        "jenis_barcon": "barcon",
        "diminta_kembali": "barcon",
        "nopl[]": "barcon",
        "bidang_pendamping": "pendampingan",
        "nama_pendamping": "pendampingan"
    ]

    private static let labelOverride: [String: String] = [
        "jumlah_barcon": "Jumlah Barang Contoh",
        "jenis_barcon": "Jenis Barang Contoh",
        "diminta_kembali": "Diminta Kembali oleh Importir/Kuasa",
        "nopl[]": "Nomor Item Barang",
        "bidang_pendamping": "Bidang Pendamping",
        "nama_pendamping": "Nama Pendamping"
    ]

    private static let ignoredInputTypes: Set<String> = [
        "button", "submit", "reset", "file", "checkbox", "radio"
    ]

    private static let commentRegex = try! NSRegularExpression(
        pattern: "<!--.*?-->",
        options: [.dotMatchesLineSeparators]
    )

    private static let formRegex = try! NSRegularExpression(
        pattern: #"<form\b[^>]*id\s*=\s*["']MyForm["'][^>]*>(.*?)</form>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let tokenRegex = try! NSRegularExpression(
        pattern: #"<label\b[^>]*>(.*?)</label>|<input\b[^>]*>|<textarea\b([^>]*)>(.*?)</textarea>|<select\b([^>]*)>(.*?)</select>|<img\b[^>]*>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let optionRegex = try! NSRegularExpression(
        pattern: #"<option\b([^>]*)>(.*?)</option>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let submitPathRegex = try! NSRegularExpression(
        pattern: #"url\s*:\s*["']([^"']*simpan_[^"']*)["']"#,
        options: [.caseInsensitive]
    )

    private static let noplUrlRegex = try! NSRegularExpression(
        pattern: #"["']([^"']*select2nopl/[^"']+)["']"#,
        options: [.caseInsensitive]
    )

    private static let h1Regex = try! NSRegularExpression(
        pattern: #"<h1\b[^>]*>(.*?)</h1>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let htmlTagRegex = try! NSRegularExpression(pattern: "<[^>]*>", options: [])
    private static let multiSpaceRegex = try! NSRegularExpression(pattern: "\\s+", options: [])
    private static let jsonObjRegex = try! NSRegularExpression(pattern: "\\{[^{}]*\\}", options: [])
    private static let jsonIdRegex = try! NSRegularExpression(pattern: #""id"\s*:\s*("([^"]*)"|(-?\d+))"#, options: [])
    private static let jsonTextRegex = try! NSRegularExpression(pattern: #""text"\s*:\s*("([^"]*)"|(-?\d+))"#, options: [])

    static func decode(_ s: String) -> String {
        s.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#039;", with: "'")
    }

    private static func text(_ input: String) -> String {
        let ns = input as NSString
        let noTags = htmlTagRegex.stringByReplacingMatches(in: input, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
        let decoded = decode(noTags)
        let nsDec = decoded as NSString
        let collapsed = multiSpaceRegex.stringByReplacingMatches(in: decoded, range: NSRange(location: 0, length: nsDec.length), withTemplate: " ")
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func substring(_ text: String, match: NSTextCheckingResult, group: Int) -> String? {
        guard group < match.numberOfRanges else { return nil }
        let range = match.range(at: group)
        guard range.location != NSNotFound else { return nil }
        return (text as NSString).substring(with: range)
    }

    static func attr(_ tag: String, name: String) -> String? {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: name) + "\\s*=\\s*(\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = tag as NSString
        guard let m = regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        if let v2 = substring(tag, match: m, group: 2), !v2.isEmpty {
            return decode(v2)
        }
        if let v3 = substring(tag, match: m, group: 3), !v3.isEmpty {
            return decode(v3)
        }
        if let v4 = substring(tag, match: m, group: 4), !v4.isEmpty {
            return decode(v4)
        }
        // Explicitly allow empty quoted attribute like value=""
        if m.range(at: 2).location != NSNotFound || m.range(at: 3).location != NSNotFound {
            return ""
        }
        return nil
    }

    private static func hasFlag(_ tag: String, flag: String) -> Bool {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: flag) + "\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return false
        }
        let ns = tag as NSString
        return regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) != nil
    }

    static func parse(html: String, hash: String) -> BapWebForm? {
        let nsRaw = html as NSString
        let cleanHtml = commentRegex.stringByReplacingMatches(
            in: html,
            range: NSRange(location: 0, length: nsRaw.length),
            withTemplate: ""
        )
        let nsClean = cleanHtml as NSString
        guard let formMatch = formRegex.firstMatch(in: cleanHtml, range: NSRange(location: 0, length: nsClean.length)),
              let formBody = substring(cleanHtml, match: formMatch, group: 1) else {
            return nil
        }

        var fields: [BapFormField] = []
        var displayInfo: [BapDisplayInfoItem] = []
        var lastLabel = ""
        var ttdPjUrl = ""
        var ttdPpfUrl = ""

        let nsBody = formBody as NSString
        let tokenMatches = tokenRegex.matches(in: formBody, range: NSRange(location: 0, length: nsBody.length))

        for m in tokenMatches {
            let token = nsBody.substring(with: m.range)
            let lowerToken = token.lowercased()

            if lowerToken.hasPrefix("<label") {
                if let labelInner = substring(formBody, match: m, group: 1) {
                    lastLabel = text(labelInner)
                }
            } else if lowerToken.hasPrefix("<input") {
                let inputType = (attr(token, name: "type") ?? "text").lowercased()
                let name = attr(token, name: "name") ?? ""
                let val = attr(token, name: "value") ?? ""
                let placeholder = attr(token, name: "placeholder") ?? ""

                if ignoredInputTypes.contains(inputType) {
                    continue
                }
                if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !lastLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        displayInfo.append(BapDisplayInfoItem(label: lastLabel, value: val))
                    }
                    continue
                }

                if inputType == "hidden" {
                    fields.append(BapFormField(name: name, label: name, type: .hidden, value: val))
                } else {
                    let resolvedLabel: String
                    if let ov = labelOverride[name] {
                        resolvedLabel = ov
                    } else if !lastLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        resolvedLabel = lastLabel
                    } else if !placeholder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        resolvedLabel = placeholder
                    } else {
                        resolvedLabel = name
                    }
                    fields.append(BapFormField(
                        name: name,
                        label: resolvedLabel,
                        type: .text,
                        value: val,
                        placeholder: placeholder,
                        group: groupOf[name]
                    ))
                }
            } else if lowerToken.hasPrefix("<textarea") {
                let attrs = substring(formBody, match: m, group: 2) ?? ""
                let inner = substring(formBody, match: m, group: 3) ?? ""
                let name = attr(attrs, name: "name") ?? ""
                guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

                let resolvedLabel = labelOverride[name]
                    ?? (lastLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? name : lastLabel)
                let val = decode(inner).trimmingCharacters(in: .whitespacesAndNewlines)
                let placeholder = attr(attrs, name: "placeholder") ?? ""
                fields.append(BapFormField(
                    name: name,
                    label: resolvedLabel,
                    type: .textarea,
                    value: val,
                    placeholder: placeholder,
                    group: groupOf[name]
                ))
            } else if lowerToken.hasPrefix("<select") {
                let attrs = substring(formBody, match: m, group: 4) ?? ""
                let inner = substring(formBody, match: m, group: 5) ?? ""
                let name = attr(attrs, name: "name") ?? ""
                guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

                let nsInner = inner as NSString
                let optMatches = optionRegex.matches(in: inner, range: NSRange(location: 0, length: nsInner.length))
                var options: [BapFormOption] = []
                var selectedValues: [String] = []

                for om in optMatches {
                    let oAttrs = substring(inner, match: om, group: 1) ?? ""
                    let oInner = substring(inner, match: om, group: 2) ?? ""
                    let optLabel = text(oInner)
                    let optVal = attr(oAttrs, name: "value") ?? optLabel
                    options.append(BapFormOption(value: optVal, label: optLabel))
                    if hasFlag(oAttrs, flag: "selected") {
                        selectedValues.append(optVal)
                    }
                }

                let isMulti = hasFlag(attrs, flag: "multiple")
                let resolvedLabel = labelOverride[name]
                    ?? (lastLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? name : lastLabel)
                let initialVal: String
                if isMulti {
                    initialVal = BapWebForm.joinMulti(selectedValues)
                } else {
                    initialVal = selectedValues.first ?? options.first?.value ?? ""
                }

                fields.append(BapFormField(
                    name: name,
                    label: resolvedLabel,
                    type: isMulti ? .multiselect : .select,
                    value: initialVal,
                    options: options,
                    group: groupOf[name]
                ))
            } else if lowerToken.hasPrefix("<img") {
                let alt = (attr(token, name: "alt") ?? "").lowercased()
                if alt == "ttd_pj" {
                    ttdPjUrl = attr(token, name: "src") ?? ""
                } else if alt == "ttd_ppf" {
                    ttdPpfUrl = attr(token, name: "src") ?? ""
                }
            }
        }

        // Form must contain at least one non-hidden field
        guard fields.contains(where: { $0.type != .hidden }) else {
            return nil
        }

        let afterFormLoc = min(formMatch.range.location + formMatch.range.length, nsClean.length)
        let afterForm = nsClean.substring(from: afterFormLoc)
        let nsAfter = afterForm as NSString
        var submitPath = defaultSubmitPath
        if let sm = submitPathRegex.firstMatch(in: afterForm, range: NSRange(location: 0, length: nsAfter.length)),
           let rawPath = substring(afterForm, match: sm, group: 1) {
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                submitPath = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
            }
        }

        var noplUrl = ""
        if let nm = noplUrlRegex.firstMatch(in: cleanHtml, range: NSRange(location: 0, length: nsClean.length)),
           let rawNopl = substring(cleanHtml, match: nm, group: 1) {
            noplUrl = rawNopl.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var title = "Input BAP"
        if let hm = h1Regex.firstMatch(in: formBody, range: NSRange(location: 0, length: nsBody.length)),
           let rawH1 = substring(formBody, match: hm, group: 1) {
            let t = text(rawH1)
            if !t.isEmpty {
                title = t
            }
        }

        return BapWebForm(
            hash: hash,
            fields: fields,
            displayInfo: displayInfo,
            ttdPjUrl: ttdPjUrl,
            ttdPpfUrl: ttdPpfUrl,
            ttdPjBytes: nil,
            ttdPpfBytes: nil,
            noplOptions: [],
            noplUrl: noplUrl,
            submitPath: submitPath,
            title: title
        )
    }

    static func parseNoplOptions(_ body: String) -> [BapFormOption] {
        var result: [BapFormOption] = []
        var seen = Set<String>()

        // Fast path: standard JSON array or Select2 {"results": [...]}
        if let data = body.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            let items: [[String: Any]]
            if let arr = obj as? [[String: Any]] {
                items = arr
            } else if let dict = obj as? [String: Any], let res = dict["results"] as? [[String: Any]] {
                items = res
            } else {
                items = []
            }
            for dict in items {
                guard let idRaw = dict["id"] else { continue }
                let idStr = String(describing: idRaw).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !idStr.isEmpty, seen.insert(idStr).inserted else { continue }
                let txtRaw = dict["text"].map { String(describing: $0) } ?? idStr
                result.append(BapFormOption(value: idStr, label: decode(txtRaw)))
            }
            if !result.isEmpty {
                return result
            }
        }

        // Exact Android regex fallback for non-strict JSON / HTML-prefixed responses
        let ns = body as NSString
        let matches = jsonObjRegex.matches(in: body, range: NSRange(location: 0, length: ns.length))
        for m in matches {
            let chunk = ns.substring(with: m.range)
            let nsChunk = chunk as NSString
            guard let idM = jsonIdRegex.firstMatch(in: chunk, range: NSRange(location: 0, length: nsChunk.length)) else {
                continue
            }
            let idVal = (substring(chunk, match: idM, group: 2).flatMap { $0.isEmpty ? nil : $0 })
                ?? substring(chunk, match: idM, group: 3)
                ?? ""
            guard !idVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  seen.insert(idVal).inserted else {
                continue
            }
            var textVal = idVal
            if let txM = jsonTextRegex.firstMatch(in: chunk, range: NSRange(location: 0, length: nsChunk.length)) {
                textVal = (substring(chunk, match: txM, group: 2).flatMap { $0.isEmpty ? nil : $0 })
                    ?? substring(chunk, match: txM, group: 3)
                    ?? idVal
            }
            result.append(BapFormOption(value: idVal, label: decode(textVal)))
        }
        return result
    }

    private static func normSeri(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = String(trimmed.drop(while: { $0 == "0" }))
        return stripped.isEmpty ? "0" : stripped
    }

    /// Exact port of BapFormParser.itemOptionsFromPhotos(seriNumbers, server)
    static func itemOptionsFromPhotos(seriNumbers: [String], server: [BapFormOption]) -> [BapFormOption] {
        var unique: [String] = []
        var seen = Set<String>()
        for raw in seriNumbers {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, s != "-", s.caseInsensitiveCompare("null") != .orderedSame else { continue }
            if seen.insert(normSeri(s)).inserted {
                unique.append(s)
            }
        }

        let sorted = unique.sorted { a, b in
            let na = Int64(a.trimmingCharacters(in: .whitespacesAndNewlines)) ?? Int64.max
            let nb = Int64(b.trimmingCharacters(in: .whitespacesAndNewlines)) ?? Int64.max
            if na != nb { return na < nb }
            return a < b
        }

        return sorted.map { seri in
            let nSeri = normSeri(seri)
            var matched = server.first(where: { normSeri($0.value) == nSeri })
            if matched == nil {
                let pattern = "^\\s*0*" + NSRegularExpression.escapedPattern(for: nSeri) + "(?!\\d)"
                if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                    matched = server.first(where: { opt in
                        let ns = opt.label as NSString
                        return regex.firstMatch(in: opt.label, range: NSRange(location: 0, length: ns.length)) != nil
                    })
                }
            }
            if let m = matched {
                let lbl = m.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Item \(seri)" : m.label
                return BapFormOption(value: m.value, label: lbl)
            }
            return BapFormOption(value: seri, label: "Item \(seri)")
        }
    }

    /// Exact port of BapFormParser.interpretSubmitResponse(body)
    static func interpretSubmitResponse(_ body: String) -> BapSubmitOutcome {
        if body.contains("SUCCESS") {
            return .success
        }
        if body.contains("GAGALPL") {
            return .rejected("Pilih Nomor Item Barang")
        }
        if body.contains("GAGALFOTOBARCON") {
            return .rejected("Unggah Foto Barcon terlebih dahulu di menu pemeriksaan barang")
        }
        let cleaned = String(text(body).prefix(300))
        return .rejected(cleaned.isEmpty ? "Server tidak memberi tanggapan" : cleaned)
    }
}

// MARK: - BAP Draft Store (Exact port of Android BapDraftStore.java — 14-day TTL)

final class BapDraftStore {
    static let shared = BapDraftStore()
    static let ttlMillis: Int64 = 1_209_600_000 // 14 days
    private let storageKey = "siapneo_ios_bap_drafts_v1"
    private let queue = DispatchQueue(label: "com.kemenkeu.bcpriok.siapneo.bapdrafts", qos: .utility)

    struct Draft: Codable, Equatable {
        let savedAtMillis: Int64
        let values: [String: String]
    }

    private init() {}

    static func editedValues(
        values: [String: String],
        initial: [String: String],
        restorable: Set<String>
    ) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in values {
            guard restorable.contains(k) else { continue }
            let initVal = initial[k] ?? ""
            if v != initVal {
                out[k] = v
            }
        }
        return out
    }

    private func loadAllLocked() -> [String: Draft] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: Draft].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveAllLocked(_ map: [String: Draft]) {
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    func load(kodeTiket: String) -> Draft? {
        let key = kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        return queue.sync {
            var all = loadAllLocked()
            guard let draft = all[key] else { return nil }
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            if nowMs - draft.savedAtMillis > Self.ttlMillis || draft.values.isEmpty {
                all.removeValue(forKey: key)
                saveAllLocked(all)
                return nil
            }
            return draft
        }
    }

    func save(kodeTiket: String, edited: [String: String]) {
        let key = kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            var all = self.loadAllLocked()
            if edited.isEmpty {
                if all.removeValue(forKey: key) != nil {
                    self.saveAllLocked(all)
                }
                return
            }
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            // Also prune expired entries on save
            all = all.filter { nowMs - $0.value.savedAtMillis <= Self.ttlMillis }
            all[key] = Draft(savedAtMillis: nowMs, values: edited)
            self.saveAllLocked(all)
        }
    }

    func delete(kodeTiket: String) {
        let key = kodeTiket.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            var all = self.loadAllLocked()
            if all.removeValue(forKey: key) != nil {
                self.saveAllLocked(all)
            }
        }
    }
}

// MARK: - BAP Form Sections & Conditionals (Exact port of Android BapFormSections.java)

enum BapFormSectionKind: String, CaseIterable, Identifiable, Equatable, Hashable {
    case kondisi
    case pihak
    case barcon
    case pendampingan
    case lainnya

    var id: String { rawValue }

    var title: String {
        switch self {
        case .kondisi: return "Kondisi Pemeriksaan"
        case .pihak: return "Pihak yang Hadir & Tanda Tangan"
        case .barcon: return "Barang Contoh (Barcon)"
        case .pendampingan: return "Pendampingan"
        case .lainnya: return "Lainnya"
        }
    }

    var subtitle: String {
        switch self {
        case .kondisi: return "Keadaan di lokasi saat pemeriksaan fisik"
        case .pihak: return "Yang mengetahui, pengurus, dan tanda tangan"
        case .barcon: return "Isi detail bila barang contoh diambil"
        case .pendampingan: return "Isi detail bila pemeriksaan didampingi"
        case .lainnya: return "Isian tambahan dari server"
        }
    }
}

enum BapFormConditional: String, Equatable, Hashable {
    case barcon
    case pendampingan

    var parent: String {
        switch self {
        case .barcon: return "barcon"
        case .pendampingan: return "pendampingan"
        }
    }

    var title: String {
        switch self {
        case .barcon: return "Detail Barang Contoh"
        case .pendampingan: return "Detail Pendampingan"
        }
    }

    var note: String {
        switch self {
        case .barcon: return "Muncul karena Diajukan Barang Contoh = YA. Wajib diisi."
        case .pendampingan: return "Muncul karena Pendampingan = YA. Wajib diisi."
        }
    }
}

struct BapFormSectionGroup: Identifiable, Equatable {
    var id: String { section.id }
    let section: BapFormSectionKind
    let fields: [BapFormField]
}

enum BapFormSections {
    private static let sectionOfField: [String: BapFormSectionKind] = [
        "kendala": .kondisi,
        "ada_importir": .kondisi,
        "ada_barang": .kondisi,
        "ada_buruh": .kondisi,
        "ada_peralatan": .kondisi,
        "keterangan": .kondisi,
        "mengetahui": .pihak,
        "nama_pengurus": .pihak,
        "barcon": .barcon,
        "pendampingan": .pendampingan
    ]

    static func conditionalOf(_ field: BapFormField) -> BapFormConditional? {
        switch field.group {
        case "barcon": return .barcon
        case "pendampingan": return .pendampingan
        default: return nil
        }
    }

    static func sectionOf(_ field: BapFormField) -> BapFormSectionKind {
        if field.group == "barcon" { return .barcon }
        if field.group == "pendampingan" { return .pendampingan }
        return sectionOfField[field.name] ?? .lainnya
    }

    static func group(_ fields: [BapFormField]) -> [BapFormSectionGroup] {
        var order: [BapFormSectionKind] = []
        var map: [BapFormSectionKind: [BapFormField]] = [:]

        for f in fields where f.type != .hidden {
            let sec = sectionOf(f)
            if map[sec] == nil {
                order.append(sec)
                map[sec] = []
            }
            map[sec]?.append(f)
        }

        // Move LAINNYA to the very end, matching Android BapFormSections.group()
        if let idx = order.firstIndex(of: .lainnya) {
            order.remove(at: idx)
            order.append(.lainnya)
        }

        return order.compactMap { sec in
            guard let list = map[sec], !list.isEmpty else { return nil }
            return BapFormSectionGroup(section: sec, fields: list)
        }
    }
}

// MARK: - BAP Form UI State (Exact port of Android BapFormUiState.java)

struct BapFormUiState: Identifiable, Equatable {
    let id: UUID
    let item: AssignedIpItem
    let form: BapWebForm
    var values: [String: String]
    var isSubmitting: Bool
    var photoCount: Int?
    var photoItemNumbers: [String]
    var draft: BapDraftStore.Draft?

    init(
        id: UUID = UUID(),
        item: AssignedIpItem,
        form: BapWebForm,
        values: [String: String]? = nil,
        isSubmitting: Bool = false,
        photoCount: Int? = nil,
        photoItemNumbers: [String] = [],
        draft: BapDraftStore.Draft? = nil
    ) {
        self.id = id
        self.item = item
        self.form = form
        self.values = values ?? form.initialValues()
        self.isSubmitting = isSubmitting
        self.photoCount = photoCount
        self.photoItemNumbers = photoItemNumbers
        self.draft = draft
    }

    var restorableFieldNames: Set<String> {
        Set(form.fields.filter { $0.type != .hidden }.map(\.name))
    }
}
