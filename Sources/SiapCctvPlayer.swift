import SwiftUI
import UIKit
import AVFoundation
import Network
import SafariServices

// MARK: - 1. Local Loopback HLS Proxy (Fixes SSL, Referer, Cookies, Content-Type, Comma-EXTINF & LL-HLS)

final class SiapLocalHlsProxy {
    static let shared = SiapLocalHlsProxy()

    private let queue = DispatchQueue(label: "com.siapneo.hlsproxy", qos: .userInitiated, attributes: .concurrent)
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var boundPort: UInt16 = 0

    private lazy var cookieStorage: HTTPCookieStorage = {
        HTTPCookieStorage.shared
    }()

    private lazy var upstreamSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 16
        cfg.httpCookieStorage = cookieStorage
        cfg.httpShouldSetCookies = true
        cfg.httpCookieAcceptPolicy = .always
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        return URLSession(configuration: cfg, delegate: PermissiveTLSDelegate.shared, delegateQueue: nil)
    }()

    private init() {}

    func ensureStarted() async throws -> UInt16 {
        stateLock.lock()
        if let l = listener, l.state == .ready, boundPort > 0 {
            let p = boundPort
            stateLock.unlock()
            return p
        }
        stateLock.unlock()

        return try await withCheckedThrowingContinuation { cont in
            stateLock.lock()
            if let l = listener, l.state == .ready, boundPort > 0 {
                let p = boundPort
                stateLock.unlock()
                cont.resume(returning: p)
                return
            }
            listener?.cancel()
            listener = nil
            boundPort = 0

            do {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
                let newListener = try NWListener(using: params)
                var resumed = false

                newListener.stateUpdateHandler = { [weak self] st in
                    guard let self else { return }
                    switch st {
                    case .ready:
                        let port = newListener.port?.rawValue ?? 0
                        self.stateLock.lock()
                        self.boundPort = port
                        let shouldResume = !resumed
                        resumed = true
                        self.stateLock.unlock()
                        if shouldResume {
                            if port > 0 {
                                cont.resume(returning: port)
                            } else {
                                cont.resume(throwing: URLError(.cannotOpenFile))
                            }
                        }
                    case .failed(let err):
                        self.stateLock.lock()
                        self.boundPort = 0
                        let shouldResume = !resumed
                        resumed = true
                        self.stateLock.unlock()
                        if shouldResume {
                            cont.resume(throwing: err)
                        }
                    default:
                        break
                    }
                }

                newListener.newConnectionHandler = { [weak self] conn in
                    self?.handleConnection(conn)
                }

                self.listener = newListener
                stateLock.unlock()
                newListener.start(queue: queue)
            } catch {
                stateLock.unlock()
                cont.resume(throwing: error)
            }
        }
    }

    func proxiedPlaylistURL(for upstreamURL: String, port: UInt16) -> URL? {
        let encoded = Self.base64URLEncode(upstreamURL)
        return URL(string: "http://127.0.0.1:\(port)/p.m3u8?u=\(encoded)")
    }

    private func proxiedURL(for upstreamURL: String, port: UInt16, isPlaylist: Bool) -> String {
        let encoded = Self.base64URLEncode(upstreamURL)
        if isPlaylist {
            return "http://127.0.0.1:\(port)/p.m3u8?u=\(encoded)"
        }
        let pathExt = (URL(string: upstreamURL)?.pathExtension ?? "").lowercased()
        let safeExt: String
        switch pathExt {
        case "ts", "mp4", "fmp4", "m4s", "m4a", "aac", "key":
            safeExt = pathExt
        default:
            safeExt = "ts"
        }
        return "http://127.0.0.1:\(port)/seg.\(safeExt)?u=\(encoded)"
    }

    // MARK: Connection Handling

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveHTTPRequest(on: conn, buffer: Data())
    }

    private func receiveHTTPRequest(on conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            if error != nil {
                conn.cancel()
                return
            }
            var acc = buffer
            if let data { acc.append(data) }
            if let range = acc.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = acc[..<range.lowerBound]
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                self.dispatchHTTPRequest(headerStr, on: conn)
            } else if isComplete || acc.count > 32768 {
                conn.cancel()
            } else {
                self.receiveHTTPRequest(on: conn, buffer: acc)
            }
        }
    }

    private func dispatchHTTPRequest(_ rawHeaders: String, on conn: NWConnection) {
        let lines = rawHeaders.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendSimpleError(on: conn, status: 400, text: "Bad Request")
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendSimpleError(on: conn, status: 400, text: "Malformed Request")
            return
        }
        let method = String(parts[0]).uppercased()
        let pathAndQuery = String(parts[1])

        // Extract optional Range header for fMP4 / byte-range requests
        var rangeHeader: String?
        for line in lines.dropFirst() {
            if line.lowercased().hasPrefix("range:") {
                rangeHeader = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            }
        }

        guard let comps = URLComponents(string: "http://127.0.0.1\(pathAndQuery)"),
              let b64 = comps.queryItems?.first(where: { $0.name == "u" })?.value,
              let upstreamStr = Self.base64URLDecode(b64),
              let upstreamURL = URL(string: upstreamStr) else {
            sendSimpleError(on: conn, status: 400, text: "Invalid target")
            return
        }

        let isExpectedPlaylist = comps.path.lowercased().hasSuffix(".m3u8")

        Task { [weak self] in
            guard let self else { conn.cancel(); return }
            await self.proxyUpstream(
                url: upstreamURL,
                method: method,
                rangeHeader: rangeHeader,
                isExpectedPlaylist: isExpectedPlaylist,
                on: conn
            )
        }
    }

    private func proxyUpstream(
        url: URL,
        method: String,
        rangeHeader: String?,
        isExpectedPlaylist: Bool,
        on conn: NWConnection
    ) async {
        var req = URLRequest(url: url)
        req.httpMethod = (method == "HEAD") ? "HEAD" : "GET"
        req.timeoutInterval = 11
        for (k, v) in CctvHttpHeaders.headers(for: url.absoluteString) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let rangeHeader, !isExpectedPlaylist {
            req.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }

        do {
            let (data, response) = try await upstreamSession.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                sendSimpleError(on: conn, status: 502, text: "Invalid upstream response")
                return
            }

            let finalURL = http.url ?? url
            guard (200...299).contains(http.statusCode) else {
                sendSimpleError(on: conn, status: http.statusCode, text: "Upstream HTTP \(http.statusCode)")
                return
            }

            if method == "HEAD" {
                let ct = isExpectedPlaylist
                    ? "application/vnd.apple.mpegurl; charset=utf-8"
                    : Self.resolvedSegmentContentType(url: finalURL, upstreamCT: http.value(forHTTPHeaderField: "Content-Type"))
                sendResponse(on: conn, status: http.statusCode, contentType: ct, body: Data(), extraHeaders: [:])
                return
            }

            // Detect playlist either by extension or #EXTM3U signature
            let looksLikeM3u8: Bool
            if isExpectedPlaylist {
                looksLikeM3u8 = true
            } else if data.count <= 256_000, let head = String(data: data.prefix(64), encoding: .utf8) {
                looksLikeM3u8 = head.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U")
            } else {
                looksLikeM3u8 = false
            }

            if looksLikeM3u8 {
                let rawText = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
                let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed.contains("#EXTM3U") else {
                    sendSimpleError(on: conn, status: 502, text: "Stream kosong / offline")
                    return
                }
                stateLock.lock()
                let port = boundPort
                stateLock.unlock()
                let rewritten = rewritePlaylist(rawText, baseURL: finalURL, port: port)
                let outData = Data(rewritten.utf8)
                sendResponse(
                    on: conn,
                    status: 200,
                    contentType: "application/vnd.apple.mpegurl; charset=utf-8",
                    body: outData,
                    extraHeaders: ["Cache-Control": "no-cache, no-store"]
                )
            } else {
                let ct = Self.resolvedSegmentContentType(
                    url: finalURL,
                    upstreamCT: http.value(forHTTPHeaderField: "Content-Type")
                )
                var extra: [String: String] = ["Accept-Ranges": "bytes"]
                if let cr = http.value(forHTTPHeaderField: "Content-Range") {
                    extra["Content-Range"] = cr
                }
                sendResponse(on: conn, status: http.statusCode, contentType: ct, body: data, extraHeaders: extra)
            }
        } catch {
            sendSimpleError(on: conn, status: 502, text: error.localizedDescription)
        }
    }

    // MARK: Bulletproof HLS Manifest Sanitizer & URI Rewriter

    private func rewritePlaylist(_ text: String, baseURL: URL, port: UInt16) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalized.components(separatedBy: "\n")
        var out: [String] = []
        out.reserveCapacity(lines.count)

        let commaExtInfRegex = try? NSRegularExpression(pattern: #"^#EXTINF:(\d+),(\d+)(.*)$"#)
        let uriAttrRegex = try? NSRegularExpression(pattern: #"URI="([^"]+)""#)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                out.append("")
                continue
            }

            // Strip LL-HLS blocking reload directives so HTTP/1.1 loopback never stalls (e.g. ctptollways v10)
            if line.hasPrefix("#EXT-X-SERVER-CONTROL:")
                || line.hasPrefix("#EXT-X-PART-INF:")
                || line.hasPrefix("#EXT-X-PART:")
                || line.hasPrefix("#EXT-X-PRELOAD-HINT:")
                || line.hasPrefix("#EXT-X-RENDITION-REPORT:") {
                continue
            }

            // Downgrade LL-HLS v10 to standard fMP4 HLS v7 once LL-HLS tags are stripped
            if line == "#EXT-X-VERSION:10" || line == "#EXT-X-VERSION:9" || line == "#EXT-X-VERSION:8" {
                out.append("#EXT-X-VERSION:7")
                continue
            }

            // Fix European comma decimals in #EXTINF (e.g. #EXTINF:2,479967, -> #EXTINF:2.479967,)
            if line.hasPrefix("#EXTINF:"), let rx = commaExtInfRegex {
                let ns = line as NSString
                if let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                    let whole = ns.substring(with: m.range(at: 1))
                    let frac = ns.substring(with: m.range(at: 2))
                    let tail = ns.substring(with: m.range(at: 3))
                    let safeTail = tail.hasPrefix(",") ? tail : ",\(tail)"
                    out.append("#EXTINF:\(whole).\(frac)\(safeTail)")
                    continue
                }
            }

            // Rewrite URI="..." inside tags like #EXT-X-MAP, #EXT-X-KEY, #EXT-X-MEDIA
            if line.hasPrefix("#") {
                if line.contains("URI=\""), let rx = uriAttrRegex {
                    let ns = line as NSString
                    let matches = rx.matches(in: line, range: NSRange(location: 0, length: ns.length))
                    var replaced = line
                    for m in matches.reversed() {
                        let rawUri = ns.substring(with: m.range(at: 1))
                        if let abs = URL(string: rawUri, relativeTo: baseURL)?.absoluteURL {
                            let isPl = abs.pathExtension.lowercased() == "m3u8" || abs.absoluteString.lowercased().contains(".m3u8")
                            let proxied = proxiedURL(for: abs.absoluteString, port: port, isPlaylist: isPl)
                            if let swiftRange = Range(m.range(at: 1), in: replaced) {
                                replaced.replaceSubrange(swiftRange, with: proxied)
                            }
                        }
                    }
                    out.append(replaced)
                } else {
                    out.append(line)
                }
                continue
            }

            // Plain URI line (either variant playlist or media segment)
            if let abs = URL(string: line, relativeTo: baseURL)?.absoluteURL {
                let absStr = abs.absoluteString
                let isPl = abs.pathExtension.lowercased() == "m3u8" || absStr.lowercased().contains(".m3u8")
                out.append(proxiedURL(for: absStr, port: port, isPlaylist: isPl))
            } else {
                out.append(line)
            }
        }

        return out.joined(separator: "\n") + "\n"
    }

    private func sendResponse(
        on conn: NWConnection,
        status: Int,
        contentType: String,
        body: Data,
        extraHeaders: [String: String]
    ) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 206: reason = "Partial Content"
        case 400: reason = "Bad Request"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 502: reason = "Bad Gateway"
        default: reason = "HTTP \(status)"
        }
        var hdr = "HTTP/1.1 \(status) \(reason)\r\n"
        hdr += "Content-Type: \(contentType)\r\n"
        hdr += "Content-Length: \(body.count)\r\n"
        hdr += "Connection: close\r\n"
        for (k, v) in extraHeaders {
            hdr += "\(k): \(v)\r\n"
        }
        hdr += "\r\n"

        var packet = Data(hdr.utf8)
        packet.append(body)
        conn.send(content: packet, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private func sendSimpleError(on conn: NWConnection, status: Int, text: String) {
        sendResponse(on: conn, status: status, contentType: "text/plain; charset=utf-8", body: Data(text.utf8), extraHeaders: [:])
    }

    private static func resolvedSegmentContentType(url: URL, upstreamCT: String?) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "ts": return "video/MP2T"
        case "mp4", "fmp4", "m4s": return "video/mp4"
        case "m4a": return "audio/mp4"
        case "aac": return "audio/aac"
        case "m3u8": return "application/vnd.apple.mpegurl; charset=utf-8"
        default:
            let ct = (upstreamCT ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if ct.isEmpty || ct.lowercased().contains("octet-stream") {
                return "video/MP2T"
            }
            return ct
        }
    }

    static func base64URLEncode(_ str: String) -> String {
        Data(str.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ str: String) -> String? {
        var b64 = str
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - 2. Resilient HLS Player Controller (KVO + 4x Auto-Retry + Stall Watchdog)

enum CctvPlaybackPhase: Equatable {
    case loading(String)
    case retrying(attempt: Int, maxAttempts: Int, reason: String)
    case playing
    case failed(title: String, detail: String)
}

@MainActor
final class SiapCctvPlayerController: ObservableObject {
    @Published var player: AVPlayer?
    @Published var phase: CctvPlaybackPhase = .loading("Menghubungkan siaran CCTV...")
    @Published var isMuted: Bool = true {
        didSet { player?.isMuted = isMuted }
    }

    private let maxRetries = 4
    private var retryCount = 0
    private var currentStreamURL: String = ""
    private var onProbeResult: ((Bool) -> Void)?

    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var stallObserver: NSObjectProtocol?
    private var failEndObserver: NSObjectProtocol?
    private var retryTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var isStopped = false

    func start(streamURL: String, onProbeResult: @escaping (Bool) -> Void) {
        stop()
        self.isStopped = false
        self.currentStreamURL = streamURL
        self.onProbeResult = onProbeResult
        self.retryCount = 0
        configureAudioSession()
        launchAttempt()
    }

    func manualReload() {
        guard !currentStreamURL.isEmpty else { return }
        let url = currentStreamURL
        let cb = onProbeResult ?? { _ in }
        start(streamURL: url, onProbeResult: cb)
    }

    func stop() {
        isStopped = true
        retryTask?.cancel()
        retryTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        clearPlayerObservers()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    private func clearPlayerObservers() {
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let o = stallObserver {
            NotificationCenter.default.removeObserver(o)
            stallObserver = nil
        }
        if let o = failEndObserver {
            NotificationCenter.default.removeObserver(o)
            failEndObserver = nil
        }
    }

    private func launchAttempt() {
        guard !isStopped else { return }
        watchdogTask?.cancel()
        clearPlayerObservers()
        player?.pause()

        if retryCount == 0 {
            phase = .loading("Menghubungkan siaran HLS...")
        }

        let targetStr = currentStreamURL
        Task { [weak self] in
            guard let self, !self.isStopped else { return }

            // 1. Start local loopback HLS proxy (bypasses TLS errors, fixes headers/cookies/comma-EXTINF/Content-Type)
            let playURL: URL
            do {
                let port = try await SiapLocalHlsProxy.shared.ensureStarted()
                guard let proxied = SiapLocalHlsProxy.shared.proxiedPlaylistURL(for: targetStr, port: port) else {
                    self.handleFailure(reason: "URL stream kamera tidak valid.")
                    return
                }
                playURL = proxied
            } catch {
                guard let direct = URL(string: targetStr) else {
                    self.handleFailure(reason: "URL stream kamera tidak valid.")
                    return
                }
                playURL = direct
            }

            guard !self.isStopped else { return }

            let asset = AVURLAsset(url: playURL)
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 2.0
            item.canUseNetworkResourcesForLiveStreamingWhilePaused = false

            let avPlayer = AVPlayer(playerItem: item)
            avPlayer.isMuted = self.isMuted
            avPlayer.automaticallyWaitsToMinimizeStalling = true
            self.player = avPlayer

            self.statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped else { return }
                    switch observedItem.status {
                    case .readyToPlay:
                        self.watchdogTask?.cancel()
                        self.retryCount = 0
                        self.phase = .playing
                        self.onProbeResult?(true)
                    case .failed:
                        let msg = Self.describeError(observedItem.error)
                        self.handleFailure(reason: msg)
                    default:
                        break
                    }
                }
            }

            self.timeControlObservation = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self] obsPlayer, _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped else { return }
                    if obsPlayer.timeControlStatus == .playing {
                        self.watchdogTask?.cancel()
                        self.retryCount = 0
                        self.phase = .playing
                        self.onProbeResult?(true)
                    }
                }
            }

            self.failEndObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] note in
                let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped else { return }
                    self.handleFailure(reason: Self.describeError(err))
                }
            }

            self.stallObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemPlaybackStalled,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped else { return }
                    if self.phase == .playing {
                        self.phase = .loading("Buffering ulang siaran live...")
                        self.player?.play()
                        self.startWatchdog(seconds: 12)
                    }
                }
            }

            avPlayer.play()
            self.startWatchdog(seconds: 16)
        }
    }

    private func startWatchdog(seconds: Int) {
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, !self.isStopped else { return }
                if self.phase != .playing {
                    self.handleFailure(reason: "Waktu tunggu habis (server CCTV lambat / tidak merespons).")
                }
            }
        }
    }

    private func handleFailure(reason: String) {
        guard !isStopped else { return }
        watchdogTask?.cancel()

        // Fast-fail if upstream returned obvious offline/404/empty playlist after 1 retry
        let isLikelyOffline = reason.contains("502") || reason.contains("404") || reason.lowercased().contains("kosong")
        let allowedRetries = isLikelyOffline ? 1 : maxRetries

        if retryCount < allowedRetries {
            retryCount += 1
            let attempt = retryCount
            let delaySec = Double(attempt) * 1.2 + 0.5
            phase = .retrying(attempt: attempt, maxAttempts: allowedRetries, reason: reason)
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    self?.launchAttempt()
                }
            }
        } else {
            onProbeResult?(false)
            phase = .failed(
                title: isLikelyOffline ? "Kamera CCTV Sedang Offline" : "Gagal Memutar Siaran CCTV",
                detail: reason
            )
        }
    }

    private static func describeError(_ error: Error?) -> String {
        guard let err = error as NSError? else {
            return "Stream tidak tersedia atau terputus dari penyedia."
        }
        if err.domain == NSURLErrorDomain {
            switch err.code {
            case NSURLErrorTimedOut:
                return "Koneksi ke server CCTV timeout."
            case NSURLErrorNotConnectedToInternet:
                return "Tidak ada koneksi internet."
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost:
                return "Server CCTV tidak dapat dijangkau."
            default:
                return "Gangguan jaringan (\(err.code)): \(err.localizedDescription)"
            }
        }
        if let underlying = err.userInfo[NSUnderlyingErrorKey] as? NSError {
            if underlying.code == -12938 || underlying.code == -12642 || underlying.code == 502 {
                return "Server CCTV sedang offline atau tidak mengirim video (kode \(underlying.code))."
            }
            return "\(err.localizedDescription) (kode \(underlying.code))"
        }
        return err.localizedDescription
    }
}

// MARK: - 3. Direct AVPlayerLayer Surface (Zero Scrubber Glitches, Supports Aspect Fit / Fill)

struct SiapCctvVideoSurface: UIViewRepresentable {
    let player: AVPlayer?
    let fillScreen: Bool

    func makeUIView(context: Context) -> PlayerLayerContainerView {
        let view = PlayerLayerContainerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = fillScreen ? .resizeAspectFill : .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerLayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = fillScreen ? .resizeAspectFill : .resizeAspect
    }

    final class PlayerLayerContainerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

// MARK: - 4. Native SFSafariViewController (Exact iOS Equivalent of Android openCctvInCustomTab)

struct SiapSafariSheetView: UIViewControllerRepresentable {
    let url: URL
    let tintColor: UIColor

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let cfg = SFSafariViewController.Configuration()
        cfg.entersReaderIfAvailable = false
        cfg.barCollapsingEnabled = true
        let vc = SFSafariViewController(url: url, configuration: cfg)
        vc.preferredBarTintColor = tintColor
        vc.preferredControlTintColor = .white
        vc.dismissButtonStyle = .done
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

// MARK: - 5. Rebuilt Resilient CctvLivePlayerSheet (HLS Proxy + Snapshot + SFSafariViewController)

struct CctvLivePlayerSheet: View {
    @ObservedObject var vm: PortMapViewModel
    let camera: CctvCamera
    let colors: SiapColors
    @Environment(\.dismiss) private var dismiss

    @StateObject private var hlsController = SiapCctvPlayerController()
    @State private var fillScreen = false
    @State private var showHud = true
    @State private var snapshotImage: UIImage?
    @State private var snapshotUpdatedText = ""
    @State private var snapshotError: String?
    @State private var snapshotLoading = true
    @State private var snapshotTask: Task<Void, Never>?
    @State private var showRename = false
    @State private var renameText = ""

    private var isFav: Bool { vm.favoriteCctvIds.contains(camera.id) }
    private var displayName: String { camera.displayName(customNames: vm.customCctvNames) }

    var body: some View {
        Group {
            if camera.isWebPortalCamera, let webUrl = camera.resolvedWebUrl() {
                // Exact 1:1 Android parity: WEB_PORTAL opens in native SFSafariViewController (Chrome Custom Tab equivalent)
                SiapSafariSheetView(
                    url: webUrl,
                    tintColor: UIColor(red: 0.08, green: 0.20, blue: 0.26, alpha: 1.0)
                )
                .ignoresSafeArea()
            } else {
                nativePlayerBody
            }
        }
        .onAppear { startActiveMode() }
        .onDisappear { stopAll() }
        .alert("Ubah Nama CCTV", isPresented: $showRename) {
            TextField("Nama tampilan kamera", text: $renameText)
            Button("Reset Bawaan") { vm.renameCctv(camera.id, newName: "") }
            Button("Batal", role: .cancel) {}
            Button("Simpan") { vm.renameCctv(camera.id, newName: renameText) }
        } message: {
            Text("Nama asli: \(camera.name)")
        }
    }

    private var nativePlayerBody: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Video / Snapshot Canvas
            Group {
                if camera.isSnapshotCamera {
                    snapshotContent
                } else {
                    hlsContent
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showHud.toggle()
                }
            }

            // Overlay HUD (Top + Bottom bars)
            if showHud {
                VStack(spacing: 0) {
                    hudTopBar
                    Spacer()
                    hudBottomBar
                }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var hlsContent: some View {
        ZStack {
            SiapCctvVideoSurface(player: hlsController.player, fillScreen: fillScreen)
                .ignoresSafeArea()

            switch hlsController.phase {
            case .playing:
                EmptyView()
            case .loading(let msg):
                statusBadgeOverlay(
                    spinner: true,
                    title: msg,
                    subtitle: camera.corridor,
                    showRetry: false
                )
            case .retrying(let attempt, let maxAttempts, let reason):
                statusBadgeOverlay(
                    spinner: true,
                    title: "Menghubungkan ulang (\(attempt)/\(maxAttempts))...",
                    subtitle: reason,
                    showRetry: true
                )
            case .failed(let title, let detail):
                statusBadgeOverlay(
                    spinner: false,
                    title: title,
                    subtitle: detail,
                    showRetry: true
                )
            }
        }
    }

    @ViewBuilder
    private var snapshotContent: some View {
        ZStack {
            if let img = snapshotImage {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: fillScreen ? .fill : .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            if snapshotLoading && snapshotImage == nil {
                statusBadgeOverlay(
                    spinner: true,
                    title: "Memuat snapshot Pintu Air SDA...",
                    subtitle: camera.corridor,
                    showRetry: false
                )
            } else if let err = snapshotError, snapshotImage == nil {
                statusBadgeOverlay(
                    spinner: false,
                    title: "Gagal Memuat Snapshot CCTV",
                    subtitle: err,
                    showRetry: true
                )
            }
        }
    }

    private func statusBadgeOverlay(spinner: Bool, title: String, subtitle: String, showRetry: Bool) -> some View {
        VStack(spacing: 11) {
            if spinner {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.25)
            } else {
                Image(systemName: "video.slash.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(Color(hex: 0xFCA5A5))
            }
            Text(title)
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
            if showRetry {
                HStack(spacing: 10) {
                    Button {
                        reloadActiveMode()
                    } label: {
                        Label("Coba Lagi", systemImage: "arrow.clockwise")
                            .font(.system(size: 12.5, weight: .bold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(colors.secondary)
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    if let rawUrl = URL(string: camera.resolvedStreamUrl) {
                        Button {
                            UIApplication.shared.open(rawUrl)
                        } label: {
                            Label("Buka Safari", systemImage: "safari")
                                .font(.system(size: 12.5, weight: .bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.18))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .background(Color.black.opacity(0.76))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
        .padding(.horizontal, 28)
    }

    private var liveBadgeInfo: (color: Color, label: String) {
        if camera.isSnapshotCamera {
            return snapshotImage != nil ? (Color(hex: 0x16A34A), "SNAPSHOT") : (Color(hex: 0xF59E0B), "MEMUAT")
        }
        switch hlsController.phase {
        case .playing: return (Color(hex: 0xDC2626), "LIVE")
        case .loading, .retrying: return (Color(hex: 0xF59E0B), "MEMUAT")
        case .failed: return (Color(hex: 0x64748B), "OFFLINE")
        }
    }

    private var hudTopBar: some View {
        let badge = liveBadgeInfo
        return HStack(spacing: 9) {
            Button {
                stopAll()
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
                        Circle().fill(.white).frame(width: 6, height: 6)
                        Text(badge.label)
                            .font(.system(size: 9.5, weight: .heavy))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(badge.color)
                    .clipShape(Capsule())

                    Text(displayName)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Text("\(camera.corridor) · \(camera.provider)")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                vm.toggleFavoriteCctv(camera.id)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(isFav ? SiapColors.brandAmber : .white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            Button {
                renameText = displayName
                showRename = true
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.88), Color.black.opacity(0.0)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var hudBottomBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(camera.categoryType.label) · \(camera.resolvedCity)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                if camera.isSnapshotCamera && !snapshotUpdatedText.isEmpty {
                    Text("Diperbarui \(snapshotUpdatedText) WIB (auto 5 dtk)")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.7))
                } else {
                    Text("Ketuk video untuk sembunyikan HUD")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.68))
                }
            }

            Spacer()

            Button {
                fillScreen.toggle()
            } label: {
                Image(systemName: fillScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.18))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fillScreen ? "Tampilan Pas" : "Penuhi Layar")

            if !camera.isSnapshotCamera {
                Button {
                    hlsController.isMuted.toggle()
                } label: {
                    Image(systemName: hlsController.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.18))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }

            Button {
                reloadActiveMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11.5, weight: .bold))
                    Text("Muat Ulang").font(.system(size: 11.5, weight: .bold))
                }
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(Color.white.opacity(0.2))
                .foregroundStyle(.white)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.0), Color.black.opacity(0.88)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: Lifecycle

    private func startActiveMode() {
        if camera.isWebPortalCamera { return }
        if camera.isSnapshotCamera {
            startSnapshotLoop()
        } else {
            hlsController.start(streamURL: camera.resolvedStreamUrl) { isLive in
                vm.markCctvProbeResult(camera.id, isOnline: isLive)
            }
        }
    }

    private func reloadActiveMode() {
        if camera.isSnapshotCamera {
            snapshotError = nil
            snapshotLoading = true
            startSnapshotLoop()
        } else {
            hlsController.manualReload()
        }
    }

    private func startSnapshotLoop() {
        snapshotTask?.cancel()
        snapshotLoading = true
        snapshotTask = Task {
            while !Task.isCancelled {
                await fetchSnapshotOnce()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func fetchSnapshotOnce() async {
        guard let url = URL(string: camera.resolvedStreamUrl) else {
            await MainActor.run {
                snapshotError = "URL snapshot tidak valid."
                snapshotLoading = false
            }
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.cachePolicy = .reloadIgnoringLocalCacheData
        for (k, v) in CctvHttpHeaders.headers(for: camera.resolvedStreamUrl) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        let sess = URLSession(configuration: cfg, delegate: PermissiveTLSDelegate.shared, delegateQueue: nil)
        defer { sess.finishTasksAndInvalidate() }

        do {
            let (data, resp) = try await sess.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code), let img = UIImage(data: data) {
                let nowTxt = SiapCrypto.wibFormatter("HH:mm:ss").string(from: Date())
                await MainActor.run {
                    snapshotImage = img
                    snapshotUpdatedText = nowTxt
                    snapshotError = nil
                    snapshotLoading = false
                    vm.markCctvProbeResult(camera.id, isOnline: true)
                }
            } else {
                await MainActor.run {
                    snapshotLoading = false
                    if snapshotImage == nil {
                        snapshotError = "Kamera snapshot sedang tidak mengirim gambar (HTTP \(code))."
                    }
                    vm.markCctvProbeResult(camera.id, isOnline: false)
                }
            }
        } catch {
            await MainActor.run {
                snapshotLoading = false
                if snapshotImage == nil {
                    snapshotError = "Gagal memuat snapshot: \(error.localizedDescription)"
                }
                vm.markCctvProbeResult(camera.id, isOnline: false)
            }
        }
    }

    private func stopAll() {
        hlsController.stop()
        snapshotTask?.cancel()
        snapshotTask = nil
    }
}
