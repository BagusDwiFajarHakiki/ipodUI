import Foundation
import UIKit
import MediaPlayer
import AVFoundation

struct IPodResolvedStream {
    let url: URL
    let userAgent: String
    let duration: TimeInterval?
    let fallbackCandidates: [(url: URL, userAgent: String)]
    let hasFullLengthStream: Bool

    init(
        url: URL,
        userAgent: String,
        duration: TimeInterval?,
        fallbackCandidates: [(url: URL, userAgent: String)],
        hasFullLengthStream: Bool = true
    ) {
        self.url = url
        self.userAgent = userAgent
        self.duration = duration
        self.fallbackCandidates = fallbackCandidates
        self.hasFullLengthStream = hasFullLengthStream
    }
}

enum IPodStreamResolutionResult {
    case playable(IPodResolvedStream)
    case failed(reason: String)
}

enum IPodTrackDownloadState: Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case downloaded
}

private final class StreamAudioDownloadSession: NSObject, URLSessionDownloadDelegate {
    private let onProgress: (Double) -> Void
    private let onComplete: (URL?, String?) -> Void
    private let stateLock = NSLock()
    private var session: URLSession?
    private var activeDataTasks: [URLSessionDataTask] = []
    private var isFinished = false

    init(
        request: URLRequest,
        onProgress: @escaping (Double) -> Void,
        onComplete: @escaping (URL?, String?) -> Void
    ) {
        self.onProgress = onProgress
        self.onComplete = onComplete
        super.init()

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20.0
        cfg.timeoutIntervalForResource = 180.0
        cfg.httpMaximumConnectionsPerHost = 4

        if let url = request.url, Self.isHLSURL(url) {
            let urlSession = URLSession(configuration: cfg)
            self.session = urlSession
            startHLSDownload(initialRequest: request, urlSession: urlSession)
        } else {
            let urlSession = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
            self.session = urlSession
            urlSession.downloadTask(with: request).resume()
        }
    }

    static func isHLSURL(_ url: URL) -> Bool {
        let abs = url.absoluteString.lowercased()
        return url.pathExtension.lowercased() == "m3u8"
            || abs.contains(".m3u8")
            || abs.contains("/manifest/hls")
    }

    func cancel() {
        stateLock.lock()
        isFinished = true
        let tasks = activeDataTasks
        activeDataTasks.removeAll()
        let activeSession = session
        session = nil
        stateLock.unlock()

        for t in tasks { t.cancel() }
        activeSession?.invalidateAndCancel()
    }

    private func isCancelledOrFinished() -> Bool {
        stateLock.lock()
        let done = isFinished
        stateLock.unlock()
        return done
    }

    private func trackDataTask(_ task: URLSessionDataTask) {
        stateLock.lock()
        if !isFinished {
            activeDataTasks.append(task)
        }
        stateLock.unlock()
    }

    private func untrackDataTask(_ task: URLSessionDataTask) {
        stateLock.lock()
        activeDataTasks.removeAll { $0 === task }
        stateLock.unlock()
    }

    private func finish(fileURL: URL?, errorReason: String?) {
        stateLock.lock()
        guard !isFinished else {
            stateLock.unlock()
            if let fileURL = fileURL { try? FileManager.default.removeItem(at: fileURL) }
            return
        }
        isFinished = true
        let tasks = activeDataTasks
        activeDataTasks.removeAll()
        let activeSession = session
        session = nil
        stateLock.unlock()

        for t in tasks { t.cancel() }
        activeSession?.finishTasksAndInvalidate()
        onComplete(fileURL, errorReason)
    }

    private func startHLSDownload(initialRequest: URLRequest, urlSession: URLSession) {
        let ua = initialRequest.value(forHTTPHeaderField: "User-Agent") ?? ""
        fetchPlaylistText(url: initialRequest.url!, userAgent: ua, urlSession: urlSession) { [weak self] text, finalURL, errReason in
            guard let self = self, !self.isCancelledOrFinished() else { return }
            guard let text = text, let resolvedURL = finalURL else {
                self.finish(fileURL: nil, errorReason: errReason ?? "HLS playlist failed")
                return
            }

            if text.contains("#EXT-X-MEDIA:") && text.contains("TYPE=AUDIO") {
                guard let audioMediaURL = IPodStreamingLibrary.bestHLSAudioURL(fromMasterText: text, baseURL: resolvedURL) else {
                    self.finish(fileURL: nil, errorReason: "No HLS audio track")
                    return
                }
                self.fetchPlaylistText(url: audioMediaURL, userAgent: ua, urlSession: urlSession) { [weak self] mediaText, mediaFinalURL, mediaErr in
                    guard let self = self, !self.isCancelledOrFinished() else { return }
                    guard let mediaText = mediaText, let mediaURL = mediaFinalURL else {
                        self.finish(fileURL: nil, errorReason: mediaErr ?? "HLS audio playlist failed")
                        return
                    }
                    self.downloadMediaPlaylist(text: mediaText, baseURL: mediaURL, userAgent: ua, urlSession: urlSession)
                }
                return
            }

            if text.contains("#EXT-X-STREAM-INF:") {
                guard let variantURL = IPodStreamingLibrary.lowestBandwidthHLSVariantURL(fromMasterText: text, baseURL: resolvedURL) else {
                    self.finish(fileURL: nil, errorReason: "No HLS stream variant")
                    return
                }
                self.fetchPlaylistText(url: variantURL, userAgent: ua, urlSession: urlSession) { [weak self] mediaText, mediaFinalURL, mediaErr in
                    guard let self = self, !self.isCancelledOrFinished() else { return }
                    guard let mediaText = mediaText, let mediaURL = mediaFinalURL else {
                        self.finish(fileURL: nil, errorReason: mediaErr ?? "HLS variant playlist failed")
                        return
                    }
                    self.downloadMediaPlaylist(text: mediaText, baseURL: mediaURL, userAgent: ua, urlSession: urlSession)
                }
                return
            }

            self.downloadMediaPlaylist(text: text, baseURL: resolvedURL, userAgent: ua, urlSession: urlSession)
        }
    }

    private func fetchPlaylistText(
        url: URL,
        userAgent: String,
        urlSession: URLSession,
        completion: @escaping (String?, URL?, String?) -> Void
    ) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15.0
        if !userAgent.isEmpty {
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        var taskRef: URLSessionDataTask?
        let task = urlSession.dataTask(with: req) { [weak self] data, response, error in
            if let t = taskRef { self?.untrackDataTask(t) }
            if let error = error {
                completion(nil, nil, error.localizedDescription)
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code), let data = data, let text = String(data: data, encoding: .utf8) else {
                completion(nil, nil, "HLS HTTP \(code)")
                return
            }
            completion(text, response?.url ?? url, nil)
        }
        taskRef = task
        trackDataTask(task)
        task.resume()
    }

    private struct HLSSegmentPart {
        let url: URL
        let rangeHeader: String?
    }

    private func downloadMediaPlaylist(text: String, baseURL: URL, userAgent: String, urlSession: URLSession) {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        var hasInitMap = false
        var parts: [HLSSegmentPart] = []
        var pendingByteRange: String?
        var lastRangeEnd: Int64 = 0

        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-KEY:") {
                if !line.contains("METHOD=NONE") {
                    finish(fileURL: nil, errorReason: "Encrypted HLS stream")
                    return
                }
                continue
            }
            if line.hasPrefix("#EXT-X-MAP:") {
                if let uri = Self.extractQuotedAttr("URI", from: line),
                   let mapURL = URL(string: uri, relativeTo: baseURL)?.absoluteURL {
                    hasInitMap = true
                    var rangeHdr: String?
                    if let br = Self.extractQuotedAttr("BYTERANGE", from: line),
                       let parsed = Self.parseByteRangeHeader(br, previousEnd: 0) {
                        rangeHdr = parsed.header
                    }
                    parts.append(HLSSegmentPart(url: mapURL, rangeHeader: rangeHdr))
                }
                continue
            }
            if line.hasPrefix("#EXT-X-BYTERANGE:") {
                let raw = String(line.dropFirst("#EXT-X-BYTERANGE:".count)).trimmingCharacters(in: .whitespaces)
                if let parsed = Self.parseByteRangeHeader(raw, previousEnd: lastRangeEnd) {
                    pendingByteRange = parsed.header
                    lastRangeEnd = parsed.nextEnd
                }
                continue
            }
            if line.hasPrefix("#") {
                continue
            }
            if let segURL = URL(string: line, relativeTo: baseURL)?.absoluteURL {
                parts.append(HLSSegmentPart(url: segURL, rangeHeader: pendingByteRange))
                pendingByteRange = nil
            }
        }

        guard !parts.isEmpty else {
            finish(fileURL: nil, errorReason: "Empty HLS playlist")
            return
        }

        let ext: String
        if hasInitMap {
            ext = "mp4"
        } else if let firstSeg = parts.first?.url.pathExtension.lowercased(), firstSeg == "aac" {
            ext = "aac"
        } else {
            ext = "ts"
        }

        let tempDest = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipod_dl_\(UUID().uuidString).\(ext)")
        FileManager.default.createFile(atPath: tempDest.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: tempDest) else {
            try? FileManager.default.removeItem(at: tempDest)
            finish(fileURL: nil, errorReason: "Cannot open temp audio file")
            return
        }

        let totalParts = parts.count
        var completedParts = 0
        let batchSize = 4

        func cleanupAndFail(_ reason: String) {
            handle.closeFile()
            try? FileManager.default.removeItem(at: tempDest)
            finish(fileURL: nil, errorReason: reason)
        }

        func fetchSegment(_ part: HLSSegmentPart, retriesLeft: Int, completion: @escaping (Data?, String?) -> Void) {
            guard !isCancelledOrFinished() else {
                completion(nil, "Cancelled")
                return
            }
            var req = URLRequest(url: part.url)
            req.timeoutInterval = 18.0
            if !userAgent.isEmpty {
                req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            }
            if let r = part.rangeHeader {
                req.setValue(r, forHTTPHeaderField: "Range")
            }
            var taskRef: URLSessionDataTask?
            let task = urlSession.dataTask(with: req) { [weak self] data, response, error in
                if let t = taskRef { self?.untrackDataTask(t) }
                guard let self = self, !self.isCancelledOrFinished() else {
                    completion(nil, "Cancelled")
                    return
                }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if error == nil, (200...299).contains(code), let data = data, !data.isEmpty {
                    completion(data, nil)
                } else if retriesLeft > 0 {
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.2) {
                        fetchSegment(part, retriesLeft: retriesLeft - 1, completion: completion)
                    }
                } else {
                    let msg = error?.localizedDescription ?? "Segment HTTP \(code)"
                    completion(nil, msg)
                }
            }
            taskRef = task
            trackDataTask(task)
            task.resume()
        }

        func processBatch(startIndex: Int) {
            if isCancelledOrFinished() {
                handle.closeFile()
                try? FileManager.default.removeItem(at: tempDest)
                return
            }
            guard startIndex < totalParts else {
                handle.closeFile()
                let attrs = try? FileManager.default.attributesOfItem(atPath: tempDest.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                if size < 24_000 {
                    try? FileManager.default.removeItem(at: tempDest)
                    finish(fileURL: nil, errorReason: "Incomplete HLS audio")
                } else {
                    finish(fileURL: tempDest, errorReason: nil)
                }
                return
            }

            let endIndex = min(startIndex + batchSize, totalParts)
            let group = DispatchGroup()
            let batchLock = NSLock()
            var chunkDataByIdx: [Int: Data] = [:]
            var batchError: String?

            for idx in startIndex..<endIndex {
                group.enter()
                fetchSegment(parts[idx], retriesLeft: 1) { [weak self] data, err in
                    guard let self = self else {
                        group.leave()
                        return
                    }
                    batchLock.lock()
                    if let data = data {
                        chunkDataByIdx[idx] = data
                        completedParts += 1
                        let ratio = min(max(Double(completedParts) / Double(totalParts), 0.0), 1.0)
                        batchLock.unlock()
                        if !self.isCancelledOrFinished() {
                            self.onProgress(ratio)
                        }
                    } else {
                        if batchError == nil { batchError = err }
                        batchLock.unlock()
                    }
                    group.leave()
                }
            }

            group.notify(queue: DispatchQueue.global(qos: .userInitiated)) { [weak self] in
                guard let self = self, !self.isCancelledOrFinished() else {
                    handle.closeFile()
                    try? FileManager.default.removeItem(at: tempDest)
                    return
                }
                if let err = batchError {
                    cleanupAndFail(err)
                    return
                }
                for idx in startIndex..<endIndex {
                    guard let chunk = chunkDataByIdx[idx] else {
                        cleanupAndFail("Missing HLS audio chunk")
                        return
                    }
                    handle.write(chunk)
                }
                processBatch(startIndex: endIndex)
            }
        }

        processBatch(startIndex: 0)
    }

    private static func extractQuotedAttr(_ key: String, from line: String) -> String? {
        guard let r = line.range(of: "\(key)=\"") else { return nil }
        let after = line[r.upperBound...]
        guard let end = after.firstIndex(of: "\"") else { return nil }
        let val = String(after[..<end])
        return val.isEmpty ? nil : val
    }

    private static func parseByteRangeHeader(_ spec: String, previousEnd: Int64) -> (header: String, nextEnd: Int64)? {
        let parts = spec.split(separator: "@")
        guard let len = Int64(parts[0]), len > 0 else { return nil }
        let start: Int64
        if parts.count > 1, let explicitStart = Int64(parts[1]), explicitStart >= 0 {
            start = explicitStart
        } else {
            start = previousEnd
        }
        let end = start + len - 1
        return ("bytes=\(start)-\(end)", end + 1)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard !isCancelledOrFinished(), totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0.0), 1.0)
        onProgress(ratio)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(fileURL: nil, errorReason: "HTTP \(http.statusCode)")
            return
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: location.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size >= 24_000 else {
            finish(fileURL: nil, errorReason: "Incomplete audio file")
            return
        }

        let tempDest = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipod_dl_\(UUID().uuidString).mp4")
        do {
            if FileManager.default.fileExists(atPath: tempDest.path) {
                try FileManager.default.removeItem(at: tempDest)
            }
            try FileManager.default.moveItem(at: location, to: tempDest)
            finish(fileURL: tempDest, errorReason: nil)
        } catch {
            finish(fileURL: nil, errorReason: error.localizedDescription)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            finish(fileURL: nil, errorReason: error.localizedDescription)
        } else if !isCancelledOrFinished() {
            finish(fileURL: nil, errorReason: "Incomplete audio transfer")
        }
    }
}

private enum InnerTubeClient {
    case visionOS
    case androidVR
    case ios
    case android
    case iosMusic
    case webRemix
    case web
    case mweb

    var clientName: String {
        switch self {
        case .visionOS:  return "VISIONOS"
        case .androidVR: return "ANDROID_VR"
        case .ios:       return "IOS"
        case .android:   return "ANDROID"
        case .iosMusic:  return "IOS_MUSIC"
        case .webRemix:  return "WEB_REMIX"
        case .web:       return "WEB"
        case .mweb:      return "MWEB"
        }
    }

    var clientId: String {
        switch self {
        case .visionOS:  return "101"
        case .androidVR: return "28"
        case .ios:       return "5"
        case .android:   return "3"
        case .iosMusic:  return "26"
        case .webRemix:  return "67"
        case .web:       return "1"
        case .mweb:      return "2"
        }
    }

    var clientVersion: String {
        switch self {
        case .visionOS:  return "1.02"
        case .androidVR: return "1.65.10"
        case .ios:       return "20.10.4"
        case .android:   return "20.14.43"
        case .iosMusic:  return "7.29.3"
        case .webRemix:  return "1.20260707.12.00"
        case .web:       return "2.20250312.04.00"
        case .mweb:      return "2.20260501.01.00"
        }
    }

    var userAgent: String {
        switch self {
        case .visionOS:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        case .androidVR:
            return "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
        case .ios:
            return "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
        case .android:
            return "com.google.android.youtube/20.14.43 (Linux; U; Android 14) gzip"
        case .iosMusic:
            return "com.google.ios.youtubemusic/7.29.3 (iPhone; U; CPU iPhone OS 12_5_8 like Mac OS X; en_US)"
        case .webRemix, .web:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
        case .mweb:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 12_5_8 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/12.1.2 Mobile/15E148 Safari/604.1"
        }
    }

    var needsVisitorData: Bool {
        switch self {
        case .visionOS, .androidVR, .android:
            return true
        default:
            return false
        }
    }

    func clientContext(visitorData: String?) -> [String: Any] {
        var ctx: [String: Any] = [
            "clientName": clientName,
            "clientVersion": clientVersion,
            "hl": "id",
            "gl": "ID"
        ]
        if let vd = visitorData, !vd.isEmpty {
            ctx["visitorData"] = vd
        }
        switch self {
        case .visionOS:
            ctx["deviceMake"] = "Apple"
            ctx["deviceModel"] = "RealityDevice17,1"
            ctx["osName"] = "visionOS"
            ctx["osVersion"] = "26.5.23O471"
            ctx["platform"] = "DESKTOP"
        case .androidVR:
            ctx["deviceMake"] = "Oculus"
            ctx["deviceModel"] = "Quest 3"
            ctx["osName"] = "Android"
            ctx["osVersion"] = "12L"
            ctx["androidSdkVersion"] = 32
        case .ios:
            ctx["deviceMake"] = "Apple"
            ctx["deviceModel"] = "iPhone16,2"
            ctx["osName"] = "iPhone"
            ctx["osVersion"] = "18.3.2.22D82"
        case .android:
            ctx["osName"] = "Android"
            ctx["osVersion"] = "14"
            ctx["androidSdkVersion"] = 34
        default:
            break
        }
        return ctx
    }
}

final class IPodStreamingLibrary {
    static let shared = IPodStreamingLibrary()
    static let pageSize: Int = 50

    private(set) var allStreamingTracks: [IPodTrack] = []
    private var mainCatalogTracksBeforeSearch: [IPodTrack] = []
    private(set) var isFetchingSongs: Bool = false
    private(set) var lastFetchWasNetworkError: Bool = false
    var onTrackArtworkLoaded: ((String, UIImage) -> Void)?
    var onDownloadStateChanged: ((String, IPodTrackDownloadState) -> Void)?
    var onDownloadCompleted: ((String, Bool, String?) -> Void)?

    private var videoIdByTrackId: [String: String] = [:]
    private var thumbnailURLByTrackId: [String: String] = [:]
    private var resolvedStreamCache: [String: (stream: IPodResolvedStream, resolvedAt: Date)] = [:]
    private let streamCacheLock = NSLock()
    private var activeDownloadStates: [String: Double] = [:]
    private var activeDownloadSessions: [String: StreamAudioDownloadSession] = [:]
    private var activeDownloadExporters: [String: AVAssetExportSession] = [:]
    private let downloadStateLock = NSLock()
    private let downloadedMapDefaultsKey = "ipod_downloaded_streaming_map_v1"
    private let listenHistoryDefaultsKey = "ipod_stream_listen_history_v1"
    private var realArtworkByURL: [String: UIImage] = [:]
    private var realArtworkByVideoId: [String: UIImage] = [:]
    private var hiResArtworkByVideoId: [String: UIImage] = [:]
    private var placeholderCache: [String: UIImage] = [:]
    private var inFlightArtworkVideoIds = Set<String>()
    private lazy var thumbnailSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 7.0
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: cfg)
    }()
    private var visitorData: String?
    private var clientVisitorData: [String: String] = [:]
    private let clientVisitorDataLock = NSLock()
    private var fetchGeneration: Int = 0

    private let songQueries = [
        "lagu indonesia populer official audio",
        "lagu indo hits terbaru official audio",
        "indonesian indie pop official audio",
        "pop hits song official audio",
        "indie music song official audio",
        "acoustic song official audio",
        "electronic music song official audio",
        "rnb soul song official audio",
        "alternative rock song official audio",
        "jazz chill song official audio",
        "lagu galau indonesia official audio",
        "kpop hits official audio",
        "city pop song official audio",
        "folk acoustic song official audio"
    ]
    private var queryIndex: Int = 0

    private struct ListeningHistoryEntry: Codable {
        let videoId: String
        let title: String
        let artist: String
        var playCount: Int
        var lastPlayedAt: TimeInterval
    }

    private init() {}

    func recordStreamingListen(track: IPodTrack) {
        guard track.id.hasPrefix("innertube_"),
              let vid = videoId(for: track), !vid.isEmpty else { return }

        var history = loadListeningHistory()
        let now = Date().timeIntervalSince1970
        if let idx = history.firstIndex(where: { $0.videoId == vid }) {
            history[idx].playCount += 1
            history[idx].lastPlayedAt = now
        } else {
            history.append(ListeningHistoryEntry(
                videoId: vid,
                title: track.title,
                artist: track.artist,
                playCount: 1,
                lastPlayedAt: now
            ))
        }
        if history.count > 40 {
            history.sort { $0.lastPlayedAt > $1.lastPlayedAt }
            history = Array(history.prefix(40))
        }
        saveListeningHistory(history)
    }

    private func topListeningSeeds(maxCount: Int) -> [ListeningHistoryEntry] {
        let history = loadListeningHistory()
        guard !history.isEmpty else { return [] }
        let now = Date().timeIntervalSince1970
        let ranked = history.sorted { lhs, rhs in
            let lhsDays = max(0.0, (now - lhs.lastPlayedAt) / 86400.0)
            let rhsDays = max(0.0, (now - rhs.lastPlayedAt) / 86400.0)
            let lhsScore = Double(lhs.playCount) * 3.0 + max(0.0, 2.5 - lhsDays * 0.25)
            let rhsScore = Double(rhs.playCount) * 3.0 + max(0.0, 2.5 - rhsDays * 0.25)
            return lhsScore > rhsScore
        }
        return Array(ranked.prefix(maxCount))
    }

    private func loadListeningHistory() -> [ListeningHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: listenHistoryDefaultsKey),
              let list = try? JSONDecoder().decode([ListeningHistoryEntry].self, from: data) else {
            return []
        }
        return list
    }

    private func saveListeningHistory(_ list: [ListeningHistoryEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: listenHistoryDefaultsKey)
        }
    }

    private func makeTrack(
        id: String,
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        assetURL: URL?,
        artworkImage: UIImage?
    ) -> IPodTrack {
        return IPodTrack(
            id: id,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            assetURL: assetURL,
            mediaItem: nil,
            artworkImage: artworkImage
        )
    }

    func refreshTracks(completion: @escaping (Bool) -> Void) {
        fetchSongsFromInnerTube(reshuffle: true, completion: completion)
    }

    func searchSongs(query: String, completion: @escaping (Bool) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            refreshTracks(completion: completion)
            return
        }

        isFetchingSongs = true
        lastFetchWasNetworkError = false
        fetchGeneration += 1
        let activeGen = fetchGeneration

        let searchQueries = [
            trimmed,
            "\(trimmed) official audio",
            "\(trimmed) album"
        ]

        let group = DispatchGroup()
        let lock = NSLock()
        var buckets: [[InnerTubeSongEntry]] = Array(repeating: [], count: searchQueries.count)
        var anyHTTP200 = false

        for (i, q) in searchQueries.enumerated() {
            group.enter()
            let clients: [InnerTubeClient] = [.webRemix, .mweb, .iosMusic]
            searchInnerTube(query: q, clients: clients, index: 0, hadHTTP200: false) { entries, gotHTTP200 in
                lock.lock()
                buckets[i] = entries
                if gotHTTP200 { anyHTTP200 = true }
                lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: .global(qos: .userInitiated)) { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(false) }
                return
            }

            var merged: [InnerTubeSongEntry] = []
            var seenVideoIds = Set<String>()
            for bucket in buckets {
                for entry in bucket where !seenVideoIds.contains(entry.videoId) {
                    seenVideoIds.insert(entry.videoId)
                    merged.append(entry)
                }
            }

            let cappedEntries = Array(merged.prefix(Self.pageSize))
            var tracks: [IPodTrack] = []
            var idMap: [String: String] = [:]
            var thumbMap: [String: String] = [:]

            for (idx, entry) in cappedEntries.enumerated() {
                let trackId = "innertube_\(entry.videoId)_\(idx)"
                let initialArt = self.realArtworkByVideoId[entry.videoId] ?? self.placeholderArtwork(seed: entry.videoId)
                let watchURL = URL(string: "https://m.youtube.com/watch?v=\(entry.videoId)")
                let track = self.makeTrack(
                    id: trackId,
                    title: entry.title,
                    artist: entry.artist,
                    album: entry.album,
                    duration: 210,
                    assetURL: watchURL,
                    artworkImage: initialArt
                )
                tracks.append(track)
                idMap[trackId] = entry.videoId
                if let tURL = entry.thumbnailURL {
                    thumbMap[trackId] = tURL
                }
            }

            DispatchQueue.main.async {
                guard activeGen == self.fetchGeneration else {
                    completion(!self.allStreamingTracks.isEmpty)
                    return
                }
                self.isFetchingSongs = false
                self.lastFetchWasNetworkError = tracks.isEmpty && !anyHTTP200
                for (k, v) in idMap { self.videoIdByTrackId[k] = v }
                for (k, v) in thumbMap { self.thumbnailURLByTrackId[k] = v }
                self.allStreamingTracks = tracks
                self.loadLowResThumbnailsAsync(for: self.allStreamingTracks, updateMainCatalog: true)
                completion(!tracks.isEmpty)
            }
        }
    }

    func fetchRecommendations(
        for track: IPodTrack,
        excludeVideoIds: Set<String> = [],
        limit: Int = 25,
        completion: @escaping ([IPodTrack]) -> Void
    ) {
        guard let seedVideoId = videoId(for: track), !seedVideoId.isEmpty else {
            DispatchQueue.main.async { completion([]) }
            return
        }

        var excluded = excludeVideoIds
        excluded.insert(seedVideoId)

        func buildRecTracks(from entries: [InnerTubeSongEntry]) -> [IPodTrack] {
            var unique: [InnerTubeSongEntry] = []
            var seen = excluded
            for e in entries where !seen.contains(e.videoId) {
                seen.insert(e.videoId)
                unique.append(e)
            }
            let shuffledLimited = Array(unique.shuffled().prefix(limit))
            var recTracks: [IPodTrack] = []
            var idMap: [String: String] = [:]
            var thumbMap: [String: String] = [:]

            for (idx, entry) in shuffledLimited.enumerated() {
                let trackId = "innertube_\(entry.videoId)_rec_\(idx)_\(Int.random(in: 100...999))"
                let initialArt = self.realArtworkByVideoId[entry.videoId] ?? self.placeholderArtwork(seed: entry.videoId)
                let watchURL = URL(string: "https://m.youtube.com/watch?v=\(entry.videoId)")
                let recTrack = self.makeTrack(
                    id: trackId,
                    title: entry.title,
                    artist: entry.artist,
                    album: entry.album,
                    duration: 210,
                    assetURL: watchURL,
                    artworkImage: initialArt
                )
                recTracks.append(recTrack)
                idMap[trackId] = entry.videoId
                if let tURL = entry.thumbnailURL {
                    thumbMap[trackId] = tURL
                }
            }

            DispatchQueue.main.async {
                for (k, v) in idMap { self.videoIdByTrackId[k] = v }
                for (k, v) in thumbMap { self.thumbnailURLByTrackId[k] = v }
                self.loadLowResThumbnailsAsync(for: recTracks, updateMainCatalog: false)
                completion(recTracks)
            }
            return recTracks
        }

        // Tier 1: YouTube Music Radio (RDAMVM<videoId>) for genuine genre/mood/type matching
        fetchYouTubeMusicRadioEntries(videoId: seedVideoId) { [weak self] radioEntries in
            guard let self = self else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let filteredRadio = radioEntries.filter { !excluded.contains($0.videoId) }
            if filteredRadio.count >= 5 {
                _ = buildRecTracks(from: filteredRadio)
                return
            }

            // Tier 2: Standard YouTube Up Next (/next)
            self.fetchStandardYouTubeNextEntries(videoId: seedVideoId) { nextEntries in
                var combined = filteredRadio
                var seenIds = Set(combined.map { $0.videoId })
                for e in nextEntries where !excluded.contains(e.videoId) && !seenIds.contains(e.videoId) {
                    seenIds.insert(e.videoId)
                    combined.append(e)
                }
                if combined.count >= 3 {
                    _ = buildRecTracks(from: combined)
                    return
                }

                // Tier 3: Fallback style/artist InnerTube search
                let cleanArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallbackQuery: String
                if !cleanArtist.isEmpty && cleanArtist.lowercased() != "youtube" && cleanArtist.lowercased() != "youtube music" {
                    fallbackQuery = "\(cleanArtist) songs official audio"
                } else {
                    fallbackQuery = "\(track.title) similar song official audio"
                }
                self.searchInnerTube(query: fallbackQuery, clients: [.webRemix, .mweb], index: 0, hadHTTP200: false) { searchEntries, _ in
                    for e in searchEntries where !excluded.contains(e.videoId) && !seenIds.contains(e.videoId) {
                        seenIds.insert(e.videoId)
                        combined.append(e)
                    }
                    _ = buildRecTracks(from: combined)
                }
            }
        }
    }

    private func fetchYouTubeMusicRadioEntries(
        videoId: String,
        completion: @escaping ([InnerTubeSongEntry]) -> Void
    ) {
        guard let endpoint = URL(string: "https://music.youtube.com/youtubei/v1/next?prettyPrint=false") else {
            completion([])
            return
        }
        let client = InnerTubeClient.webRemix
        var ctx = client.clientContext(visitorData: visitorData)
        ctx["originalUrl"] = "https://music.youtube.com/watch?v=\(videoId)&list=RDAMVM\(videoId)"

        let body: [String: Any] = [
            "context": ["client": ctx],
            "videoId": videoId,
            "playlistId": "RDAMVM\(videoId)",
            "isAudioOnly": true
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 9.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self,
                  error == nil,
                  let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                completion([])
                return
            }
            completion(self.parseRadioRecommendations(from: json))
        }.resume()
    }

    private func fetchStandardYouTubeNextEntries(
        videoId: String,
        completion: @escaping ([InnerTubeSongEntry]) -> Void
    ) {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/next?prettyPrint=false") else {
            completion([])
            return
        }
        let client = InnerTubeClient.web
        let body: [String: Any] = [
            "context": ["client": client.clientContext(visitorData: visitorData)],
            "videoId": videoId
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 9.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self,
                  error == nil,
                  let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                completion([])
                return
            }
            completion(self.parseRadioRecommendations(from: json))
        }.resume()
    }

    private func parseRadioRecommendations(from root: Any) -> [InnerTubeSongEntry] {
        var list: [InnerTubeSongEntry] = []
        var seen = Set<String>()

        let rejectedWords = [
            "playlist", "episode", "podcast", "ep.", "ep ", "part ", "vol.", "chapter",
            "mix", "compilation", "full album", "hour", "24/7", "radio", "live", "session", "interview"
        ]

        func isPureSongTitle(_ title: String, _ artist: String) -> Bool {
            let combined = "\(title) \(artist)".lowercased()
            if rejectedWords.contains(where: { combined.contains($0) }) {
                return false
            }
            return title.count <= 75
        }

        func traverse(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let panelVideo = dict["playlistPanelVideoRenderer"] as? [String: Any] {
                    if let vid = panelVideo["videoId"] as? String, !vid.isEmpty, !seen.contains(vid),
                       let titleObj = panelVideo["title"],
                       let title = extractText(from: titleObj) {
                        let bylineObj = panelVideo["longBylineText"] ?? panelVideo["shortBylineText"] ?? ""
                        let rawArtist = extractText(from: bylineObj)
                        let artist = cleanArtistName(from: rawArtist)
                        if !title.isEmpty && isPureSongTitle(title, artist) {
                            let thumb = extractThumbnailURL(from: panelVideo)
                            seen.insert(vid)
                            list.append(InnerTubeSongEntry(videoId: vid, title: title, artist: artist, album: "Radio", thumbnailURL: thumb))
                        }
                    }
                } else if let compact = dict["compactVideoRenderer"] as? [String: Any] {
                    if let vid = compact["videoId"] as? String, !vid.isEmpty, !seen.contains(vid),
                       let titleObj = compact["title"],
                       let title = extractText(from: titleObj) {
                        let bylineObj = compact["shortBylineText"] ?? compact["longBylineText"] ?? ""
                        let rawArtist = extractText(from: bylineObj)
                        let artist = cleanArtistName(from: rawArtist)
                        if !title.isEmpty && isPureSongTitle(title, artist) {
                            let thumb = extractThumbnailURL(from: compact)
                            seen.insert(vid)
                            list.append(InnerTubeSongEntry(videoId: vid, title: title, artist: artist, album: "Radio", thumbnailURL: thumb))
                        }
                    }
                } else if let musicItem = dict["musicResponsiveListItemRenderer"] as? [String: Any] {
                    if let vid = extractVideoId(from: musicItem, allowPlaylist: true), !seen.contains(vid) {
                        let texts = extractFlexColumns(from: musicItem)
                        let title = texts.first ?? ""
                        let rawSubtitle = texts.dropFirst().first ?? ""
                        if !isNonSongSubtitle(rawSubtitle) {
                            let artist = cleanArtistName(from: rawSubtitle)
                            let album = texts.dropFirst(2).first ?? "Radio"
                            let thumb = extractThumbnailURL(from: musicItem)
                            if !title.isEmpty && isPureSongTitle(title, artist) {
                                seen.insert(vid)
                                list.append(InnerTubeSongEntry(videoId: vid, title: title, artist: artist, album: album, thumbnailURL: thumb))
                            }
                        }
                    }
                }

                for value in dict.values {
                    traverse(value)
                }
            } else if let array = node as? [Any] {
                for item in array {
                    traverse(item)
                }
            }
        }

        traverse(root)
        return list
    }

    func invalidateCachedURL(for track: IPodTrack) {
        streamCacheLock.lock()
        resolvedStreamCache.removeValue(forKey: track.id)
        streamCacheLock.unlock()
    }

    func videoId(forTrackId trackId: String) -> String? {
        return videoIdByTrackId[trackId]
    }

    func videoId(for track: IPodTrack) -> String? {
        if let mapped = videoIdByTrackId[track.id], !mapped.isEmpty {
            return mapped
        }
        if let url = track.assetURL,
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           !v.isEmpty {
            return v
        }
        return nil
    }

    func fetchInnerTubeLyrics(forVideoId videoId: String, completion: @escaping ([(time: TimeInterval?, text: String)]?, Bool) -> Void) {
        guard !videoId.isEmpty,
              let nextURL = URL(string: "https://music.youtube.com/youtubei/v1/next?prettyPrint=false") else {
            completion(nil, false)
            return
        }

        let client = InnerTubeClient.webRemix
        var clientCtx = client.clientContext(visitorData: visitorData)
        clientCtx["originalUrl"] = "https://music.youtube.com/watch?v=\(videoId)"
        let nextBody: [String: Any] = [
            "context": ["client": clientCtx],
            "videoId": videoId
        ]

        var nextReq = URLRequest(url: nextURL)
        nextReq.httpMethod = "POST"
        nextReq.timeoutInterval = 8.0
        nextReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        nextReq.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        nextReq.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        nextReq.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        nextReq.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        nextReq.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        nextReq.httpBody = try? JSONSerialization.data(withJSONObject: nextBody)

        URLSession.shared.dataTask(with: nextReq) { [weak self] data, response, error in
            guard let self = self else {
                completion(nil, false)
                return
            }

            if error == nil,
               let http = response as? HTTPURLResponse,
               http.statusCode == 200,
               let data = data,
               let json = try? JSONSerialization.jsonObject(with: data),
               let lyricsBrowseId = self.findLyricsBrowseId(in: json) {
                self.fetchYouTubeMusicBrowseLyrics(browseId: lyricsBrowseId, client: client) { lines, isSynced in
                    if let lines = lines, !lines.isEmpty {
                        completion(lines, isSynced)
                    } else {
                        self.fetchYouTubeCaptionLyrics(videoId: videoId, completion: completion)
                    }
                }
                return
            }

            self.fetchYouTubeCaptionLyrics(videoId: videoId, completion: completion)
        }.resume()
    }

    private func findLyricsBrowseId(in root: Any) -> String? {
        if let dict = root as? [String: Any] {
            if let browseId = dict["browseId"] as? String, browseId.hasPrefix("MPLYt_") {
                return browseId
            }
            for (_, val) in dict {
                if let found = findLyricsBrowseId(in: val) {
                    return found
                }
            }
        } else if let arr = root as? [Any] {
            for item in arr {
                if let found = findLyricsBrowseId(in: item) {
                    return found
                }
            }
        }
        return nil
    }

    private func fetchYouTubeMusicBrowseLyrics(
        browseId: String,
        client: InnerTubeClient,
        completion: @escaping ([(time: TimeInterval?, text: String)]?, Bool) -> Void
    ) {
        guard let browseURL = URL(string: "https://music.youtube.com/youtubei/v1/browse?prettyPrint=false") else {
            completion(nil, false)
            return
        }

        let body: [String: Any] = [
            "context": ["client": client.clientContext(visitorData: visitorData)],
            "browseId": browseId
        ]
        var req = URLRequest(url: browseURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 8.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self,
                  error == nil,
                  let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                completion(nil, false)
                return
            }

            if let timed = self.extractTimedLyrics(from: json), !timed.isEmpty {
                completion(timed, true)
                return
            }
            if let plain = self.extractPlainDescriptionLyrics(from: json), !plain.isEmpty {
                completion(plain, false)
                return
            }
            completion(nil, false)
        }.resume()
    }

    private func extractTimedLyrics(from root: Any) -> [(time: TimeInterval?, text: String)]? {
        if let dict = root as? [String: Any] {
            if let model = dict["timedLyricsModel"] as? [String: Any],
               let lyricsData = model["lyricsData"] as? [[String: Any]] {
                var parsed: [(time: TimeInterval?, text: String)] = []
                for entry in lyricsData {
                    guard let line = (entry["lyricLine"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !line.isEmpty else { continue }
                    let cueRange = entry["cueRange"] as? [String: Any]
                    let startMsStr = cueRange?["startTimeMilliseconds"] as? String
                    let startMsNum = cueRange?["startTimeMilliseconds"] as? NSNumber
                    let startMs = startMsStr.flatMap(Double.init) ?? startMsNum?.doubleValue
                    let timeSec = startMs.map { $0 / 1000.0 }
                    parsed.append((time: timeSec, text: line))
                }
                if !parsed.isEmpty { return parsed }
            }
            for (_, val) in dict {
                if let found = extractTimedLyrics(from: val) { return found }
            }
        } else if let arr = root as? [Any] {
            for item in arr {
                if let found = extractTimedLyrics(from: item) { return found }
            }
        }
        return nil
    }

    private func extractPlainDescriptionLyrics(from root: Any) -> [(time: TimeInterval?, text: String)]? {
        if let dict = root as? [String: Any] {
            if let shelf = dict["musicDescriptionShelfRenderer"] as? [String: Any],
               let descNode = shelf["description"],
               let descText = extractText(from: descNode) {
                let noneTime: TimeInterval? = nil
                let lines = descText.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .map { (time: noneTime, text: $0) }
                if !lines.isEmpty { return lines }
            }
            for (_, val) in dict {
                if let found = extractPlainDescriptionLyrics(from: val) { return found }
            }
        } else if let arr = root as? [Any] {
            for item in arr {
                if let found = extractPlainDescriptionLyrics(from: item) { return found }
            }
        }
        return nil
    }

    private func fetchYouTubeCaptionLyrics(
        videoId: String,
        completion: @escaping ([(time: TimeInterval?, text: String)]?, Bool) -> Void
    ) {
        guard let playerURL = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            completion(nil, false)
            return
        }
        let client = InnerTubeClient.web
        let body: [String: Any] = [
            "context": ["client": client.clientContext(visitorData: visitorData)],
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]
        var req = URLRequest(url: playerURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 8.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: req) { data, response, error in
            guard error == nil,
                  let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let captions = json["captions"] as? [String: Any],
                  let renderer = captions["playerCaptionsTracklistRenderer"] as? [String: Any],
                  let tracks = renderer["captionTracks"] as? [[String: Any]],
                  !tracks.isEmpty else {
                completion(nil, false)
                return
            }

            // Prefer human-authored lyrics/captions over auto-generated ASR
            let preferred = tracks.first(where: { ($0["kind"] as? String) != "asr" && (($0["languageCode"] as? String) == "id" || ($0["languageCode"] as? String) == "en") })
                ?? tracks.first(where: { ($0["kind"] as? String) != "asr" })
                ?? tracks.first

            guard var baseUrlStr = preferred?["baseUrl"] as? String, !baseUrlStr.isEmpty else {
                completion(nil, false)
                return
            }
            if !baseUrlStr.contains("fmt=json3") {
                baseUrlStr += baseUrlStr.contains("?") ? "&fmt=json3" : "?fmt=json3"
            }
            guard let captionURL = URL(string: baseUrlStr) else {
                completion(nil, false)
                return
            }

            var capReq = URLRequest(url: captionURL)
            capReq.timeoutInterval = 8.0
            capReq.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: capReq) { cData, cResp, cErr in
                guard cErr == nil,
                      let cHttp = cResp as? HTTPURLResponse,
                      cHttp.statusCode == 200,
                      let cData = cData,
                      let cJson = try? JSONSerialization.jsonObject(with: cData) as? [String: Any],
                      let events = cJson["events"] as? [[String: Any]] else {
                    completion(nil, false)
                    return
                }

                var result: [(time: TimeInterval?, text: String)] = []
                for ev in events {
                    guard let startMs = ev["tStartMs"] as? Double,
                          let segs = ev["segs"] as? [[String: Any]] else { continue }
                    let rawText = segs.compactMap { $0["utf8"] as? String }
                        .joined()
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !rawText.isEmpty, rawText != "[Music]", rawText != "♪" else { continue }
                    result.append((time: startMs / 1000.0, text: rawText))
                }
                completion(result.isEmpty ? nil : result, !result.isEmpty)
            }.resume()
        }.resume()
    }

    func ensureTrackInCatalog(_ track: IPodTrack, preferredIndex: Int) -> Int {
        let targetVid = videoId(for: track)
        if let existingIdx = allStreamingTracks.firstIndex(where: {
            $0.id == track.id || (targetVid != nil && videoId(for: $0) == targetVid)
        }) {
            if let vid = targetVid, let realArt = realArtworkByVideoId[vid] {
                replaceTrackArtwork(at: existingIdx, expectedId: allStreamingTracks[existingIdx].id, image: realArt)
            } else if let art = track.artworkImage, track.id == allStreamingTracks[existingIdx].id {
                replaceTrackArtwork(at: existingIdx, expectedId: allStreamingTracks[existingIdx].id, image: art)
            }
            return existingIdx
        }

        let maxPageCap = Self.pageSize
        let clampedTarget = allStreamingTracks.count >= maxPageCap ? maxPageCap - 1 : allStreamingTracks.count
        let insertIdx = min(max(0, preferredIndex), clampedTarget)
        let resolvedTrack: IPodTrack
        if let vid = targetVid, let realArt = realArtworkByVideoId[vid] {
            resolvedTrack = makeTrack(
                id: track.id,
                title: track.title,
                artist: track.artist,
                album: track.album,
                duration: track.duration,
                assetURL: track.assetURL,
                artworkImage: realArt
            )
        } else {
            resolvedTrack = track
        }

        allStreamingTracks.insert(resolvedTrack, at: insertIdx)
        if allStreamingTracks.count > maxPageCap {
            allStreamingTracks.removeLast()
        }
        if let vid = targetVid, !vid.isEmpty {
            videoIdByTrackId[resolvedTrack.id] = vid
        }
        if targetVid.flatMap({ realArtworkByVideoId[$0] }) == nil {
            ensureArtworkLoaded(for: resolvedTrack)
        }
        return insertIdx
    }

    func tracksPage(pageIndex: Int) -> (tracks: [IPodTrack], currentPage: Int, totalPages: Int, hasNextPage: Bool) {
        let total = allStreamingTracks.count
        guard total > 0 else {
            return ([], 0, 1, false)
        }
        let totalPages = max(1, Int(ceil(Double(total) / Double(Self.pageSize))))
        let safePage = min(max(0, pageIndex), totalPages - 1)
        let start = safePage * Self.pageSize
        let end = min(start + Self.pageSize, total)
        let slice = Array(allStreamingTracks[start..<end])
        return (slice, safePage, totalPages, safePage + 1 < totalPages)
    }

    @discardableResult
    func removeStreamingTrack(_ track: IPodTrack) -> Bool {
        let targetVid = videoId(for: track)
        func matches(_ item: IPodTrack) -> Bool {
            if item.id == track.id { return true }
            if let tv = targetVid, !tv.isEmpty, videoId(for: item) == tv { return true }
            return false
        }

        let oldCount = allStreamingTracks.count
        let oldMainCount = mainCatalogTracksBeforeSearch.count
        allStreamingTracks.removeAll { matches($0) }
        mainCatalogTracksBeforeSearch.removeAll { matches($0) }
        streamCacheLock.lock()
        resolvedStreamCache.removeValue(forKey: track.id)
        streamCacheLock.unlock()
        return allStreamingTracks.count != oldCount || mainCatalogTracksBeforeSearch.count != oldMainCount
    }

    func buildRelatedQueue(startingWith selectedTrack: IPodTrack, in pool: [IPodTrack]) -> [IPodTrack] {
        let source = pool.isEmpty ? allStreamingTracks : pool
        guard !source.isEmpty else { return [selectedTrack] }

        let others = source.filter { $0.id != selectedTrack.id }
        let selectedTokens = Set(
            (selectedTrack.title + " " + selectedTrack.artist + " " + selectedTrack.album)
                .lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 }
        )

        let scored = others.map { candidate -> (track: IPodTrack, score: Int, jitter: Int) in
            var score = 0
            if candidate.artist.caseInsensitiveCompare(selectedTrack.artist) == .orderedSame {
                score += 10
            }
            if candidate.album.caseInsensitiveCompare(selectedTrack.album) == .orderedSame {
                score += 6
            }
            let candTokens = Set(
                (candidate.title + " " + candidate.artist + " " + candidate.album)
                    .lowercased()
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { $0.count >= 3 }
            )
            let overlap = selectedTokens.intersection(candTokens).count
            score += overlap * 3
            return (candidate, score, Int.random(in: 0...4))
        }

        let ordered = scored.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.jitter < $1.jitter
        }.map { $0.track }

        return [selectedTrack] + ordered
    }

    private struct PlayerAttempt {
        let client: InnerTubeClient
        let refreshVisitorData: Bool
        let omitVisitorData: Bool
    }

    private func fetchFreshVisitorData(for client: InnerTubeClient, completion: @escaping (String?) -> Void) {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false") else {
            completion(nil)
            return
        }
        let payload: [String: Any] = [
            "context": [
                "client": client.clientContext(visitorData: nil)
            ]
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 4.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        URLSession.shared.dataTask(with: request) { data, response, error in
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error == nil, httpCode == 200,
               let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let respCtx = json["responseContext"] as? [String: Any],
               let vd = respCtx["visitorData"] as? String, !vd.isEmpty {
                completion(vd)
                return
            }
            completion(nil)
        }.resume()
    }

    private func buildPlayerAttempts(preferAlternateClient: Bool) -> [PlayerAttempt] {
        if preferAlternateClient {
            return [
                PlayerAttempt(client: .androidVR, refreshVisitorData: true, omitVisitorData: false),
                PlayerAttempt(client: .androidVR, refreshVisitorData: true, omitVisitorData: false),
                PlayerAttempt(client: .visionOS, refreshVisitorData: true, omitVisitorData: false),
                PlayerAttempt(client: .ios, refreshVisitorData: false, omitVisitorData: true),
                PlayerAttempt(client: .android, refreshVisitorData: true, omitVisitorData: false),
                PlayerAttempt(client: .android, refreshVisitorData: false, omitVisitorData: true),
                PlayerAttempt(client: .iosMusic, refreshVisitorData: false, omitVisitorData: true)
            ]
        }
        return [
            PlayerAttempt(client: .visionOS, refreshVisitorData: false, omitVisitorData: false),
            PlayerAttempt(client: .visionOS, refreshVisitorData: true, omitVisitorData: false),
            PlayerAttempt(client: .androidVR, refreshVisitorData: true, omitVisitorData: false),
            PlayerAttempt(client: .androidVR, refreshVisitorData: true, omitVisitorData: false),
            PlayerAttempt(client: .ios, refreshVisitorData: false, omitVisitorData: true),
            PlayerAttempt(client: .android, refreshVisitorData: true, omitVisitorData: false),
            PlayerAttempt(client: .android, refreshVisitorData: false, omitVisitorData: true),
            PlayerAttempt(client: .iosMusic, refreshVisitorData: false, omitVisitorData: true)
        ]
    }

    private static func isStreamURLFresh(_ url: URL, resolvedAt: Date, maxAge: TimeInterval = 2700) -> Bool {
        let now = Date().timeIntervalSince1970
        if Date().timeIntervalSince(resolvedAt) >= maxAge {
            return false
        }
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let expireItem = components.queryItems?.first(where: { $0.name == "expire" }),
           let expireVal = expireItem.value.flatMap({ Double($0) }),
           expireVal - now < 240 {
            return false
        }
        return true
    }

    func resolvePlayableAudio(for track: IPodTrack, forceRefresh: Bool = false, preferAlternateClient: Bool = false, completion: @escaping (IPodStreamResolutionResult) -> Void) {
        if !forceRefresh && !preferAlternateClient {
            streamCacheLock.lock()
            let cachedEntry = resolvedStreamCache[track.id]
            streamCacheLock.unlock()
            if let entry = cachedEntry,
               entry.stream.hasFullLengthStream,
               Self.isStreamURLFresh(entry.stream.url, resolvedAt: entry.resolvedAt) {
                completion(.playable(entry.stream))
                return
            }
        }

        guard let videoId = videoIdByTrackId[track.id], !videoId.isEmpty else {
            completion(.failed(reason: "Missing InnerTube video ID"))
            return
        }

        if forceRefresh {
            clientVisitorDataLock.lock()
            clientVisitorData.removeAll()
            clientVisitorDataLock.unlock()
        }

        let attempts = buildPlayerAttempts(preferAlternateClient: preferAlternateClient)
        resolvePlayerStream(
            videoId: videoId,
            attempts: attempts,
            index: 0,
            preferHighQuality: false,
            fallbackAdaptiveStream: nil,
            lastErrorReason: "No Direct Audio URL"
        ) { [weak self] result in
            switch result {
            case .playable(let stream):
                if stream.hasFullLengthStream, let self = self {
                    self.streamCacheLock.lock()
                    self.resolvedStreamCache[track.id] = (stream: stream, resolvedAt: Date())
                    self.streamCacheLock.unlock()
                }
                DispatchQueue.main.async { completion(.playable(stream)) }

            case .failed(let playerReason):
                self?.resolveFromMobileWatchPage(videoId: videoId) { watchResult in
                    switch watchResult {
                    case .playable(let wStream):
                        if wStream.hasFullLengthStream, let self = self {
                            self.streamCacheLock.lock()
                            self.resolvedStreamCache[track.id] = (stream: wStream, resolvedAt: Date())
                            self.streamCacheLock.unlock()
                        }
                        DispatchQueue.main.async { completion(.playable(wStream)) }
                    case .failed(let watchReason):
                        DispatchQueue.main.async {
                            completion(.failed(reason: "\(playerReason) | \(watchReason)"))
                        }
                    }
                }
            }
        }
    }

    private func resolveDownloadAudio(for track: IPodTrack, preferAlternateClient: Bool, completion: @escaping (IPodStreamResolutionResult) -> Void) {
        guard let videoId = videoIdByTrackId[track.id], !videoId.isEmpty else {
            completion(.failed(reason: "Missing InnerTube video ID"))
            return
        }

        let attempts = buildPlayerAttempts(preferAlternateClient: preferAlternateClient)
        resolvePlayerStream(
            videoId: videoId,
            attempts: attempts,
            index: 0,
            preferHighQuality: true,
            fallbackAdaptiveStream: nil,
            lastErrorReason: "No High Quality Audio URL"
        ) { [weak self] result in
            switch result {
            case .playable(let stream):
                DispatchQueue.main.async { completion(.playable(stream)) }
            case .failed(let playerReason):
                self?.resolveFromMobileWatchPage(videoId: videoId) { watchResult in
                    DispatchQueue.main.async {
                        switch watchResult {
                        case .playable:
                            completion(watchResult)
                        case .failed(let watchReason):
                            completion(.failed(reason: "\(playerReason) | \(watchReason)"))
                        }
                    }
                }
            }
        }
    }

    private struct InnerTubeSongEntry {
        let videoId: String
        let title: String
        let artist: String
        let album: String
        let thumbnailURL: String?
    }

    private func fetchSongsFromInnerTube(reshuffle: Bool, completion: @escaping (Bool) -> Void) {
        isFetchingSongs = true
        lastFetchWasNetworkError = false
        fetchGeneration += 1
        let activeGen = fetchGeneration

        let seeds = topListeningSeeds(maxCount: 3)

        // Pick 5 distinct queries rotating through the pool for discovery / non-priority variety
        var selectedQueries: [String] = []
        let batchCount = min(5, songQueries.count)
        for offset in 0..<batchCount {
            let idx = (queryIndex + offset) % songQueries.count
            selectedQueries.append(songQueries[idx])
        }
        queryIndex = (queryIndex + 3) % songQueries.count
        selectedQueries.shuffle()

        let group = DispatchGroup()
        let lock = NSLock()
        var priorityEntries: [InnerTubeSongEntry] = []
        var discoveryEntries: [InnerTubeSongEntry] = []
        var anyHTTP200 = false

        if !seeds.isEmpty {
            let seedVideoIds = Set(seeds.map { $0.videoId })
            for seed in seeds {
                group.enter()
                fetchYouTubeMusicRadioEntries(videoId: seed.videoId) { [weak self] radioEntries in
                    guard let self = self else {
                        group.leave()
                        return
                    }
                    let filtered = radioEntries.filter { !seedVideoIds.contains($0.videoId) }
                    if filtered.count >= 4 {
                        lock.lock()
                        anyHTTP200 = true
                        priorityEntries.append(contentsOf: filtered)
                        lock.unlock()
                        group.leave()
                        return
                    }
                    self.fetchStandardYouTubeNextEntries(videoId: seed.videoId) { nextEntries in
                        var combined = filtered
                        var seen = Set(combined.map { $0.videoId })
                        for e in nextEntries where !seedVideoIds.contains(e.videoId) && !seen.contains(e.videoId) {
                            seen.insert(e.videoId)
                            combined.append(e)
                        }
                        if combined.count >= 3 {
                            lock.lock()
                            anyHTTP200 = true
                            priorityEntries.append(contentsOf: combined)
                            lock.unlock()
                            group.leave()
                            return
                        }
                        let cleanArtist = seed.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                        let fallbackQuery = (!cleanArtist.isEmpty && cleanArtist.lowercased() != "youtube")
                            ? "\(cleanArtist) songs official audio"
                            : "\(seed.title) similar song official audio"
                        self.searchInnerTube(query: fallbackQuery, clients: [.webRemix, .mweb], index: 0, hadHTTP200: false) { searchEntries, got200 in
                            lock.lock()
                            if got200 { anyHTTP200 = true }
                            for e in searchEntries where !seedVideoIds.contains(e.videoId) && !seen.contains(e.videoId) {
                                seen.insert(e.videoId)
                                combined.append(e)
                            }
                            priorityEntries.append(contentsOf: combined)
                            lock.unlock()
                            group.leave()
                        }
                    }
                }
            }
        }

        group.enter()
        collectSongsBatch(queries: selectedQueries, targetCount: seeds.isEmpty ? Self.pageSize : 35) { entries, gotHTTP200 in
            lock.lock()
            if gotHTTP200 { anyHTTP200 = true }
            discoveryEntries = entries
            lock.unlock()
            group.leave()
        }

        group.notify(queue: .global(qos: .userInitiated)) { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(false) }
                return
            }

            var cappedEntries: [InnerTubeSongEntry] = []
            var seenVideoIds = Set<String>()

            if !priorityEntries.isEmpty {
                let targetVarietyCount = 20
                let targetPriorityCount = Self.pageSize - targetVarietyCount

                let shuffledPriority = priorityEntries.shuffled()
                var pickedPriority: [InnerTubeSongEntry] = []
                for entry in shuffledPriority where !seenVideoIds.contains(entry.videoId) {
                    seenVideoIds.insert(entry.videoId)
                    pickedPriority.append(entry)
                    if pickedPriority.count >= targetPriorityCount { break }
                }

                let seedArtists = Set(seeds.map { $0.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
                let nonSeedDiscovery = discoveryEntries.filter {
                    !seenVideoIds.contains($0.videoId) && !seedArtists.contains($0.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                }.shuffled()
                let remainingDiscovery = discoveryEntries.filter { !seenVideoIds.contains($0.videoId) }.shuffled()

                var pickedVariety: [InnerTubeSongEntry] = []
                for entry in (nonSeedDiscovery + remainingDiscovery) where !seenVideoIds.contains(entry.videoId) {
                    seenVideoIds.insert(entry.videoId)
                    pickedVariety.append(entry)
                    if pickedVariety.count >= targetVarietyCount { break }
                }

                cappedEntries = pickedPriority + pickedVariety
                if cappedEntries.count < Self.pageSize {
                    for entry in (shuffledPriority + remainingDiscovery) where !seenVideoIds.contains(entry.videoId) {
                        seenVideoIds.insert(entry.videoId)
                        cappedEntries.append(entry)
                        if cappedEntries.count >= Self.pageSize { break }
                    }
                }
            } else {
                for entry in discoveryEntries.shuffled() where !seenVideoIds.contains(entry.videoId) {
                    seenVideoIds.insert(entry.videoId)
                    cappedEntries.append(entry)
                    if cappedEntries.count >= Self.pageSize { break }
                }
            }

            var tracks: [IPodTrack] = []
            var idMap: [String: String] = [:]
            var thumbMap: [String: String] = [:]

            for (idx, entry) in cappedEntries.enumerated() {
                let trackId = "innertube_\(entry.videoId)_\(idx)"
                let initialArt = self.realArtworkByVideoId[entry.videoId] ?? self.placeholderArtwork(seed: entry.videoId)
                let watchURL = URL(string: "https://m.youtube.com/watch?v=\(entry.videoId)")
                let track = self.makeTrack(
                    id: trackId,
                    title: entry.title,
                    artist: entry.artist,
                    album: entry.album,
                    duration: 210,
                    assetURL: watchURL,
                    artworkImage: initialArt
                )
                tracks.append(track)
                idMap[trackId] = entry.videoId
                if let tURL = entry.thumbnailURL {
                    thumbMap[trackId] = tURL
                }
            }

            DispatchQueue.main.async {
                guard activeGen == self.fetchGeneration else {
                    completion(!self.allStreamingTracks.isEmpty)
                    return
                }
                self.isFetchingSongs = false
                self.lastFetchWasNetworkError = tracks.isEmpty && !anyHTTP200
                for (k, v) in idMap { self.videoIdByTrackId[k] = v }
                for (k, v) in thumbMap { self.thumbnailURLByTrackId[k] = v }
                self.mainCatalogTracksBeforeSearch = tracks
                self.allStreamingTracks = tracks
                self.loadLowResThumbnailsAsync(for: self.allStreamingTracks, updateMainCatalog: true)
                completion(!tracks.isEmpty)
            }
        }
    }

    @discardableResult
    func restoreMainCatalogAfterSearch() -> Bool {
        guard !mainCatalogTracksBeforeSearch.isEmpty else { return false }
        allStreamingTracks = mainCatalogTracksBeforeSearch
        loadLowResThumbnailsAsync(for: allStreamingTracks, updateMainCatalog: true)
        return true
    }

    private func collectSongsBatch(
        queries: [String],
        targetCount: Int,
        completion: @escaping ([InnerTubeSongEntry], Bool) -> Void
    ) {
        let group = DispatchGroup()
        let lock = NSLock()
        var merged: [InnerTubeSongEntry] = []
        var seenVideoIds = Set<String>()
        var anyHTTP200 = false

        for q in queries {
            group.enter()
            let clients: [InnerTubeClient] = [.webRemix, .mweb, .iosMusic]
            searchInnerTube(query: q, clients: clients, index: 0, hadHTTP200: false) { entries, gotHTTP200 in
                lock.lock()
                if gotHTTP200 { anyHTTP200 = true }
                for entry in entries where !seenVideoIds.contains(entry.videoId) {
                    seenVideoIds.insert(entry.videoId)
                    merged.append(entry)
                }
                lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: .global(qos: .userInitiated)) {
            if merged.count >= targetCount || (!anyHTTP200 && merged.isEmpty) {
                completion(merged, anyHTTP200)
                return
            }
            // Top-up wave if initial 5 queries returned fewer than 50 after filtering
            let extraQueries = self.songQueries.filter { !queries.contains($0) }.shuffled().prefix(3)
            if extraQueries.isEmpty {
                completion(merged, anyHTTP200)
                return
            }
            let topUpGroup = DispatchGroup()
            for q in extraQueries {
                topUpGroup.enter()
                self.searchInnerTube(query: q, clients: [.webRemix, .mweb], index: 0, hadHTTP200: false) { entries, gotHTTP200 in
                    lock.lock()
                    if gotHTTP200 { anyHTTP200 = true }
                    for entry in entries where !seenVideoIds.contains(entry.videoId) {
                        seenVideoIds.insert(entry.videoId)
                        merged.append(entry)
                    }
                    lock.unlock()
                    topUpGroup.leave()
                }
            }
            topUpGroup.notify(queue: .global(qos: .userInitiated)) {
                completion(merged, anyHTTP200)
            }
        }
    }

    private func searchInnerTube(
        query: String,
        clients: [InnerTubeClient],
        index: Int,
        hadHTTP200: Bool,
        completion: @escaping ([InnerTubeSongEntry], Bool) -> Void
    ) {
        guard clients.indices.contains(index) else {
            completion([], hadHTTP200)
            return
        }
        let client = clients[index]
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false") else {
            completion([], hadHTTP200)
            return
        }

        let body: [String: Any] = [
            "context": [
                "client": client.clientContext(visitorData: visitorData)
            ],
            "query": query
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 8.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let nextHadHTTP200 = hadHTTP200 || (error == nil && httpCode == 200)

            guard let data = data,
                  error == nil,
                  httpCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                self.searchInnerTube(query: query, clients: clients, index: index + 1, hadHTTP200: nextHadHTTP200, completion: completion)
                return
            }

            if let respCtx = json["responseContext"] as? [String: Any],
               let vd = respCtx["visitorData"] as? String, !vd.isEmpty {
                self.visitorData = vd
            }

            let parsed = self.parseSongsFromSearchJSON(json)
            if !parsed.isEmpty {
                completion(parsed, true)
            } else {
                self.searchInnerTube(query: query, clients: clients, index: index + 1, hadHTTP200: true, completion: completion)
            }
        }.resume()
    }

    private func parseSongsFromSearchJSON(_ root: Any) -> [InnerTubeSongEntry] {
        var list: [InnerTubeSongEntry] = []
        var seen = Set<String>()

        let rejectedWords = [
            "playlist", "episode", "podcast", "ep.", "ep ", "part ", "vol.", "chapter",
            "mix", "compilation", "full album", "hour", "24/7", "radio", "live", "session", "interview"
        ]

        func isPureSongTitle(_ title: String, _ artist: String) -> Bool {
            let combined = "\(title) \(artist)".lowercased()
            if rejectedWords.contains(where: { combined.contains($0) }) {
                return false
            }
            return title.count <= 75
        }

        func traverse(_ node: Any) {
            if let dict = node as? [String: Any] {
                if dict["playlistId"] != nil
                    || dict["musicPlaylistRenderer"] != nil
                    || dict["playlistRenderer"] != nil
                    || dict["playlistPanelRenderer"] != nil {
                    return
                }

                if let musicItem = dict["musicResponsiveListItemRenderer"] as? [String: Any] {
                    if let vid = extractVideoId(from: musicItem, allowPlaylist: false), !seen.contains(vid) {
                        let texts = extractFlexColumns(from: musicItem)
                        let title = texts.first ?? ""
                        let rawSubtitle = texts.dropFirst().first ?? ""
                        if isNonSongSubtitle(rawSubtitle) {
                            return
                        }
                        let artist = cleanArtistName(from: rawSubtitle)
                        let album = texts.dropFirst(2).first ?? "Single"
                        let thumb = extractThumbnailURL(from: musicItem)
                        if !title.isEmpty && isPureSongTitle(title, artist) {
                            seen.insert(vid)
                            list.append(InnerTubeSongEntry(videoId: vid, title: title, artist: artist, album: album, thumbnailURL: thumb))
                        }
                    }
                } else if let vid = dict["videoId"] as? String, !vid.isEmpty, !seen.contains(vid) {
                    if let titleObj = dict["title"] as? [String: Any],
                       let title = extractText(from: titleObj) {
                        let rawArtist = extractText(from: dict["shortBylineText"] ?? dict["longBylineText"] ?? "")
                        let artist = cleanArtistName(from: rawArtist)
                        if isPureSongTitle(title, artist) {
                            let thumb = extractThumbnailURL(from: dict)
                            seen.insert(vid)
                            list.append(InnerTubeSongEntry(videoId: vid, title: title, artist: artist, album: "Single", thumbnailURL: thumb))
                        }
                    }
                }

                for value in dict.values {
                    traverse(value)
                }
            } else if let array = node as? [Any] {
                for item in array {
                    traverse(item)
                }
            }
        }

        traverse(root)
        return list
    }

    private func extractVideoId(from renderer: [String: Any], allowPlaylist: Bool) -> String? {
        if let nav = renderer["navigationEndpoint"] as? [String: Any],
           let watch = nav["watchEndpoint"] as? [String: Any],
           (allowPlaylist || watch["playlistId"] == nil),
           let vid = watch["videoId"] as? String {
            return vid
        }
        if let overlay = renderer["overlay"] as? [String: Any],
           let thumbOverlay = overlay["musicItemThumbnailOverlayRenderer"] as? [String: Any],
           let content = thumbOverlay["content"] as? [String: Any],
           let playBtn = content["musicPlayButtonRenderer"] as? [String: Any],
           let ep = playBtn["playNavigationEndpoint"] as? [String: Any],
           let watch = ep["watchEndpoint"] as? [String: Any],
           (allowPlaylist || watch["playlistId"] == nil),
           let vid = watch["videoId"] as? String {
            return vid
        }
        return nil
    }

    private func extractFlexColumns(from renderer: [String: Any]) -> [String] {
        var result: [String] = []
        if let cols = renderer["flexColumns"] as? [[String: Any]] {
            for col in cols {
                if let flex = col["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
                   let textObj = flex["text"],
                   let str = extractText(from: textObj),
                   !str.isEmpty {
                    result.append(str)
                }
            }
        }
        return result
    }

    private func isNonSongSubtitle(_ raw: String) -> Bool {
        let lower = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["playlist •", "profil •", "profile •", "artis •", "artist •", "tangga lagu •", "chart •", "episode •", "podcast •"]
        return prefixes.contains(where: { lower.hasPrefix($0) })
    }

    private func cleanArtistName(from raw: String?) -> String {
        guard let raw = raw, !raw.isEmpty else { return "Unknown Artist" }
        let normalized = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
        let parts = normalized
            .components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let ignoredExact: Set<String> = [
            "lagu", "song", "video", "music video", "single", "ep", "album",
            "artis", "artist", "profil", "profile", "tangga lagu", "chart",
            "podcast", "episode", "official audio", "live", "shorts"
        ]
        let ignoredContains = [
            "pemutaran", "ditonton", "menonton", "views", "watching",
            "plays", "listeners", "audiens", "pelanggan", "subscribers",
            "tracks", "yang lalu", " ago"
        ]
        let channelPrefixes = ["buka channel ", "open channel ", "go to channel "]

        for rawPart in parts {
            var part = rawPart
            let lowerInit = part.lowercased()
            for prefix in channelPrefixes where lowerInit.hasPrefix(prefix) {
                part = String(part.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
            if part.hasSuffix(" - Topic") {
                part = String(part.dropLast(" - Topic".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let lower = part.lowercased()
            if part.isEmpty || ignoredExact.contains(lower) { continue }
            if ignoredContains.contains(where: { lower.contains($0) }) { continue }
            // Skip pure durations (e.g. "3:45" or "3.45"), 4-digit release years (e.g. "2024"), or view metrics ("1,7 jt", "450 rb", "12K")
            if part.range(of: #"^\d{1,2}([:.]\d{2})+$"#, options: .regularExpression) != nil { continue }
            if part.range(of: #"^\d{4}$"#, options: .regularExpression) != nil { continue }
            if part.range(of: #"^\d+([.,]\d+)?\s*(jt|juta|rb|ribu|m|k|b)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            return part
        }
        return parts.first ?? "Unknown Artist"
    }

    private func upgradeThumbnailURL(_ urlStr: String) -> String {
        var upgraded = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        if upgraded.hasPrefix("//") {
            upgraded = "https:" + upgraded
        }
        if upgraded.contains("googleusercontent.com") {
            upgraded = upgraded.replacingOccurrences(
                of: #"=w\d+-h\d+[^&\s]*"#,
                with: "=w544-h544-l90-rj",
                options: .regularExpression
            )
            upgraded = upgraded.replacingOccurrences(
                of: #"=s\d+[^&\s]*"#,
                with: "=s544",
                options: .regularExpression
            )
        } else if upgraded.contains("ytimg.com/vi/") {
            upgraded = upgraded.replacingOccurrences(of: "/maxresdefault.", with: "/hqdefault.")
            upgraded = upgraded.replacingOccurrences(of: "/sddefault.", with: "/hqdefault.")
        }
        return upgraded
    }

    private func upgradeHighResArtworkURL(_ urlStr: String) -> String {
        var upgraded = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        if upgraded.hasPrefix("//") {
            upgraded = "https:" + upgraded
        }
        if upgraded.contains("googleusercontent.com") {
            upgraded = upgraded.replacingOccurrences(
                of: #"=w\d+-h\d+[^&\s]*"#,
                with: "=w1200-h1200-l95-rj",
                options: .regularExpression
            )
            upgraded = upgraded.replacingOccurrences(
                of: #"=s\d+[^&\s]*"#,
                with: "=s1200",
                options: .regularExpression
            )
        } else if upgraded.contains("ytimg.com/vi/") {
            upgraded = upgraded.replacingOccurrences(of: "/mqdefault.", with: "/maxresdefault.")
            upgraded = upgraded.replacingOccurrences(of: "/hqdefault.", with: "/maxresdefault.")
        }
        return upgraded
    }

    private func extractThumbnailURL(from dict: [String: Any]) -> String? {
        func pickBestThumb(from thumbs: [[String: Any]]) -> String? {
            if let medium = thumbs.first(where: {
                let w = ($0["width"] as? Int) ?? 0
                return w >= 180 && w <= 480
            }), let urlStr = medium["url"] as? String {
                return upgradeThumbnailURL(urlStr)
            }
            if let last = thumbs.last, let urlStr = last["url"] as? String {
                return upgradeThumbnailURL(urlStr)
            }
            return nil
        }

        if let thumbObj = dict["thumbnail"] as? [String: Any],
           let musicThumb = thumbObj["musicThumbnailRenderer"] as? [String: Any],
           let innerThumb = musicThumb["thumbnail"] as? [String: Any],
           let thumbs = innerThumb["thumbnails"] as? [[String: Any]] {
            return pickBestThumb(from: thumbs)
        }
        if let thumbObj = dict["thumbnail"] as? [String: Any],
           let thumbs = thumbObj["thumbnails"] as? [[String: Any]] {
            return pickBestThumb(from: thumbs)
        }
        return nil
    }

    private func extractText(from anyValue: Any) -> String? {
        if let dict = anyValue as? [String: Any] {
            if let simple = dict["simpleText"] as? String {
                return simple
            }
            if let runs = dict["runs"] as? [[String: Any]] {
                let joined = runs.compactMap { $0["text"] as? String }.joined()
                if !joined.isEmpty { return joined }
            }
        }
        return nil
    }

    private func resolvePlayerStream(
        videoId: String,
        attempts: [PlayerAttempt],
        index: Int,
        preferHighQuality: Bool = false,
        fallbackAdaptiveStream: IPodResolvedStream? = nil,
        lastErrorReason: String,
        completion: @escaping (IPodStreamResolutionResult) -> Void
    ) {
        guard attempts.indices.contains(index) else {
            if let fallbackAdaptive = fallbackAdaptiveStream {
                completion(.playable(fallbackAdaptive))
            } else {
                completion(.failed(reason: lastErrorReason))
            }
            return
        }
        let attempt = attempts[index]
        let client = attempt.client
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            if let fallbackAdaptive = fallbackAdaptiveStream {
                completion(.playable(fallbackAdaptive))
            } else {
                completion(.failed(reason: "Invalid Player Endpoint"))
            }
            return
        }

        func executeWithVisitorData(_ clientVisitorData: String?) {
            let payload: [String: Any] = [
                "context": [
                    "client": client.clientContext(visitorData: clientVisitorData)
                ],
                "videoId": videoId,
                "contentCheckOk": true,
                "racyCheckOk": true
            ]

            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 10.0
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
            request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
            request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

            URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
                guard let self = self else { return }
                if let netErr = error {
                    self.resolvePlayerStream(
                        videoId: videoId,
                        attempts: attempts,
                        index: index + 1,
                        preferHighQuality: preferHighQuality,
                        fallbackAdaptiveStream: fallbackAdaptiveStream,
                        lastErrorReason: "Net: \(netErr.localizedDescription)",
                        completion: completion
                    )
                    return
                }

                let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard let data = data, httpCode == 200 else {
                    self.resolvePlayerStream(
                        videoId: videoId,
                        attempts: attempts,
                        index: index + 1,
                        preferHighQuality: preferHighQuality,
                        fallbackAdaptiveStream: fallbackAdaptiveStream,
                        lastErrorReason: "HTTP \(httpCode) (\(client.clientName))",
                        completion: completion
                    )
                    return
                }

                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.resolvePlayerStream(
                        videoId: videoId,
                        attempts: attempts,
                        index: index + 1,
                        preferHighQuality: preferHighQuality,
                        fallbackAdaptiveStream: fallbackAdaptiveStream,
                        lastErrorReason: "Invalid JSON (\(client.clientName))",
                        completion: completion
                    )
                    return
                }

                let extraction = self.extractAudioStream(from: json, client: client, preferHighQuality: preferHighQuality)
                switch extraction {
                case .playable(let stream):
                    if stream.hasFullLengthStream {
                        if client.needsVisitorData, let usedVD = clientVisitorData, !usedVD.isEmpty {
                            self.clientVisitorDataLock.lock()
                            self.clientVisitorData[client.clientName] = usedVD
                            self.clientVisitorDataLock.unlock()
                        }
                        if stream.url.absoluteString.contains(".m3u8") {
                            self.extractHLSAudioOnlyURL(from: stream.url, userAgent: client.userAgent) { audioOnlyHLSURL in
                                if let audioOnlyHLSURL = audioOnlyHLSURL, audioOnlyHLSURL != stream.url {
                                    var mergedFallbacks: [(url: URL, userAgent: String)] = [(url: stream.url, userAgent: client.userAgent)]
                                    mergedFallbacks.append(contentsOf: stream.fallbackCandidates)
                                    let upgraded = IPodResolvedStream(
                                        url: audioOnlyHLSURL,
                                        userAgent: client.userAgent,
                                        duration: stream.duration,
                                        fallbackCandidates: mergedFallbacks,
                                        hasFullLengthStream: true
                                    )
                                    completion(.playable(upgraded))
                                } else {
                                    completion(.playable(stream))
                                }
                            }
                            return
                        }
                        completion(.playable(stream))
                        return
                    }

                    // This visitorData token landed in an A/B bucket without full-length stream (only 59s-capped adaptiveFormats).
                    // Evict it immediately so future calls never stick to the bad bucket, then rotate/try next attempt.
                    if client.needsVisitorData, let usedVD = clientVisitorData, !usedVD.isEmpty {
                        self.clientVisitorDataLock.lock()
                        if self.clientVisitorData[client.clientName] == usedVD {
                            self.clientVisitorData.removeValue(forKey: client.clientName)
                        }
                        self.clientVisitorDataLock.unlock()
                    }
                    let nextAdaptive = fallbackAdaptiveStream ?? stream
                    self.resolvePlayerStream(
                        videoId: videoId,
                        attempts: attempts,
                        index: index + 1,
                        preferHighQuality: preferHighQuality,
                        fallbackAdaptiveStream: nextAdaptive,
                        lastErrorReason: lastErrorReason,
                        completion: completion
                    )
                case .failed(let reason):
                    let statusObj = json["playabilityStatus"] as? [String: Any]
                    let detail = statusObj?["reason"] as? String
                    let msg = (detail?.isEmpty == false) ? detail! : reason
                    self.resolvePlayerStream(
                        videoId: videoId,
                        attempts: attempts,
                        index: index + 1,
                        preferHighQuality: preferHighQuality,
                        fallbackAdaptiveStream: fallbackAdaptiveStream,
                        lastErrorReason: "\(client.clientName): \(msg)",
                        completion: completion
                    )
                }
            }.resume()
        }

        if client.needsVisitorData {
            if attempt.omitVisitorData {
                executeWithVisitorData(nil)
            } else if attempt.refreshVisitorData {
                fetchFreshVisitorData(for: client) { freshVD in
                    executeWithVisitorData(freshVD)
                }
            } else {
                clientVisitorDataLock.lock()
                let cachedVD = clientVisitorData[client.clientName]
                clientVisitorDataLock.unlock()
                if let cachedVD = cachedVD, !cachedVD.isEmpty {
                    executeWithVisitorData(cachedVD)
                } else {
                    fetchFreshVisitorData(for: client) { freshVD in
                        executeWithVisitorData(freshVD)
                    }
                }
            }
        } else if client == .ios || client == .iosMusic {
            executeWithVisitorData(nil)
        } else {
            executeWithVisitorData(visitorData)
        }
    }

    static func bestHLSAudioURL(fromMasterText text: String, baseURL: URL) -> URL? {
        var fallbackURI: String?
        var bestAudioURI: String?
        var bestGroupScore: Int = -1
        let lines = text.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("#EXT-X-MEDIA:"), line.contains("TYPE=AUDIO") else { continue }
            guard let uriRange = line.range(of: "URI=\"") else { continue }
            let afterURI = line[uriRange.upperBound...]
            guard let endQuote = afterURI.firstIndex(of: "\"") else { continue }
            let uri = String(afterURI[..<endQuote])
            guard !uri.isEmpty else { continue }
            if fallbackURI == nil { fallbackURI = uri }

            var score = 0
            if line.contains("DEFAULT=YES") { score += 10 }
            if let groupRange = line.range(of: "GROUP-ID=\"") {
                let afterGroup = line[groupRange.upperBound...]
                if let gEnd = afterGroup.firstIndex(of: "\"") {
                    let gid = String(afterGroup[..<gEnd])
                    let digits = gid.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                    if let val = Int(digits) { score += val }
                }
            }
            if score > bestGroupScore {
                bestGroupScore = score
                bestAudioURI = uri
            }
        }

        if let picked = bestAudioURI ?? fallbackURI {
            return URL(string: picked, relativeTo: baseURL)?.absoluteURL
        }
        return nil
    }

    static func lowestBandwidthHLSVariantURL(fromMasterText text: String, baseURL: URL) -> URL? {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var bestURL: URL?
        var bestBandwidth = Int.max
        var pendingBandwidth: Int?

        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                if let bwRange = line.range(of: "BANDWIDTH=") {
                    let after = line[bwRange.upperBound...]
                    let digits = String(after.prefix { $0.isNumber })
                    pendingBandwidth = Int(digits)
                } else {
                    pendingBandwidth = nil
                }
                continue
            }
            if line.hasPrefix("#") {
                continue
            }
            if let url = URL(string: line, relativeTo: baseURL)?.absoluteURL {
                let bw = pendingBandwidth ?? Int.max
                if bestURL == nil || bw < bestBandwidth {
                    bestBandwidth = bw
                    bestURL = url
                }
            }
            pendingBandwidth = nil
        }
        return bestURL
    }

    private func extractHLSAudioOnlyURL(
        from masterURL: URL,
        userAgent: String,
        completion: @escaping (URL?) -> Void
    ) {
        var req = URLRequest(url: masterURL)
        req.timeoutInterval = 6.0
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { data, response, error in
            guard error == nil,
                  let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let data = data,
                  let text = String(data: data, encoding: .utf8) else {
                completion(nil)
                return
            }
            completion(Self.bestHLSAudioURL(fromMasterText: text, baseURL: masterURL))
        }.resume()
    }

    private func extractAudioStream(
        from playerJSON: [String: Any],
        client: InnerTubeClient,
        preferHighQuality: Bool = false
    ) -> IPodStreamResolutionResult {
        guard let streamingData = playerJSON["streamingData"] as? [String: Any] else {
            return .failed(reason: "Missing streamingData")
        }

        var durationSec: TimeInterval? = nil
        if let details = playerJSON["videoDetails"] as? [String: Any],
           let lenStr = details["lengthSeconds"] as? String,
           let parsed = Double(lenStr), parsed > 0 {
            durationSec = parsed
        }

        let adaptive = streamingData["adaptiveFormats"] as? [[String: Any]] ?? []
        let standard = streamingData["formats"] as? [[String: Any]] ?? []

        var candidates: [(url: URL, userAgent: String)] = []
        var seenURLs = Set<String>()

        func appendCandidate(_ urlStr: String?) {
            guard let s = urlStr, !s.isEmpty, !seenURLs.contains(s), let u = URL(string: s) else { return }
            seenURLs.insert(s)
            candidates.append((url: u, userAgent: client.userAgent))
        }

        let mp4StandardDescending = standard.filter { fmt in
            let mime = (fmt["mimeType"] as? String ?? "").lowercased()
            return (mime.contains("video/mp4") || mime.contains("audio/mp4"))
                && (fmt["url"] as? String)?.isEmpty == false
        }.sorted {
            let b1 = $0["bitrate"] as? Int ?? (preferHighQuality ? 0 : Int.max)
            let b2 = $1["bitrate"] as? Int ?? (preferHighQuality ? 0 : Int.max)
            return preferHighQuality ? (b1 > b2) : (b1 < b2)
        }

        let mp4AudioDescending = adaptive.filter { fmt in
            let mime = (fmt["mimeType"] as? String ?? "").lowercased()
            return mime.contains("audio/mp4") && (fmt["url"] as? String)?.isEmpty == false
        }.sorted {
            let b1 = $0["bitrate"] as? Int ?? 0
            let b2 = $1["bitrate"] as? Int ?? 0
            return b1 > b2
        }

        func appendFormats(_ formats: [[String: Any]]) {
            for fmt in formats {
                appendCandidate(fmt["url"] as? String)
                if durationSec == nil,
                   let msStr = fmt["approxDurationMs"] as? String,
                   let ms = Double(msStr), ms > 0 {
                    durationSec = ms / 1000.0
                }
            }
        }

        let hasFullLengthStream: Bool
        if preferHighQuality {
            // For offline file download: prioritize full-length progressive MP4 (e.g. ANDROID_VR itag=18),
            // then full-length HLS audio/muxed manifest (VISIONOS/IOS), before adaptive formats.
            appendFormats(mp4StandardDescending)
            if let hlsStr = streamingData["hlsManifestUrl"] as? String {
                appendCandidate(hlsStr)
            }
            hasFullLengthStream = !candidates.isEmpty
            if !hasFullLengthStream {
                appendFormats(mp4AudioDescending)
            }
        } else {
            // For live streaming: prefer HLS manifest or smaller progressive MP4 for fast full-track buffering
            if let hlsStr = streamingData["hlsManifestUrl"] as? String {
                appendCandidate(hlsStr)
            }
            appendFormats(mp4StandardDescending)
            hasFullLengthStream = !candidates.isEmpty
            // Only fall back to adaptiveFormats if no full-length HLS/progressive format exists
            if !hasFullLengthStream {
                appendFormats(mp4AudioDescending)
            }
        }

        guard let primary = candidates.first else {
            return .failed(reason: "No AVPlayer-compatible audio/mp4 URL")
        }

        let stream = IPodResolvedStream(
            url: primary.url,
            userAgent: primary.userAgent,
            duration: durationSec,
            fallbackCandidates: Array(candidates.dropFirst()),
            hasFullLengthStream: hasFullLengthStream
        )
        return .playable(stream)
    }

    private func resolveFromMobileWatchPage(videoId: String, completion: @escaping (IPodStreamResolutionResult) -> Void) {
        guard let url = URL(string: "https://m.youtube.com/watch?v=\(videoId)") else {
            completion(.failed(reason: "Watch URL Invalid"))
            return
        }
        let ua = InnerTubeClient.mweb.userAgent
        var request = URLRequest(url: url)
        request.timeoutInterval = 10.0
        request.setValue(ua, forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let err = error {
                completion(.failed(reason: "Watch Net: \(err.localizedDescription)"))
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let data = data, code == 200, let html = String(data: data, encoding: .utf8) else {
                completion(.failed(reason: "Watch HTTP \(code)"))
                return
            }
            let patterns = [
                #"https?://[^"\\\s]+mime=audio%2Fmp4[^"\\\s]+"#,
                #"https?://[^"\\\s]+mime=audio/mp4[^"\\\s]+"#
            ]
            for pat in patterns {
                if let regex = try? NSRegularExpression(pattern: pat),
                   let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                   let range = Range(match.range, in: html) {
                    let decoded = String(html[range])
                        .replacingOccurrences(of: "\\u0026", with: "&")
                        .replacingOccurrences(of: "\\/", with: "/")
                    if let audioURL = URL(string: decoded) {
                        let stream = IPodResolvedStream(
                            url: audioURL,
                            userAgent: ua,
                            duration: nil,
                            fallbackCandidates: []
                        )
                        completion(.playable(stream))
                        return
                    }
                }
            }
            completion(.failed(reason: "Watch Audio Not Found"))
        }.resume()
    }

    private func replaceTrackArtwork(at index: Int, expectedId: String, image: UIImage) {
        guard allStreamingTracks.indices.contains(index),
              allStreamingTracks[index].id == expectedId else { return }
        let old = allStreamingTracks[index]
        allStreamingTracks[index] = makeTrack(
            id: old.id,
            title: old.title,
            artist: old.artist,
            album: old.album,
            duration: old.duration,
            assetURL: old.assetURL,
            artworkImage: image
        )
    }

    private func replaceAllCatalogTracksArtwork(videoId: String, image: UIImage) {
        for idx in allStreamingTracks.indices {
            let t = allStreamingTracks[idx]
            if self.videoId(for: t) == videoId {
                replaceTrackArtwork(at: idx, expectedId: t.id, image: image)
            }
        }
    }

    private func thumbnailCandidateURLs(for track: IPodTrack) -> [URL] {
        var urls: [URL] = []
        var seen = Set<String>()
        func appendURL(_ s: String?) {
            guard let s = s, !s.isEmpty, !seen.contains(s), let u = URL(string: s) else { return }
            seen.insert(s)
            urls.append(u)
        }
        appendURL(thumbnailURLByTrackId[track.id])
        if let vid = videoId(for: track), !vid.isEmpty {
            appendURL("https://i.ytimg.com/vi/\(vid)/mqdefault.jpg")
            appendURL("https://i.ytimg.com/vi/\(vid)/hqdefault.jpg")
        }
        return urls
    }

    func cachedArtwork(for track: IPodTrack) -> UIImage? {
        guard let vid = videoId(for: track), !vid.isEmpty else { return nil }
        return realArtworkByVideoId[vid]
    }

    func ensureArtworkLoaded(for track: IPodTrack) {
        guard let vid = videoId(for: track), !vid.isEmpty else { return }
        if let cached = realArtworkByVideoId[vid] {
            onTrackArtworkLoaded?(track.id, cached)
            return
        }
        if let thumbStr = thumbnailURLByTrackId[track.id], let cached = realArtworkByURL[thumbStr] {
            realArtworkByVideoId[vid] = cached
            onTrackArtworkLoaded?(track.id, cached)
            return
        }
        guard !inFlightArtworkVideoIds.contains(vid) else { return }
        inFlightArtworkVideoIds.insert(vid)
        let candidates = thumbnailCandidateURLs(for: track)
        downloadThumbnailWithFallback(
            candidates: candidates,
            index: 0,
            trackId: track.id,
            videoId: vid,
            updateMainCatalog: true
        ) { [weak self] in
            self?.inFlightArtworkVideoIds.remove(vid)
        }
    }

    private func loadLowResThumbnailsAsync(for tracks: [IPodTrack], updateMainCatalog: Bool) {
        var pending: [(index: Int, track: IPodTrack, videoId: String, candidates: [URL])] = []

        for (idx, track) in tracks.enumerated() {
            guard let vid = videoId(for: track), !vid.isEmpty else { continue }
            if let cached = realArtworkByVideoId[vid] {
                if updateMainCatalog {
                    replaceTrackArtwork(at: idx, expectedId: track.id, image: cached)
                }
                onTrackArtworkLoaded?(track.id, cached)
                continue
            }
            if let thumbStr = thumbnailURLByTrackId[track.id], let cached = realArtworkByURL[thumbStr] {
                realArtworkByVideoId[vid] = cached
                if updateMainCatalog {
                    replaceTrackArtwork(at: idx, expectedId: track.id, image: cached)
                }
                onTrackArtworkLoaded?(track.id, cached)
                continue
            }
            let candidates = thumbnailCandidateURLs(for: track)
            if !candidates.isEmpty {
                pending.append((idx, track, vid, candidates))
            }
        }

        guard !pending.isEmpty else { return }

        // Bounded 6-worker queue so visible covers finish quickly without saturating connections
        var cursor = 0
        let queueLock = NSLock()
        let workerCount = min(6, pending.count)

        func runNext() {
            queueLock.lock()
            guard cursor < pending.count else {
                queueLock.unlock()
                return
            }
            let item = pending[cursor]
            cursor += 1
            queueLock.unlock()

            DispatchQueue.main.async {
                if let cached = self.realArtworkByVideoId[item.videoId] {
                    if updateMainCatalog {
                        self.replaceTrackArtwork(at: item.index, expectedId: item.track.id, image: cached)
                    }
                    self.onTrackArtworkLoaded?(item.track.id, cached)
                    runNext()
                    return
                }
                if self.inFlightArtworkVideoIds.contains(item.videoId) {
                    runNext()
                    return
                }
                self.inFlightArtworkVideoIds.insert(item.videoId)
                self.downloadThumbnailWithFallback(
                    candidates: item.candidates,
                    index: 0,
                    trackId: item.track.id,
                    videoId: item.videoId,
                    updateMainCatalog: updateMainCatalog
                ) { [weak self] in
                    self?.inFlightArtworkVideoIds.remove(item.videoId)
                    runNext()
                }
            }
        }

        for _ in 0..<workerCount {
            runNext()
        }
    }

    private func downloadThumbnailWithFallback(
        candidates: [URL],
        index: Int,
        trackId: String,
        videoId: String,
        updateMainCatalog: Bool,
        completion: @escaping () -> Void
    ) {
        guard candidates.indices.contains(index) else {
            DispatchQueue.main.async { completion() }
            return
        }
        let url = candidates[index]
        thumbnailSession.dataTask(with: url) { [weak self] data, response, error in
            guard let self = self else {
                DispatchQueue.main.async { completion() }
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error == nil, code == 200, let data = data, let rawImg = UIImage(data: data) {
                let crispImg = self.downsampleImage(rawImg, targetSide: 360)
                DispatchQueue.main.async {
                    self.realArtworkByURL[url.absoluteString] = crispImg
                    self.realArtworkByVideoId[videoId] = crispImg
                    if updateMainCatalog {
                        self.replaceAllCatalogTracksArtwork(videoId: videoId, image: crispImg)
                    }
                    self.onTrackArtworkLoaded?(trackId, crispImg)
                    completion()
                }
                return
            }

            self.downloadThumbnailWithFallback(
                candidates: candidates,
                index: index + 1,
                trackId: trackId,
                videoId: videoId,
                updateMainCatalog: updateMainCatalog,
                completion: completion
            )
        }.resume()
    }

    private func downsampleImage(_ image: UIImage, targetSide: CGFloat) -> UIImage {
        let targetSize = CGSize(width: targetSide, height: targetSide)
        UIGraphicsBeginImageContextWithOptions(targetSize, true, 1.0)
        defer { UIGraphicsEndImageContext() }

        let imgSize = image.size
        guard imgSize.width > 0 && imgSize.height > 0 else {
            image.draw(in: CGRect(origin: .zero, size: targetSize))
            return UIGraphicsGetImageFromCurrentImageContext() ?? image
        }
        // Aspect-fill centered crop so 16:9 thumbnails stay sharp and undistorted in square CoverFlow
        let scale = max(targetSide / imgSize.width, targetSide / imgSize.height)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = CGRect(
            x: (targetSide - drawW) / 2.0,
            y: (targetSide - drawH) / 2.0,
            width: drawW,
            height: drawH
        )
        image.draw(in: drawRect)
        return UIGraphicsGetImageFromCurrentImageContext() ?? image
    }

    private func placeholderArtwork(seed: String) -> UIImage? {
        if let cached = placeholderCache[seed] {
            return cached
        }
        let hue = CGFloat(abs(seed.hashValue) % 360) / 360.0
        let size = CGSize(width: 200, height: 200)
        UIGraphicsBeginImageContextWithOptions(size, true, 1.0)
        defer { UIGraphicsEndImageContext() }

        UIColor(hue: hue, saturation: 0.50, brightness: 0.28, alpha: 1.0).setFill()
        UIRectFill(CGRect(origin: .zero, size: size))

        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 64, weight: .bold),
            .foregroundColor: UIColor.white
        ]
        let note = "♪"
        let nSize = note.size(withAttributes: attrs)
        note.draw(
            at: CGPoint(x: (size.width - nSize.width) / 2.0, y: (size.height - nSize.height) / 2.0),
            withAttributes: attrs
        )

        let img = UIGraphicsGetImageFromCurrentImageContext()
        if let img = img {
            placeholderCache[seed] = img
        }
        return img
    }

    // MARK: - Streaming Audio Download & Delete (Saved into Documents / Music)
    private func documentsDirectoryURL() -> URL {
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private func loadDownloadedMap() -> [String: String] {
        return UserDefaults.standard.dictionary(forKey: downloadedMapDefaultsKey) as? [String: String] ?? [:]
    }

    private func saveDownloadedMap(_ map: [String: String]) {
        UserDefaults.standard.set(map, forKey: downloadedMapDefaultsKey)
    }

    func downloadedFileURL(forVideoId videoId: String) -> URL? {
        guard !videoId.isEmpty else { return nil }
        downloadStateLock.lock()
        var map = loadDownloadedMap()
        let filename = map[videoId]
        downloadStateLock.unlock()

        guard let name = filename, !name.isEmpty else { return nil }
        let fileURL = documentsDirectoryURL().appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            return fileURL
        }

        downloadStateLock.lock()
        map.removeValue(forKey: videoId)
        saveDownloadedMap(map)
        downloadStateLock.unlock()
        return nil
    }

    private static func normalizedMatchKey(_ raw: String, stripVideoTags: Bool) -> String {
        var text = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        if stripVideoTags {
            let tagPattern = #"\s*[\(\[](?:official\s*(?:music\s*)?(?:video|audio|lyric(?:s)?(?:\s*video)?|visualizer)|lyric(?:s)?(?:\s*video)?|audio|mv|hd|4k|hq|live|remaster(?:ed)?|explicit|clean|feat\.?[^\]\)]*|ft\.?[^\]\)]*)[\)\]]"#
            if let regex = try? NSRegularExpression(pattern: tagPattern, options: [.caseInsensitive]) {
                text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
            }
        }
        let cleaned = text.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isGenericArtistName(_ normalized: String) -> Bool {
        return normalized.isEmpty
            || normalized == "unknown"
            || normalized == "unknown artist"
            || normalized == "youtube music"
            || normalized == "streaming"
            || normalized == "music"
    }

    private func matchingLibraryTrack(for track: IPodTrack) -> IPodTrack? {
        let targetTitle = Self.normalizedMatchKey(track.title, stripVideoTags: true)
        guard targetTitle.count >= 2 else { return nil }
        let targetArtist = Self.normalizedMatchKey(track.artist, stripVideoTags: false)
        let targetHasArtist = !isGenericArtistName(targetArtist)

        for local in IPodMusicLibrary.shared.allTracks {
            let localTitle = Self.normalizedMatchKey(local.title, stripVideoTags: true)
            let localArtist = Self.normalizedMatchKey(local.artist, stripVideoTags: false)
            let localHasArtist = !isGenericArtistName(localArtist)

            if localTitle == targetTitle {
                if targetHasArtist && localHasArtist {
                    if localArtist == targetArtist || localArtist.contains(targetArtist) || targetArtist.contains(localArtist) {
                        return local
                    }
                } else if targetTitle.count >= 6 {
                    return local
                }
            } else if targetHasArtist && !localHasArtist {
                // Handle manual files named like "Artist - Song Title.mp3" without ID3 tags
                if localTitle.contains(targetTitle) && localTitle.contains(targetArtist) {
                    return local
                }
            }
        }
        return nil
    }

    func downloadState(for track: IPodTrack) -> IPodTrackDownloadState {
        guard track.id.hasPrefix("innertube_"),
              let vid = videoId(for: track), !vid.isEmpty else {
            return .notDownloaded
        }
        let state = downloadState(forVideoId: vid)
        if state != .notDownloaded {
            return state
        }
        if matchingLibraryTrack(for: track) != nil {
            return .downloaded
        }
        return .notDownloaded
    }

    func downloadState(forVideoId videoId: String) -> IPodTrackDownloadState {
        downloadStateLock.lock()
        if let prog = activeDownloadStates[videoId] {
            downloadStateLock.unlock()
            return .downloading(progress: prog)
        }
        downloadStateLock.unlock()

        if downloadedFileURL(forVideoId: videoId) != nil {
            return .downloaded
        }
        return .notDownloaded
    }

    private func emitDownloadState(videoId: String, state: IPodTrackDownloadState) {
        DispatchQueue.main.async {
            self.onDownloadStateChanged?(videoId, state)
        }
    }

    private func isDownloadActive(videoId: String) -> Bool {
        downloadStateLock.lock()
        let active = (activeDownloadStates[videoId] != nil)
        downloadStateLock.unlock()
        return active
    }

    func unregisterDownloadedFile(at fileURL: URL) {
        let targetName = fileURL.lastPathComponent
        downloadStateLock.lock()
        var map = loadDownloadedMap()
        let matchingKeys = map.filter { $0.value == targetName }.map { $0.key }
        for key in matchingKeys {
            map.removeValue(forKey: key)
        }
        if !matchingKeys.isEmpty {
            saveDownloadedMap(map)
        }
        downloadStateLock.unlock()

        for key in matchingKeys {
            emitDownloadState(videoId: key, state: .notDownloaded)
        }
    }

    @discardableResult
    func cancelDownload(for track: IPodTrack) -> Bool {
        guard track.id.hasPrefix("innertube_"),
              let vid = videoId(for: track), !vid.isEmpty else { return false }

        downloadStateLock.lock()
        let wasActive = activeDownloadStates.removeValue(forKey: vid) != nil
        let session = activeDownloadSessions.removeValue(forKey: vid)
        let exporter = activeDownloadExporters.removeValue(forKey: vid)
        downloadStateLock.unlock()

        guard wasActive else { return false }
        session?.cancel()
        exporter?.cancelExport()
        emitDownloadState(videoId: vid, state: .notDownloaded)
        return true
    }

    private func sanitizedAudioFilename(title: String, videoId: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = title.components(separatedBy: invalid).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let collapsed = cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let trimmedDots = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        let base = trimmedDots.isEmpty ? videoId : String(trimmedDots.prefix(56))
        return "\(base) [\(videoId)].m4a"
    }

    func downloadTrack(_ track: IPodTrack) {
        guard track.id.hasPrefix("innertube_"),
              let vid = videoId(for: track), !vid.isEmpty else { return }

        guard case .notDownloaded = downloadState(forVideoId: vid) else { return }

        downloadStateLock.lock()
        activeDownloadStates[vid] = 0.02
        downloadStateLock.unlock()
        emitDownloadState(videoId: vid, state: .downloading(progress: 0.02))

        let artworkGroup = DispatchGroup()
        artworkGroup.enter()
        fetchHighResolutionArtwork(for: track, videoId: vid) {
            artworkGroup.leave()
        }

        collectDownloadCandidates(for: track) { [weak self] candidates, expectedDuration, resolveErrorReason in
            guard let self = self, self.isDownloadActive(videoId: vid) else { return }
            guard !candidates.isEmpty else {
                self.finishDownloadWithFailure(videoId: vid, reason: resolveErrorReason ?? "Download unavailable for stream")
                return
            }

            self.downloadFromCandidates(
                candidates,
                index: 0,
                track: track,
                videoId: vid,
                expectedDuration: expectedDuration,
                artworkGroup: artworkGroup,
                lastErrorReason: resolveErrorReason
            )
        }
    }

    private func highResArtworkCandidateURLs(for track: IPodTrack, videoId: String) -> [URL] {
        var urls: [URL] = []
        var seen = Set<String>()
        func appendURL(_ s: String?) {
            guard let s = s, !s.isEmpty, !seen.contains(s), let u = URL(string: s) else { return }
            seen.insert(s)
            urls.append(u)
        }
        if let thumbStr = thumbnailURLByTrackId[track.id] {
            appendURL(upgradeHighResArtworkURL(thumbStr))
            appendURL(thumbStr)
        }
        appendURL("https://i.ytimg.com/vi/\(videoId)/maxresdefault.jpg")
        appendURL("https://i.ytimg.com/vi/\(videoId)/sddefault.jpg")
        appendURL("https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")
        return urls
    }

    private func fetchHighResolutionArtwork(for track: IPodTrack, videoId: String, completion: @escaping () -> Void) {
        if hiResArtworkByVideoId[videoId] != nil {
            completion()
            return
        }
        let candidates = highResArtworkCandidateURLs(for: track, videoId: videoId)
        downloadHiResArtworkFromCandidates(candidates, index: 0, trackId: track.id, videoId: videoId, completion: completion)
    }

    private func downloadHiResArtworkFromCandidates(
        _ candidates: [URL],
        index: Int,
        trackId: String,
        videoId: String,
        completion: @escaping () -> Void
    ) {
        guard candidates.indices.contains(index) else {
            completion()
            return
        }
        let url = candidates[index]
        thumbnailSession.dataTask(with: url) { [weak self] data, response, error in
            guard let self = self else {
                completion()
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error == nil,
               code == 200,
               let data = data,
               let rawImg = UIImage(data: data),
               min(rawImg.size.width, rawImg.size.height) >= 200 {
                let nativeMinSide = min(rawImg.size.width, rawImg.size.height)
                let targetSide = min(1080.0, max(600.0, nativeMinSide))
                let hiResSquare = self.downsampleImage(rawImg, targetSide: targetSide)
                DispatchQueue.main.async {
                    self.downloadStateLock.lock()
                    self.hiResArtworkByVideoId[videoId] = hiResSquare
                    self.downloadStateLock.unlock()
                    self.realArtworkByVideoId[videoId] = hiResSquare
                    self.replaceAllCatalogTracksArtwork(videoId: videoId, image: hiResSquare)
                    self.onTrackArtworkLoaded?(trackId, hiResSquare)
                    completion()
                }
                return
            }

            self.downloadHiResArtworkFromCandidates(
                candidates,
                index: index + 1,
                trackId: trackId,
                videoId: videoId,
                completion: completion
            )
        }.resume()
    }

    private func orderDownloadCandidates(_ list: [(url: URL, userAgent: String)]) -> [(url: URL, userAgent: String)] {
        let progressive = list.filter { !StreamAudioDownloadSession.isHLSURL($0.url) && !$0.url.absoluteString.contains("mime=audio") }
        let hls = list.filter { StreamAudioDownloadSession.isHLSURL($0.url) }
        let others = list.filter { item in
            !progressive.contains(where: { $0.url == item.url }) && !hls.contains(where: { $0.url == item.url })
        }
        return progressive + hls + others
    }

    private func collectDownloadCandidates(
        for track: IPodTrack,
        completion: @escaping ([(url: URL, userAgent: String)], TimeInterval?, String?) -> Void
    ) {
        var combined: [(url: URL, userAgent: String)] = []
        var seenURLs = Set<String>()
        var expectedDur: TimeInterval? = track.duration > 0 ? track.duration : nil
        var errorNotes: [String] = []

        func appendStream(_ stream: IPodResolvedStream) {
            if expectedDur == nil, let d = stream.duration, d > 0 {
                expectedDur = d
            }
            let items = [(url: stream.url, userAgent: stream.userAgent)] + stream.fallbackCandidates
            for item in items {
                let key = item.url.absoluteString
                guard !seenURLs.contains(key) else { continue }
                seenURLs.insert(key)
                combined.append(item)
            }
        }

        resolveDownloadAudio(for: track, preferAlternateClient: false) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .playable(let stream):
                appendStream(stream)
                if stream.hasFullLengthStream && !combined.isEmpty {
                    completion(self.orderDownloadCandidates(combined), expectedDur, nil)
                    return
                }
            case .failed(let reason):
                errorNotes.append(reason)
            }

            self.resolveDownloadAudio(for: track, preferAlternateClient: true) { altResult in
                switch altResult {
                case .playable(let altStream):
                    appendStream(altStream)
                case .failed(let altReason):
                    errorNotes.append(altReason)
                }

                if combined.isEmpty {
                    self.streamCacheLock.lock()
                    let cached = self.resolvedStreamCache[track.id]
                    self.streamCacheLock.unlock()
                    if let entry = cached, Self.isStreamURLFresh(entry.stream.url, resolvedAt: entry.resolvedAt) {
                        appendStream(entry.stream)
                    }
                }

                completion(self.orderDownloadCandidates(combined), expectedDur, errorNotes.last)
            }
        }
    }

    private func downloadFromCandidates(
        _ candidates: [(url: URL, userAgent: String)],
        index: Int,
        track: IPodTrack,
        videoId: String,
        expectedDuration: TimeInterval?,
        artworkGroup: DispatchGroup,
        lastErrorReason: String? = nil,
        didFallbackAlternate: Bool = false
    ) {
        guard isDownloadActive(videoId: videoId) else { return }
        guard candidates.indices.contains(index) else {
            if !didFallbackAlternate {
                resolveDownloadAudio(for: track, preferAlternateClient: true) { [weak self] altResult in
                    guard let self = self, self.isDownloadActive(videoId: videoId) else { return }
                    if case .playable(let altStream) = altResult {
                        let existingSet = Set(candidates.map { $0.url.absoluteString })
                        let rawAlt = [(url: altStream.url, userAgent: altStream.userAgent)] + altStream.fallbackCandidates
                        let freshAlt = self.orderDownloadCandidates(rawAlt.filter { !existingSet.contains($0.url.absoluteString) })
                        if !freshAlt.isEmpty {
                            self.downloadFromCandidates(
                                freshAlt,
                                index: 0,
                                track: track,
                                videoId: videoId,
                                expectedDuration: expectedDuration ?? altStream.duration,
                                artworkGroup: artworkGroup,
                                lastErrorReason: lastErrorReason,
                                didFallbackAlternate: true
                            )
                            return
                        }
                    }
                    self.finishDownloadWithFailure(videoId: videoId, reason: lastErrorReason ?? "Failed to download audio")
                }
                return
            }
            finishDownloadWithFailure(videoId: videoId, reason: lastErrorReason ?? "Failed to download audio")
            return
        }

        let cand = candidates[index]
        var request = URLRequest(url: cand.url)
        request.timeoutInterval = 20.0
        request.setValue(cand.userAgent, forHTTPHeaderField: "User-Agent")

        let dlSession = StreamAudioDownloadSession(
            request: request,
            onProgress: { [weak self] byteRatio in
                guard let self = self else { return }
                let mapped = 0.02 + byteRatio * 0.80
                self.downloadStateLock.lock()
                guard self.activeDownloadStates[videoId] != nil else {
                    self.downloadStateLock.unlock()
                    return
                }
                self.activeDownloadStates[videoId] = mapped
                self.downloadStateLock.unlock()
                self.emitDownloadState(videoId: videoId, state: .downloading(progress: mapped))
            },
            onComplete: { [weak self] tempURL, errorReason in
                guard let self = self else {
                    if let tempURL = tempURL { try? FileManager.default.removeItem(at: tempURL) }
                    return
                }
                self.downloadStateLock.lock()
                self.activeDownloadSessions.removeValue(forKey: videoId)
                let stillActive = (self.activeDownloadStates[videoId] != nil)
                self.downloadStateLock.unlock()

                guard stillActive else {
                    if let tempURL = tempURL { try? FileManager.default.removeItem(at: tempURL) }
                    return
                }

                if let tempURL = tempURL {
                    // Reject partial ~59s YouTube throttled downloads and fallback to full-length format
                    if let expected = expectedDuration, expected > 75.0 {
                        let asset = AVURLAsset(url: tempURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                        let actualDur = CMTimeGetSeconds(asset.duration)
                        if actualDur.isFinite && actualDur > 0 && actualDur < expected * 0.88 {
                            try? FileManager.default.removeItem(at: tempURL)
                            self.downloadFromCandidates(
                                candidates,
                                index: index + 1,
                                track: track,
                                videoId: videoId,
                                expectedDuration: expectedDuration,
                                artworkGroup: artworkGroup,
                                lastErrorReason: "Audio truncated at \(Int(actualDur))s",
                                didFallbackAlternate: didFallbackAlternate
                            )
                            return
                        }
                    }

                    DispatchQueue.global(qos: .userInitiated).async {
                        _ = artworkGroup.wait(timeout: .now() + 2.5)
                        self.exportDownloadedAudioToM4A(
                            tempFileURL: tempURL,
                            track: track,
                            videoId: videoId,
                            allowPassthrough: true,
                            onExportFailureFallback: { [weak self] errMsg in
                                // Skip duplicate HLS URLs from the same host so we never download the exact same playlist twice
                                var nextIdx = index + 1
                                if StreamAudioDownloadSession.isHLSURL(cand.url), let failedHost = cand.url.host {
                                    while candidates.indices.contains(nextIdx),
                                          StreamAudioDownloadSession.isHLSURL(candidates[nextIdx].url),
                                          candidates[nextIdx].url.host == failedHost {
                                        nextIdx += 1
                                    }
                                }
                                self?.downloadFromCandidates(
                                    candidates,
                                    index: nextIdx,
                                    track: track,
                                    videoId: videoId,
                                    expectedDuration: expectedDuration,
                                    artworkGroup: artworkGroup,
                                    lastErrorReason: "Export: \(errMsg)",
                                    didFallbackAlternate: didFallbackAlternate
                                )
                            }
                        )
                    }
                } else {
                    // Preserve an earlier specific Export/Truncated reason over generic fallback HTTP 403
                    let nextReason: String?
                    if let prev = lastErrorReason, prev.hasPrefix("Export:") || prev.hasPrefix("Audio truncated") {
                        nextReason = prev
                    } else {
                        nextReason = errorReason ?? lastErrorReason
                    }
                    self.downloadFromCandidates(
                        candidates,
                        index: index + 1,
                        track: track,
                        videoId: videoId,
                        expectedDuration: expectedDuration,
                        artworkGroup: artworkGroup,
                        lastErrorReason: nextReason,
                        didFallbackAlternate: didFallbackAlternate
                    )
                }
            }
        )

        downloadStateLock.lock()
        guard activeDownloadStates[videoId] != nil else {
            downloadStateLock.unlock()
            dlSession.cancel()
            return
        }
        activeDownloadSessions[videoId] = dlSession
        downloadStateLock.unlock()
    }

    private func extractADTSFromMPEGTSFile(_ tsURL: URL) -> URL? {
        guard let data = try? Data(contentsOf: tsURL), data.count >= 188 else { return nil }
        // Find initial 0x47 sync byte
        var syncOffset = 0
        while syncOffset + 376 < data.count {
            if data[syncOffset] == 0x47 && data[syncOffset + 188] == 0x47 {
                break
            }
            syncOffset += 1
        }
        guard syncOffset + 188 <= data.count, data[syncOffset] == 0x47 else { return nil }

        var audioPIDs = Set<UInt16>()
        var aacData = Data()
        var pos = syncOffset

        while pos + 188 <= data.count {
            if data[pos] != 0x47 {
                pos += 1
                continue
            }
            let b1 = data[pos + 1]
            let b2 = data[pos + 2]
            let b3 = data[pos + 3]
            let payloadUnitStart = (b1 & 0x40) != 0
            let pid = (UInt16(b1 & 0x1F) << 8) | UInt16(b2)
            let adaptationCtrl = (b3 >> 4) & 0x03

            var payloadStart = pos + 4
            if adaptationCtrl == 0 || adaptationCtrl == 2 {
                pos += 188
                continue
            } else if adaptationCtrl == 3 {
                guard payloadStart < pos + 188 else {
                    pos += 188
                    continue
                }
                let adaptLen = Int(data[payloadStart])
                payloadStart += 1 + adaptLen
            }

            let packetEnd = pos + 188
            guard payloadStart < packetEnd else {
                pos += 188
                continue
            }

            if payloadUnitStart,
               payloadStart + 9 <= packetEnd,
               data[payloadStart] == 0x00,
               data[payloadStart + 1] == 0x00,
               data[payloadStart + 2] == 0x01 {
                let streamId = data[payloadStart + 3]
                if streamId >= 0xC0 && streamId <= 0xDF {
                    audioPIDs.insert(pid)
                    let pesHdrLen = Int(data[payloadStart + 8])
                    let esStart = payloadStart + 9 + pesHdrLen
                    if esStart < packetEnd {
                        aacData.append(data[esStart..<packetEnd])
                    }
                }
            } else if audioPIDs.contains(pid) {
                aacData.append(data[payloadStart..<packetEnd])
            }

            pos += 188
        }

        guard aacData.count >= 8_000 else { return nil }
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipod_ts_\(UUID().uuidString).aac")
        do {
            try aacData.write(to: outURL)
            return outURL
        } catch {
            return nil
        }
    }

    private func extractADTSFromFMP4File(_ fmp4URL: URL) -> URL? {
        guard let data = try? Data(contentsOf: fmp4URL), data.count >= 32 else { return nil }

        func readU32(_ offset: Int) -> UInt32 {
            return (UInt32(data[offset]) << 24)
                | (UInt32(data[offset + 1]) << 16)
                | (UInt32(data[offset + 2]) << 8)
                | UInt32(data[offset + 3])
        }

        func readU64(_ offset: Int) -> UInt64 {
            return (UInt64(readU32(offset)) << 32) | UInt64(readU32(offset + 4))
        }

        func readFourCC(_ offset: Int) -> String {
            return String(bytes: data[offset..<(offset + 4)], encoding: .ascii) ?? ""
        }

        struct MP4Box {
            let type: String
            let start: Int
            let headerSize: Int
            let end: Int
            var payloadStart: Int { start + headerSize }
        }

        func iterateBoxes(from rangeStart: Int, to rangeEnd: Int) -> [MP4Box] {
            var boxes: [MP4Box] = []
            var pos = rangeStart
            while pos + 8 <= rangeEnd {
                let rawSize = readU32(pos)
                let type = readFourCC(pos + 4)
                var headerSize = 8
                var boxEnd = 0
                if rawSize == 1 {
                    guard pos + 16 <= rangeEnd else { break }
                    let extSize = readU64(pos + 8)
                    headerSize = 16
                    guard extSize >= 16, pos + Int(extSize) <= rangeEnd else { break }
                    boxEnd = pos + Int(extSize)
                } else if rawSize == 0 {
                    boxEnd = rangeEnd
                } else {
                    guard rawSize >= 8, pos + Int(rawSize) <= rangeEnd else { break }
                    boxEnd = pos + Int(rawSize)
                }
                boxes.append(MP4Box(type: type, start: pos, headerSize: headerSize, end: boxEnd))
                pos = boxEnd
            }
            return boxes
        }

        func findChild(_ type: String, in parent: MP4Box, skipBytes: Int = 0) -> MP4Box? {
            let boxes = iterateBoxes(from: parent.payloadStart + skipBytes, to: parent.end)
            return boxes.first { $0.type == type }
        }

        func sampleRateToFreqIndex(_ sr: Int) -> Int {
            switch sr {
            case 96000: return 0
            case 88200: return 1
            case 64000: return 2
            case 48000: return 3
            case 44100: return 4
            case 32000: return 5
            case 24000: return 6
            case 22050: return 7
            case 16000: return 8
            case 12000: return 9
            case 11025: return 10
            case 8000:  return 11
            case 7350:  return 12
            default:    return 4
            }
        }

        let topBoxes = iterateBoxes(from: 0, to: data.count)
        guard let moov = topBoxes.first(where: { $0.type == "moov" }) else { return nil }

        // 1. Parse audio config (AAC profile, freqIdx, chanCfg) and optional default sample size
        var profile = 2 // AAC-LC default
        var freqIdx = 4 // 44100 Hz default
        var chanCfg = 2 // stereo default
        var trexDefaultSampleSize: UInt32 = 0
        var foundAudioTrack = false

        for mvex in iterateBoxes(from: moov.payloadStart, to: moov.end) where mvex.type == "mvex" {
            if let trex = findChild("trex", in: mvex), trex.payloadStart + 20 <= trex.end {
                trexDefaultSampleSize = readU32(trex.payloadStart + 12)
            }
        }

        for trak in iterateBoxes(from: moov.payloadStart, to: moov.end) where trak.type == "trak" {
            guard let mdia = findChild("mdia", in: trak),
                  let minf = findChild("minf", in: mdia),
                  let stbl = findChild("stbl", in: minf),
                  let stsd = findChild("stsd", in: stbl),
                  stsd.payloadStart + 8 <= stsd.end else {
                continue
            }
            for entry in iterateBoxes(from: stsd.payloadStart + 8, to: stsd.end) where entry.type == "mp4a" {
                foundAudioTrack = true
                // AudioSampleEntry: 8 bytes reserved/data_ref, 8 reserved, 2 chan, 2 sampleSize, 4 reserved, 4 sampleRate (16.16)
                if entry.payloadStart + 28 <= entry.end {
                    let ch = (Int(data[entry.payloadStart + 16]) << 8) | Int(data[entry.payloadStart + 17])
                    let sr = Int(readU32(entry.payloadStart + 24) >> 16)
                    if ch >= 1 && ch <= 8 { chanCfg = ch }
                    if sr >= 7350 { freqIdx = sampleRateToFreqIndex(sr) }
                }
                // Parse esds box for exact AudioSpecificConfig (profile, freqIdx, chanCfg)
                if let esds = findChild("esds", in: entry, skipBytes: 28), esds.payloadStart + 4 < esds.end {
                    var p = esds.payloadStart + 4 // skip version/flags
                    while p + 3 < esds.end {
                        if data[p] == 0x05 { // DecoderSpecificInfoTag
                            var q = p + 1
                            // Skip variable-length descriptor size
                            while q < esds.end && (data[q] & 0x80) != 0 { q += 1 }
                            q += 1
                            if q + 1 < esds.end {
                                let b0 = Int(data[q])
                                let b1 = Int(data[q + 1])
                                let objType = b0 >> 3
                                let fIdx = ((b0 & 0x07) << 1) | (b1 >> 7)
                                let cCfg = (b1 >> 3) & 0x0F
                                if objType >= 1 && objType <= 4 { profile = objType }
                                if fIdx >= 0 && fIdx <= 12 { freqIdx = fIdx }
                                if cCfg >= 1 && cCfg <= 7 { chanCfg = cCfg }
                            }
                            break
                        }
                        p += 1
                    }
                }
                break
            }
            if foundAudioTrack { break }
        }

        guard foundAudioTrack else { return nil }

        // 2. Walk every (moof, mdat) pair and wrap each raw AAC sample with a 7-byte ADTS header
        var aacData = Data()
        var idx = 0
        while idx < topBoxes.count {
            let box = topBoxes[idx]
            if box.type == "moof", idx + 1 < topBoxes.count, topBoxes[idx + 1].type == "mdat" {
                let mdat = topBoxes[idx + 1]
                for traf in iterateBoxes(from: box.payloadStart, to: box.end) where traf.type == "traf" {
                    var defaultSampleSize = trexDefaultSampleSize
                    if let tfhd = findChild("tfhd", in: traf), tfhd.payloadStart + 8 <= tfhd.end {
                        let tfhdFlags = readU32(tfhd.payloadStart) & 0x00FFFFFF
                        var p = tfhd.payloadStart + 8 // version/flags + track_ID
                        if (tfhdFlags & 0x000001) != 0 { p += 8 } // base_data_offset
                        if (tfhdFlags & 0x000002) != 0 { p += 4 } // sample_description_index
                        if (tfhdFlags & 0x000008) != 0 { p += 4 } // default_sample_duration
                        if (tfhdFlags & 0x000010) != 0, p + 4 <= tfhd.end {
                            defaultSampleSize = readU32(p)
                        }
                    }

                    guard let trun = findChild("trun", in: traf), trun.payloadStart + 8 <= trun.end else {
                        continue
                    }
                    let trunFlags = readU32(trun.payloadStart) & 0x00FFFFFF
                    let sampleCount = Int(readU32(trun.payloadStart + 4))
                    var p = trun.payloadStart + 8
                    var sampleStart = mdat.payloadStart
                    if (trunFlags & 0x000001) != 0, p + 4 <= trun.end {
                        let dataOffset = Int(Int32(bitPattern: readU32(p)))
                        let computed = box.start + dataOffset
                        if computed >= mdat.payloadStart && computed <= mdat.end {
                            sampleStart = computed
                        }
                        p += 4
                    }
                    if (trunFlags & 0x000004) != 0 { p += 4 } // first_sample_flags

                    let hasDuration = (trunFlags & 0x000100) != 0
                    let hasSize = (trunFlags & 0x000200) != 0
                    let hasFlags = (trunFlags & 0x000400) != 0
                    let hasCTO = (trunFlags & 0x000800) != 0

                    for _ in 0..<sampleCount {
                        if hasDuration { p += 4 }
                        let sSize: Int
                        if hasSize {
                            guard p + 4 <= trun.end else { break }
                            sSize = Int(readU32(p))
                            p += 4
                        } else {
                            sSize = Int(defaultSampleSize)
                        }
                        if hasFlags { p += 4 }
                        if hasCTO { p += 4 }

                        guard sSize > 0, sampleStart + sSize <= mdat.end else { break }

                        let frameLen = sSize + 7
                        var adts = [UInt8](repeating: 0, count: 7)
                        adts[0] = 0xFF
                        adts[1] = 0xF1
                        adts[2] = UInt8((((profile - 1) & 0x03) << 6) | ((freqIdx & 0x0F) << 2) | ((chanCfg >> 2) & 0x01))
                        adts[3] = UInt8(((chanCfg & 0x03) << 6) | ((frameLen >> 11) & 0x03))
                        adts[4] = UInt8((frameLen >> 3) & 0xFF)
                        adts[5] = UInt8(((frameLen & 0x07) << 5) | 0x1F)
                        adts[6] = 0xFC

                        aacData.append(contentsOf: adts)
                        aacData.append(data[sampleStart..<(sampleStart + sSize)])
                        sampleStart += sSize
                    }
                }
                idx += 2
            } else {
                idx += 1
            }
        }

        guard aacData.count >= 8_000 else { return nil }
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipod_fmp4_\(UUID().uuidString).aac")
        do {
            try aacData.write(to: outURL)
            return outURL
        } catch {
            return nil
        }
    }

    private func buildExportMetadata(for track: IPodTrack, videoId: String) -> [AVMetadataItem] {
        var metadata: [AVMetadataItem] = []
        let titleItem = AVMutableMetadataItem()
        titleItem.identifier = .commonIdentifierTitle
        titleItem.value = track.title as NSString
        metadata.append(titleItem)

        let artistItem = AVMutableMetadataItem()
        artistItem.identifier = .commonIdentifierArtist
        artistItem.value = track.artist as NSString
        metadata.append(artistItem)

        let albumValue = (track.album.isEmpty || track.album == "YouTube Music") ? "Streaming" : track.album
        let albumItem = AVMutableMetadataItem()
        albumItem.identifier = .commonIdentifierAlbumName
        albumItem.value = albumValue as NSString
        metadata.append(albumItem)

        downloadStateLock.lock()
        let cachedHiRes = hiResArtworkByVideoId[videoId]
        downloadStateLock.unlock()
        if let art = cachedHiRes ?? realArtworkByVideoId[videoId] ?? track.artworkImage,
           let jpegData = art.jpegData(compressionQuality: 0.95) {
            let artItem = AVMutableMetadataItem()
            artItem.identifier = .commonIdentifierArtwork
            artItem.value = jpegData as NSData
            metadata.append(artItem)
        }
        return metadata
    }

    private func transcodeViaAssetReaderWriter(
        sourceURL: URL,
        destURL: URL,
        metadata: [AVMetadataItem]
    ) -> Bool {
        let asset = AVURLAsset(url: sourceURL)
        guard let audioTrack = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return false
        }

        let decodeSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 2
        ]
        let readerOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: decodeSettings)
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else { return false }
        reader.add(readerOutput)

        try? FileManager.default.removeItem(at: destURL)
        guard let writer = try? AVAssetWriter(outputURL: destURL, fileType: .m4a) else {
            return false
        }
        let encodeSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 2,
            AVSampleRateKey: 44100.0,
            AVEncoderBitRateKey: 192_000
        ]
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: encodeSettings)
        writerInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(writerInput) else { return false }
        writer.add(writerInput)
        writer.metadata = metadata

        guard reader.startReading(), writer.startWriting() else {
            return false
        }
        writer.startSession(atSourceTime: .zero)

        let doneSem = DispatchSemaphore(value: 0)
        let writeQueue = DispatchQueue(label: "com.local.ipod.m4aWriter", qos: .userInitiated)
        writerInput.requestMediaDataWhenReady(on: writeQueue) {
            while writerInput.isReadyForMoreMediaData {
                if let sample = readerOutput.copyNextSampleBuffer() {
                    if !writerInput.append(sample) {
                        reader.cancelReading()
                        break
                    }
                } else {
                    writerInput.markAsFinished()
                    doneSem.signal()
                    break
                }
            }
        }

        _ = doneSem.wait(timeout: .now() + 60.0)
        let finishSem = DispatchSemaphore(value: 0)
        writer.finishWriting {
            finishSem.signal()
        }
        _ = finishSem.wait(timeout: .now() + 10.0)

        return writer.status == .completed && FileManager.default.fileExists(atPath: destURL.path)
    }

    private func completeSuccessfulDownload(videoId: String, filename: String) {
        downloadStateLock.lock()
        var map = loadDownloadedMap()
        map[videoId] = filename
        saveDownloadedMap(map)
        activeDownloadStates.removeValue(forKey: videoId)
        downloadStateLock.unlock()

        DispatchQueue.global(qos: .userInitiated).async {
            IPodMusicLibrary.shared.reloadAllSources()
            DispatchQueue.main.async {
                self.onDownloadStateChanged?(videoId, .downloaded)
                self.onDownloadCompleted?(videoId, true, nil)
            }
        }
    }

    private func extractADTSFromID3AACFile(_ sourceURL: URL) -> URL? {
        guard let data = try? Data(contentsOf: sourceURL, options: .mappedIfSafe),
              data.count >= 16 else {
            return nil
        }

        let total = data.count
        var out = Data()
        out.reserveCapacity(total)
        var i = 0

        data.withUnsafeBytes { (rawBuf: UnsafeRawBufferPointer) in
            guard let ptr = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            while i < total {
                // Skip ID3v2 tag (header = 10 bytes, synchsafe size at bytes 6..9)
                if i + 10 <= total &&
                   ptr[i] == 0x49 && ptr[i + 1] == 0x44 && ptr[i + 2] == 0x33 {
                    let s0 = Int(ptr[i + 6] & 0x7F)
                    let s1 = Int(ptr[i + 7] & 0x7F)
                    let s2 = Int(ptr[i + 8] & 0x7F)
                    let s3 = Int(ptr[i + 9] & 0x7F)
                    let tagSize = (s0 << 21) | (s1 << 14) | (s2 << 7) | s3
                    let footer = (ptr[i + 5] & 0x10) != 0 ? 10 : 0
                    let step = 10 + tagSize + footer
                    if step > 0 && i + step <= total {
                        i += step
                        continue
                    } else {
                        break
                    }
                }

                // Read ADTS AAC frame (syncword 0xFFF, layer == 00)
                if i + 7 <= total && ptr[i] == 0xFF && (ptr[i + 1] & 0xF6) == 0xF0 {
                    let frameLen = (Int(ptr[i + 3] & 0x03) << 11) |
                                   (Int(ptr[i + 4]) << 3) |
                                   (Int(ptr[i + 5]) >> 5)
                    if frameLen >= 7 && i + frameLen <= total {
                        out.append(ptr + i, count: frameLen)
                        i += frameLen
                        continue
                    }
                }

                i += 1
            }
        }

        guard out.count > 1024 else { return nil }
        let outURL = sourceURL.deletingPathExtension().appendingPathExtension("aac")
        try? FileManager.default.removeItem(at: outURL)
        do {
            try out.write(to: outURL, options: .atomic)
            return outURL
        } catch {
            return nil
        }
    }

    private func exportDownloadedAudioToM4A(
        tempFileURL: URL,
        track: IPodTrack,
        videoId: String,
        allowPassthrough: Bool = true,
        onExportFailureFallback: ((String) -> Void)? = nil
    ) {
        downloadStateLock.lock()
        guard activeDownloadStates[videoId] != nil else {
            downloadStateLock.unlock()
            try? FileManager.default.removeItem(at: tempFileURL)
            return
        }
        activeDownloadStates[videoId] = 0.85
        downloadStateLock.unlock()
        emitDownloadState(videoId: videoId, state: .downloading(progress: 0.85))

        var workingSourceURL = tempFileURL
        // Sniff actual container bytes in case HLS segment extension did not match container format
        if let sniffHandle = try? FileHandle(forReadingFrom: workingSourceURL) {
            let head = sniffHandle.readData(ofLength: 512)
            sniffHandle.closeFile()
            if head.count >= 3 && head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33,
               let extractedAAC = extractADTSFromID3AACFile(workingSourceURL) {
                try? FileManager.default.removeItem(at: workingSourceURL)
                workingSourceURL = extractedAAC
            } else if head.count >= 189 && head[0] == 0x47 && head[188] == 0x47 {
                if let extractedAAC = extractADTSFromMPEGTSFile(workingSourceURL) {
                    try? FileManager.default.removeItem(at: workingSourceURL)
                    workingSourceURL = extractedAAC
                }
            } else if workingSourceURL.pathExtension.lowercased() == "ts",
                      let extractedAAC = extractADTSFromMPEGTSFile(workingSourceURL) {
                try? FileManager.default.removeItem(at: workingSourceURL)
                workingSourceURL = extractedAAC
            } else if head.count >= 8 && head[4] == 0x66 && head[5] == 0x74 && head[6] == 0x79 && head[7] == 0x70,
                      workingSourceURL.pathExtension.lowercased() != "mp4" {
                let renamed = workingSourceURL.deletingPathExtension().appendingPathExtension("mp4")
                try? FileManager.default.removeItem(at: renamed)
                if (try? FileManager.default.moveItem(at: workingSourceURL, to: renamed)) != nil {
                    workingSourceURL = renamed
                }
            } else if head.count >= 2 && head[0] == 0xFF && (head[1] & 0xF6) == 0xF0,
                      workingSourceURL.pathExtension.lowercased() != "aac" {
                let renamed = workingSourceURL.deletingPathExtension().appendingPathExtension("aac")
                try? FileManager.default.removeItem(at: renamed)
                if (try? FileManager.default.moveItem(at: workingSourceURL, to: renamed)) != nil {
                    workingSourceURL = renamed
                }
            }
        } else if workingSourceURL.pathExtension.lowercased() == "ts",
                  let extractedAAC = extractADTSFromMPEGTSFile(workingSourceURL) {
            try? FileManager.default.removeItem(at: workingSourceURL)
            workingSourceURL = extractedAAC
        }

        // Convert concatenated fragmented MP4 (HLS fMP4) to clean ADTS AAC before exporting on iOS 12
        if workingSourceURL.pathExtension.lowercased() == "mp4",
           let extractedAAC = extractADTSFromFMP4File(workingSourceURL) {
            try? FileManager.default.removeItem(at: workingSourceURL)
            workingSourceURL = extractedAAC
        }

        let asset = AVURLAsset(url: workingSourceURL)
        let isPureAudio = asset.tracks(withMediaType: .video).isEmpty
        let filename = sanitizedAudioFilename(title: track.title, videoId: videoId)
        let destURL = documentsDirectoryURL().appendingPathComponent(filename)
        let metadata = buildExportMetadata(for: track, videoId: videoId)

        var usedPassthrough = false
        let exporter: AVAssetExportSession
        if allowPassthrough,
           isPureAudio,
           let passthrough = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
           passthrough.supportedFileTypes.contains(.m4a) {
            exporter = passthrough
            usedPassthrough = true
        } else if let m4aExporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) {
            exporter = m4aExporter
        } else {
            if transcodeViaAssetReaderWriter(sourceURL: workingSourceURL, destURL: destURL, metadata: metadata) {
                try? FileManager.default.removeItem(at: workingSourceURL)
                completeSuccessfulDownload(videoId: videoId, filename: filename)
                return
            }
            if isPureAudio && asset.isPlayable && workingSourceURL.pathExtension.lowercased() == "mp4" {
                try? FileManager.default.removeItem(at: destURL)
                if (try? FileManager.default.moveItem(at: workingSourceURL, to: destURL)) != nil {
                    completeSuccessfulDownload(videoId: videoId, filename: filename)
                    return
                }
            }
            try? FileManager.default.removeItem(at: workingSourceURL)
            if let fallback = onExportFailureFallback {
                fallback("M4A export unsupported")
            } else {
                finishDownloadWithFailure(videoId: videoId, reason: "M4A export unsupported")
            }
            return
        }

        try? FileManager.default.removeItem(at: destURL)
        exporter.outputURL = destURL
        exporter.outputFileType = .m4a
        exporter.metadata = metadata
        exporter.shouldOptimizeForNetworkUse = true

        downloadStateLock.lock()
        guard activeDownloadStates[videoId] != nil else {
            downloadStateLock.unlock()
            try? FileManager.default.removeItem(at: workingSourceURL)
            return
        }
        activeDownloadExporters[videoId] = exporter
        downloadStateLock.unlock()

        DispatchQueue.main.async {
            let pollTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self, weak exporter] timer in
                guard let self = self, let exp = exporter else {
                    timer.invalidate()
                    return
                }
                if exp.status == .exporting || exp.status == .waiting {
                    let mapped = 0.85 + Double(exp.progress) * 0.14
                    self.downloadStateLock.lock()
                    let isActive = (self.activeDownloadStates[videoId] != nil)
                    if isActive {
                        self.activeDownloadStates[videoId] = mapped
                    }
                    self.downloadStateLock.unlock()
                    if isActive {
                        self.emitDownloadState(videoId: videoId, state: .downloading(progress: mapped))
                    } else {
                        timer.invalidate()
                    }
                } else {
                    timer.invalidate()
                }
            }

            exporter.exportAsynchronously { [weak self] in
                DispatchQueue.main.async { pollTimer.invalidate() }

                guard let self = self else {
                    try? FileManager.default.removeItem(at: workingSourceURL)
                    return
                }
                self.downloadStateLock.lock()
                self.activeDownloadExporters.removeValue(forKey: videoId)
                let stillActive = (self.activeDownloadStates[videoId] != nil)
                self.downloadStateLock.unlock()

                if exporter.status == .cancelled || !stillActive {
                    try? FileManager.default.removeItem(at: workingSourceURL)
                    try? FileManager.default.removeItem(at: destURL)
                    return
                }

                if exporter.status != .completed && usedPassthrough {
                    try? FileManager.default.removeItem(at: destURL)
                    DispatchQueue.global(qos: .userInitiated).async {
                        self.exportDownloadedAudioToM4A(
                            tempFileURL: workingSourceURL,
                            track: track,
                            videoId: videoId,
                            allowPassthrough: false,
                            onExportFailureFallback: onExportFailureFallback
                        )
                    }
                    return
                }

                switch exporter.status {
                case .completed:
                    try? FileManager.default.removeItem(at: workingSourceURL)
                    self.completeSuccessfulDownload(videoId: videoId, filename: filename)

                default:
                    try? FileManager.default.removeItem(at: destURL)
                    DispatchQueue.global(qos: .userInitiated).async {
                        if self.transcodeViaAssetReaderWriter(sourceURL: workingSourceURL, destURL: destURL, metadata: metadata) {
                            try? FileManager.default.removeItem(at: workingSourceURL)
                            self.completeSuccessfulDownload(videoId: videoId, filename: filename)
                            return
                        }
                        if self.transcodeViaAssetReaderWriter(sourceURL: workingSourceURL, destURL: destURL, metadata: []) {
                            try? FileManager.default.removeItem(at: workingSourceURL)
                            self.completeSuccessfulDownload(videoId: videoId, filename: filename)
                            return
                        }
                        let ext = workingSourceURL.pathExtension.lowercased()
                        if ext == "aac" {
                            let aacFilename = (filename as NSString).deletingPathExtension + ".aac"
                            let aacDestURL = self.documentsDirectoryURL().appendingPathComponent(aacFilename)
                            try? FileManager.default.removeItem(at: aacDestURL)
                            if (try? FileManager.default.moveItem(at: workingSourceURL, to: aacDestURL)) != nil {
                                self.completeSuccessfulDownload(videoId: videoId, filename: aacFilename)
                                return
                            }
                        }
                        if isPureAudio && asset.isPlayable && ext == "mp4" {
                            try? FileManager.default.removeItem(at: destURL)
                            if (try? FileManager.default.moveItem(at: workingSourceURL, to: destURL)) != nil {
                                self.completeSuccessfulDownload(videoId: videoId, filename: filename)
                                return
                            }
                        }
                        try? FileManager.default.removeItem(at: workingSourceURL)
                        let msg = exporter.error?.localizedDescription ?? "Failed to save song"
                        if let fallback = onExportFailureFallback {
                            fallback(msg)
                        } else {
                            self.finishDownloadWithFailure(videoId: videoId, reason: msg)
                        }
                    }
                }
            }
        }
    }

    private func finishDownloadWithFailure(videoId: String, reason: String) {
        downloadStateLock.lock()
        let wasActive = (activeDownloadStates.removeValue(forKey: videoId) != nil)
        activeDownloadSessions.removeValue(forKey: videoId)
        activeDownloadExporters.removeValue(forKey: videoId)
        downloadStateLock.unlock()

        guard wasActive else { return }

        DispatchQueue.main.async {
            self.onDownloadStateChanged?(videoId, .notDownloaded)
            self.onDownloadCompleted?(videoId, false, reason)
        }
    }

    @discardableResult
    func deleteDownloadedTrack(for track: IPodTrack) -> Bool {
        guard track.id.hasPrefix("innertube_"),
              let vid = videoId(for: track), !vid.isEmpty else { return false }

        downloadStateLock.lock()
        var map = loadDownloadedMap()
        let filename = map.removeValue(forKey: vid)
        saveDownloadedMap(map)
        downloadStateLock.unlock()

        if let name = filename {
            let fileURL = documentsDirectoryURL().appendingPathComponent(name)
            try? FileManager.default.removeItem(at: fileURL)
        } else if let matchedURL = matchingLibraryTrack(for: track)?.assetURL, matchedURL.isFileURL {
            try? FileManager.default.removeItem(at: matchedURL)
        }

        IPodMusicLibrary.shared.reloadAllSources()
        emitDownloadState(videoId: vid, state: .notDownloaded)
        return true
    }
}