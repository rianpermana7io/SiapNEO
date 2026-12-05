import SwiftUI
import UIKit
import CoreLocation
import Vision
import AVFoundation

final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var coordinateText: String = "0.0,0.0"
    @Published var hasLiveFix: Bool = false
    @Published var lastLocation: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 15
    }

    func request() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let lat = String(format: "%.6f", loc.coordinate.latitude)
        let lon = String(format: "%.6f", loc.coordinate.longitude)
        let next = "\(lat),\(lon)"
        DispatchQueue.main.async {
            self.lastLocation = loc
            if self.coordinateText != next {
                self.coordinateText = next
            }
            if !self.hasLiveFix {
                self.hasLiveFix = true
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Keep last known or default
    }
}

enum CameraPermissionHelper {
    @MainActor
    static func ensureCameraAccess() async -> Bool {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            return false
        }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    cont.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}

struct ImagePicker: UIViewControllerRepresentable {
    let sourceType: UIImagePickerController.SourceType
    let onPicked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        let resolvedSource: UIImagePickerController.SourceType =
            UIImagePickerController.isSourceTypeAvailable(sourceType) ? sourceType : .photoLibrary
        picker.sourceType = resolvedSource
        picker.mediaTypes = ["public.image"]
        picker.allowsEditing = false
        if resolvedSource == .camera {
            picker.cameraCaptureMode = .photo
            picker.modalPresentationStyle = .fullScreen
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: ImagePicker
        private var hasFinished = false

        init(_ parent: ImagePicker) { self.parent = parent }

        private static func normalizeMemorySafe(_ raw: UIImage, maxSide: CGFloat = 2048) -> UIImage {
            let sz = raw.size
            guard sz.width > 0, sz.height > 0 else { return raw }
            let longest = max(sz.width, sz.height)
            let scale = min(maxSide / longest, 1.0)
            let target = CGSize(width: max(1, floor(sz.width * scale)), height: max(1, floor(sz.height * scale)))
            return autoreleasepool {
                let fmt = UIGraphicsImageRendererFormat()
                fmt.scale = 1.0
                let renderer = UIGraphicsImageRenderer(size: target, format: fmt)
                return renderer.image { _ in
                    raw.draw(in: CGRect(origin: .zero, size: target))
                }
            }
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard !hasFinished else { return }
            hasFinished = true
            let picked = (info[.originalImage] as? UIImage).map { Self.normalizeMemorySafe($0) }
            if let img = picked {
                parent.onPicked(img)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            guard !hasFinished else { return }
            hasFinished = true
            parent.dismiss()
        }
    }
}

enum ImageWatermarkProcessor {
    static func process(
        image: UIImage,
        maxDimension: CGFloat = 1600,
        watermark: Bool,
        noPib: String,
        nokon: String,
        stepLabel: String,
        lokasi: String
    ) -> Data? {
        let origSize = image.size
        let scale = min(maxDimension / max(origSize.width, 1), maxDimension / max(origSize.height, 1), 1.0)
        let targetSize = CGSize(width: max(1, floor(origSize.width * scale)), height: max(1, floor(origSize.height * scale)))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)

        let rendered = renderer.image { ctx in
            image.draw(in: CGRect(origin: .zero, size: targetSize))

            guard watermark else { return }

            let fontSize = max(16, min(targetSize.width, targetSize.height) * 0.025)
            let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
            let headerParts = [noPib.isEmpty ? "" : "PIB \(noPib)", nokon].filter { !$0.isEmpty }
            var lines: [String] = [SiapCrypto.currentDisplayClock()]
            if !headerParts.isEmpty { lines.append(headerParts.joined(separator: " | ")) }
            if !stepLabel.isEmpty { lines.append(stepLabel) }
            if !lokasi.isEmpty && lokasi != "0.0,0.0" { lines.append("GPS: \(lokasi)") }

            let lineAttrs: [[NSAttributedString.Key: Any]] = lines.enumerated().map { idx, _ in
                [
                    .font: font,
                    .foregroundColor: idx == 0
                        ? UIColor(red: 0.49, green: 0.83, blue: 0.99, alpha: 1.0)
                        : UIColor.white
                ]
            }

            let sizes = zip(lines, lineAttrs).map { ($0 as NSString).size(withAttributes: $1) }
            let padX = fontSize * 0.8
            let padY = fontSize * 0.5
            let gap = fontSize * 0.3
            let boxW = (sizes.map(\.width).max() ?? 100) + padX * 2
            let boxH = sizes.map(\.height).reduce(0, +) + gap * CGFloat(max(0, lines.count - 1)) + padY * 2

            let margin = fontSize * 0.7
            let rect = CGRect(x: margin, y: max(margin, targetSize.height - boxH - margin), width: boxW, height: boxH)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: fontSize * 0.5)
            UIColor(red: 0.04, green: 0.07, blue: 0.13, alpha: 0.72).setFill()
            path.fill()

            var cy = rect.minY + padY
            for i in 0..<lines.count {
                (lines[i] as NSString).draw(at: CGPoint(x: rect.minX + padX, y: cy), withAttributes: lineAttrs[i])
                cy += sizes[i].height + gap
            }
        }
        // Exact v2.0.0 4-step JPEG quality ladder [88, 72, 58, 45] until within maxBytes cap
        let maxBytes = 1_200_000
        let ladder: [CGFloat] = [0.88, 0.72, 0.58, 0.45]
        var lastData: Data?
        for q in ladder {
            if let data = rendered.jpegData(compressionQuality: q) {
                lastData = data
                if data.count <= maxBytes {
                    return data
                }
            }
        }
        return lastData
    }
}

/// Exact 1:1 Port of Android SIAP NEO v2.0.0 ContainerOcr.java (zero-alloc single-pass ISO 6346 scanner)
enum ContainerOcrScanner {
    private static func toAsciiUpper(_ b: UInt8) -> UInt8 {
        (b >= 97 && b <= 122) ? (b - 32) : b
    }

    private static func isOwnerLetter(_ b: UInt8) -> Bool {
        b >= 65 && b <= 90
    }

    private static func isEquipmentCategory(_ b: UInt8) -> Bool {
        b == 85 || b == 74 || b == 90 || b == 82 // U, J, Z, R
    }

    private static func isSeparator(_ b: UInt8) -> Bool {
        b <= 32 || b == 45 || b == 46 || b == 58 || b == 47 || b == 124 || b == 95
    }

    private static func fixOcrDigit(_ raw: UInt8) -> UInt8? {
        let u = toAsciiUpper(raw)
        if u >= 48 && u <= 57 { return u }
        switch u {
        case 79, 81, 68: return 48 // O, Q, D -> 0
        case 73, 76: return 49     // I, L -> 1
        case 83: return 53         // S -> 5
        case 66: return 56         // B -> 8
        case 90: return 50         // Z -> 2
        case 71: return 54         // G -> 6
        default: return nil
        }
    }

    static func isValidIso6346(_ code: String) -> Bool {
        let bytes = Array(code.uppercased().utf8)
        guard bytes.count == 11 else { return false }
        let letterValues: [UInt8: Int] = [
            65: 10, 66: 12, 67: 13, 68: 14, 69: 15, 70: 16, 71: 17, 72: 18, 73: 19,
            74: 20, 75: 21, 76: 23, 77: 24, 78: 25, 79: 26, 80: 27, 81: 28, 82: 29,
            83: 30, 84: 31, 85: 32, 86: 34, 87: 35, 88: 36, 89: 37, 90: 38
        ]
        var sum = 0
        for i in 0..<10 {
            let val: Int
            if i < 4 {
                guard let lv = letterValues[bytes[i]] else { return false }
                val = lv
            } else {
                guard bytes[i] >= 48 && bytes[i] <= 57 else { return false }
                val = Int(bytes[i] - 48)
            }
            sum += val * (1 << i)
        }
        guard bytes[10] >= 48 && bytes[10] <= 57 else { return false }
        let checkDigit = (sum % 11) % 10
        return checkDigit == Int(bytes[10] - 48)
    }

    static func extractCandidates(from rawText: String) -> [String] {
        let bytes = Array(rawText.utf8)
        let len = bytes.count
        guard len >= 11 else { return [] }

        var validList: [String] = []
        var invalidList: [String] = []
        var validSet = Set<String>()
        var invalidSet = Set<String>()

        var i = 0
        while i <= len - 11 {
            if i > 0 && isOwnerLetter(toAsciiUpper(bytes[i - 1])) {
                i += 1
                continue
            }
            let c0 = toAsciiUpper(bytes[i])
            let c1 = toAsciiUpper(bytes[i + 1])
            let c2 = toAsciiUpper(bytes[i + 2])
            let c3 = toAsciiUpper(bytes[i + 3])
            guard isOwnerLetter(c0), isOwnerLetter(c1), isOwnerLetter(c2), isEquipmentCategory(c3) else {
                i += 1
                continue
            }

            var p = i + 4
            var digits: [UInt8] = []
            digits.reserveCapacity(7)

            // 3 digits
            while p < len && isSeparator(bytes[p]) { p += 1 }
            var ok = true
            for _ in 0..<3 {
                if p >= len { ok = false; break }
                if let d = fixOcrDigit(bytes[p]) { digits.append(d); p += 1 } else { ok = false; break }
            }
            guard ok else { i += 1; continue }

            // 3 digits
            while p < len && isSeparator(bytes[p]) { p += 1 }
            for _ in 0..<3 {
                if p >= len { ok = false; break }
                if let d = fixOcrDigit(bytes[p]) { digits.append(d); p += 1 } else { ok = false; break }
            }
            guard ok else { i += 1; continue }

            // Optional bracketed check digit
            while p < len && isSeparator(bytes[p]) { p += 1 }
            if p < len && (bytes[p] == 40 || bytes[p] == 91) { // '(' or '['
                p += 1
                while p < len && bytes[p] <= 32 { p += 1 }
            }
            guard p < len, let checkD = fixOcrDigit(bytes[p]) else {
                i += 1
                continue
            }
            digits.append(checkD)
            p += 1
            while p < len && bytes[p] <= 32 { p += 1 }
            if p < len && (bytes[p] == 41 || bytes[p] == 93) { p += 1 }

            let codeBytes = [c0, c1, c2, c3] + digits
            if let code = String(bytes: codeBytes, encoding: .ascii) {
                if isValidIso6346(code) {
                    if validSet.insert(code).inserted { validList.append(code) }
                } else {
                    if !validSet.contains(code) && invalidSet.insert(code).inserted { invalidList.append(code) }
                }
            }
            i = max(i + 1, p)
        }
        return validList + invalidList
    }

    static func scanContainerNumber(from image: UIImage) async -> String? {
        guard let cgImage = image.cgImage else { return nil }
        return await withCheckedContinuation { cont in
            let req = VNRecognizeTextRequest { request, _ in
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                let joined = observations.compactMap { $0.topCandidates(1).first?.string }
                    .joined(separator: " ")
                let candidates = Self.extractCandidates(from: joined)
                cont.resume(returning: candidates.first)
            }
            req.recognitionLevel = .accurate
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try handler.perform([req])
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }
}

final class SignatureStrokeStore: ObservableObject {
    @Published var strokes: [[CGPoint]] = []

    var isEmpty: Bool { strokes.isEmpty }

    func clear() {
        strokes.removeAll()
    }

    func renderImage(size: CGSize = CGSize(width: 600, height: 240)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            UIColor(red: 0.06, green: 0.09, blue: 0.16, alpha: 1.0).setStroke()
            ctx.cgContext.setLineWidth(3.5)
            ctx.cgContext.setLineCap(.round)
            ctx.cgContext.setLineJoin(.round)

            for stroke in strokes where stroke.count > 1 {
                ctx.cgContext.beginPath()
                ctx.cgContext.move(to: CGPoint(x: stroke[0].x * size.width, y: stroke[0].y * size.height))
                for pt in stroke.dropFirst() {
                    ctx.cgContext.addLine(to: CGPoint(x: pt.x * size.width, y: pt.y * size.height))
                }
                ctx.cgContext.strokePath()
            }
        }
    }
}

struct SignaturePadView: View {
    @ObservedObject var store: SignatureStrokeStore
    @State private var currentStroke: [CGPoint] = []

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            ZStack {
                Color.white
                Canvas { context, size in
                    for stroke in store.strokes where stroke.count > 1 {
                        var path = Path()
                        path.move(to: CGPoint(x: stroke[0].x * size.width, y: stroke[0].y * size.height))
                        for pt in stroke.dropFirst() {
                            path.addLine(to: CGPoint(x: pt.x * size.width, y: pt.y * size.height))
                        }
                        context.stroke(path, with: .color(.black), lineWidth: 3)
                    }
                    if currentStroke.count > 1 {
                        var path = Path()
                        path.move(to: CGPoint(x: currentStroke[0].x * size.width, y: currentStroke[0].y * size.height))
                        for pt in currentStroke.dropFirst() {
                            path.addLine(to: CGPoint(x: pt.x * size.width, y: pt.y * size.height))
                        }
                        context.stroke(path, with: .color(.black), lineWidth: 3)
                    }
                }
            }
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.35), lineWidth: 1))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let norm = CGPoint(
                            x: min(max(val.location.x / w, 0), 1),
                            y: min(max(val.location.y / h, 0), 1)
                        )
                        currentStroke.append(norm)
                    }
                    .onEnded { _ in
                        if currentStroke.count > 1 {
                            store.strokes.append(currentStroke)
                        }
                        currentStroke = []
                    }
            )
        }
        .frame(height: 150)
    }
}
